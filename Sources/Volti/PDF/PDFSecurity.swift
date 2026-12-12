import Foundation

/// The standard security handler (revisions 2–4, RC4 and AES-128) opened with the empty user
/// password, which is how most "protected" scores are distributed. Strings and streams are
/// decrypted when read and those Volti appends are encrypted with their own object keys.
struct PDFSecurity: Sendable {
    enum Method: Sendable { case identity, rc4, aes }

    let key: [UInt8]
    let permissions: Int32
    let streamMethod: Method
    let stringMethod: Method
    let encryptsMetadata: Bool

    private static let padding: [UInt8] = [
        0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, 0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
        0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80, 0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
    ]

    var allowsAnnotations: Bool { permissions & 32 != 0 }

    init(dictionary: PDFDictionary, firstID: Data) throws {
        guard dictionary["Filter"]?.name == "Standard" else { throw PDFError("encrypted with a non-standard security handler") }
        let version = dictionary["V"]?.integer ?? 0
        let revision = dictionary["R"]?.integer ?? 0
        guard (2...4).contains(revision), [1, 2, 4].contains(version) else {
            throw PDFError("encryption revision \(revision) is not supported")
        }
        guard let owner = dictionary["O"]?.stringData, let user = dictionary["U"]?.stringData,
              owner.count >= 32, user.count >= 32, let permissions = dictionary["P"]?.integer else {
            throw PDFError("incomplete encryption dictionary")
        }
        self.permissions = Int32(truncatingIfNeeded: permissions)
        encryptsMetadata = dictionary["EncryptMetadata"].map { $0 != .bool(false) } ?? true
        var length = revision == 2 ? 5 : (dictionary["Length"]?.integer ?? 40) / 8
        if version == 4 {
            let filters = dictionary["CF"]?.dictionary ?? PDFDictionary()
            func method(_ name: String?) throws -> Method {
                guard let name, name != "Identity" else { return .identity }
                switch filters[name]?.dictionary?["CFM"]?.name {
                case "V2": return .rc4
                case "AESV2": return .aes
                case "None", nil: return .identity
                case let other?: throw PDFError("crypt filter \(other) is not supported")
                }
            }
            streamMethod = try method(dictionary["StmF"]?.name)
            stringMethod = try method(dictionary["StrF"]?.name)
            if let filterLength = filters.entries.compactMap({ $0.value.dictionary?["Length"]?.integer }).first {
                length = filterLength > 32 ? filterLength / 8 : filterLength
            }
            if streamMethod == .aes || stringMethod == .aes { length = 16 }
        } else {
            streamMethod = .rc4
            stringMethod = .rc4
        }
        length = min(16, max(5, length))

        var input = Self.padding + [UInt8](owner.prefix(32))
        input += withUnsafeBytes(of: self.permissions.littleEndian) { Array($0) }
        input += [UInt8](firstID)
        if revision >= 4 && !encryptsMetadata { input += [0xFF, 0xFF, 0xFF, 0xFF] }
        var digest = MD5.hash(input)
        if revision >= 3 {
            for _ in 0..<50 { digest = MD5.hash(Array(digest.prefix(length))) }
        }
        key = Array(digest.prefix(length))

        let expected: [UInt8]
        let actual: [UInt8]
        if revision == 2 {
            expected = RC4.apply(key: key, to: Self.padding)
            actual = [UInt8](user.prefix(32))
        } else {
            var value = RC4.apply(key: key, to: MD5.hash(Self.padding + [UInt8](firstID)))
            for round in 1...19 { value = RC4.apply(key: key.map { $0 ^ UInt8(round) }, to: value) }
            expected = value
            actual = [UInt8](user.prefix(16))
        }
        guard expected == actual else { throw PDFError("the PDF needs a password to open") }
    }

    private func objectKey(_ reference: PDFReference, method: Method) -> [UInt8] {
        var input = key
        input += [UInt8(reference.number & 0xFF), UInt8((reference.number >> 8) & 0xFF), UInt8((reference.number >> 16) & 0xFF)]
        input += [UInt8(reference.generation & 0xFF), UInt8((reference.generation >> 8) & 0xFF)]
        if method == .aes { input += [0x73, 0x41, 0x6C, 0x54] }
        return Array(MD5.hash(input).prefix(min(key.count + 5, 16)))
    }

    func decrypt(_ data: Data, reference: PDFReference, isStream: Bool) -> Data {
        let method = isStream ? streamMethod : stringMethod
        switch method {
        case .identity: return data
        case .rc4: return Data(RC4.apply(key: objectKey(reference, method: method), to: [UInt8](data)))
        case .aes: return Data(AES128.decryptCBC(key: objectKey(reference, method: method), data: [UInt8](data)) ?? [])
        }
    }

    func encrypt(_ data: Data, reference: PDFReference, isStream: Bool) -> Data {
        let method = isStream ? streamMethod : stringMethod
        switch method {
        case .identity: return data
        case .rc4: return Data(RC4.apply(key: objectKey(reference, method: method), to: [UInt8](data)))
        case .aes:
            var generator = SystemRandomNumberGenerator()
            let iv = (0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }
            return Data(AES128.encryptCBC(key: objectKey(reference, method: method), iv: iv, data: [UInt8](data)))
        }
    }

    /// Applies `transform` to every string inside `value`.
    static func mapStrings(_ value: PDFValue, _ transform: (Data) -> Data) -> PDFValue {
        switch value {
        case .string(let data): return .string(transform(data))
        case .array(let items): return .array(items.map { mapStrings($0, transform) })
        case .dictionary(let dictionary):
            var mapped = PDFDictionary()
            for (key, item) in dictionary.entries { mapped[key] = mapStrings(item, transform) }
            return .dictionary(mapped)
        default: return value
        }
    }
}

enum RC4 {
    static func apply(key: [UInt8], to data: [UInt8]) -> [UInt8] {
        var state = [UInt8](0...255)
        var j = 0
        for i in 0..<256 {
            j = (j + Int(state[i]) + Int(key[i % key.count])) & 0xFF
            state.swapAt(i, j)
        }
        var output = data
        var i = 0
        j = 0
        for index in output.indices {
            i = (i + 1) & 0xFF
            j = (j + Int(state[i])) & 0xFF
            state.swapAt(i, j)
            output[index] ^= state[(Int(state[i]) + Int(state[j])) & 0xFF]
        }
        return output
    }
}

enum MD5 {
    private static let shifts: [UInt32] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
        4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ]
    private static let constants: [UInt32] = (0..<64).map { UInt32(truncatingIfNeeded: Int64(abs(sin(Double($0 + 1))) * 4_294_967_296)) }

    static func hash(_ message: [UInt8]) -> [UInt8] {
        var data = message
        let bitLength = UInt64(message.count) * 8
        data.append(0x80)
        while data.count % 64 != 56 { data.append(0) }
        data += withUnsafeBytes(of: bitLength.littleEndian) { Array($0) }
        var a0: UInt32 = 0x6745_2301, b0: UInt32 = 0xEFCD_AB89, c0: UInt32 = 0x98BA_DCFE, d0: UInt32 = 0x1032_5476
        for chunk in stride(from: 0, to: data.count, by: 64) {
            let words = (0..<16).map { index -> UInt32 in
                let base = chunk + index * 4
                return UInt32(data[base]) | UInt32(data[base + 1]) << 8 | UInt32(data[base + 2]) << 16 | UInt32(data[base + 3]) << 24
            }
            var a = a0, b = b0, c = c0, d = d0
            for i in 0..<64 {
                var f: UInt32
                let g: Int
                switch i {
                case 0..<16: f = (b & c) | (~b & d); g = i
                case 16..<32: f = (d & b) | (~d & c); g = (5 * i + 1) % 16
                case 32..<48: f = b ^ c ^ d; g = (3 * i + 5) % 16
                default: f = c ^ (b | ~d); g = (7 * i) % 16
                }
                f = f &+ a &+ constants[i] &+ words[g]
                a = d
                d = c
                c = b
                b = b &+ (f << shifts[i] | f >> (32 - shifts[i]))
            }
            a0 = a0 &+ a
            b0 = b0 &+ b
            c0 = c0 &+ c
            d0 = d0 &+ d
        }
        return [a0, b0, c0, d0].flatMap { word in withUnsafeBytes(of: word.littleEndian) { Array($0) } }
    }
}

/// AES-128 in CBC mode with PKCS #7 padding, as `/AESV2` uses it (IV first).
enum AES128 {
    private static let sbox: [UInt8] = {
        var box = [UInt8](repeating: 0, count: 256)
        var p: UInt8 = 1, q: UInt8 = 1
        repeat {
            p = p ^ (p << 1) ^ (p & 0x80 != 0 ? 0x1B : 0)
            q ^= q << 1
            q ^= q << 2
            q ^= q << 4
            if q & 0x80 != 0 { q ^= 0x09 }
            let rotated = q ^ rotl(q, 1) ^ rotl(q, 2) ^ rotl(q, 3) ^ rotl(q, 4)
            box[Int(p)] = rotated ^ 0x63
        } while p != 1
        box[0] = 0x63
        return box
    }()

    private static let inverse: [UInt8] = {
        var box = [UInt8](repeating: 0, count: 256)
        for (index, value) in sbox.enumerated() { box[Int(value)] = UInt8(index) }
        return box
    }()

    private static func rotl(_ value: UInt8, _ shift: UInt8) -> UInt8 { value << shift | value >> (8 - shift) }

    private static func xtime(_ value: UInt8) -> UInt8 { value << 1 ^ (value & 0x80 != 0 ? 0x1B : 0) }

    private static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var a = a, b = b, product: UInt8 = 0
        while b != 0 {
            if b & 1 != 0 { product ^= a }
            a = xtime(a)
            b >>= 1
        }
        return product
    }

    private static func roundKeys(_ key: [UInt8]) -> [[UInt8]] {
        var words = stride(from: 0, to: 16, by: 4).map { Array(key[$0..<$0 + 4]) }
        var rcon: UInt8 = 1
        for i in 4..<44 {
            var word = words[i - 1]
            if i % 4 == 0 {
                word = [sbox[Int(word[1])] ^ rcon, sbox[Int(word[2])], sbox[Int(word[3])], sbox[Int(word[0])]]
                rcon = xtime(rcon)
            }
            words.append(zip(words[i - 4], word).map { $0 ^ $1 })
        }
        return (0..<11).map { round in Array(words[round * 4..<round * 4 + 4].joined()) }
    }

    private static func encryptBlock(_ block: [UInt8], _ keys: [[UInt8]]) -> [UInt8] {
        var state = zip(block, keys[0]).map { $0 ^ $1 }
        for round in 1...10 {
            state = state.map { sbox[Int($0)] }
            state = (0..<16).map { state[($0 + 4 * ($0 % 4)) % 16] }
            if round < 10 {
                for column in 0..<4 {
                    let c = Array(state[column * 4..<column * 4 + 4])
                    state[column * 4] = xtime(c[0]) ^ xtime(c[1]) ^ c[1] ^ c[2] ^ c[3]
                    state[column * 4 + 1] = c[0] ^ xtime(c[1]) ^ xtime(c[2]) ^ c[2] ^ c[3]
                    state[column * 4 + 2] = c[0] ^ c[1] ^ xtime(c[2]) ^ xtime(c[3]) ^ c[3]
                    state[column * 4 + 3] = xtime(c[0]) ^ c[0] ^ c[1] ^ c[2] ^ xtime(c[3])
                }
            }
            state = zip(state, keys[round]).map { $0 ^ $1 }
        }
        return state
    }

    private static func decryptBlock(_ block: [UInt8], _ keys: [[UInt8]]) -> [UInt8] {
        var state = zip(block, keys[10]).map { $0 ^ $1 }
        for round in stride(from: 9, through: 0, by: -1) {
            state = (0..<16).map { state[($0 + 16 - 4 * ($0 % 4)) % 16] }
            state = state.map { inverse[Int($0)] }
            state = zip(state, keys[round]).map { $0 ^ $1 }
            if round > 0 {
                for column in 0..<4 {
                    let c = Array(state[column * 4..<column * 4 + 4])
                    state[column * 4] = multiply(c[0], 14) ^ multiply(c[1], 11) ^ multiply(c[2], 13) ^ multiply(c[3], 9)
                    state[column * 4 + 1] = multiply(c[0], 9) ^ multiply(c[1], 14) ^ multiply(c[2], 11) ^ multiply(c[3], 13)
                    state[column * 4 + 2] = multiply(c[0], 13) ^ multiply(c[1], 9) ^ multiply(c[2], 14) ^ multiply(c[3], 11)
                    state[column * 4 + 3] = multiply(c[0], 11) ^ multiply(c[1], 13) ^ multiply(c[2], 9) ^ multiply(c[3], 14)
                }
            }
        }
        return state
    }

    static func encryptCBC(key: [UInt8], iv: [UInt8], data: [UInt8]) -> [UInt8] {
        let keys = roundKeys(key)
        let pad = 16 - data.count % 16
        let padded = data + [UInt8](repeating: UInt8(pad), count: pad)
        var output = iv
        var previous = iv
        for start in stride(from: 0, to: padded.count, by: 16) {
            previous = encryptBlock(zip(padded[start..<start + 16], previous).map { $0 ^ $1 }, keys)
            output += previous
        }
        return output
    }

    static func decryptCBC(key: [UInt8], data: [UInt8]) -> [UInt8]? {
        guard data.count >= 32, data.count % 16 == 0 else { return data.count == 16 ? [] : nil }
        let keys = roundKeys(key)
        var previous = Array(data[0..<16])
        var output: [UInt8] = []
        output.reserveCapacity(data.count)
        for start in stride(from: 16, to: data.count, by: 16) {
            let block = Array(data[start..<start + 16])
            output += zip(decryptBlock(block, keys), previous).map { $0 ^ $1 }
            previous = block
        }
        if let pad = output.last, (1...16).contains(Int(pad)), Int(pad) <= output.count {
            output.removeLast(Int(pad))
        }
        return output
    }
}
