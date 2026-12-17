import Foundation

/// Serializes either a single incremental update or a fresh document of selected pages.
struct PDFUpdate {
    private(set) var nextNumber: Int
    private let security: PDFSecurity?
    private var objects: [(reference: PDFReference, body: Data)] = []
    private var replaced: [Int: Int] = [:]

    init(file: PDFFile? = nil) {
        nextNumber = file?.size ?? 1
        security = file?.security
    }

    var isEmpty: Bool { objects.isEmpty }

    private func body(_ value: PDFValue, _ reference: PDFReference) -> Data {
        guard let security else { return PDFSerializer.data(value) }
        return PDFSerializer.data(PDFSecurity.mapStrings(value) { security.encrypt($0, reference: reference, isStream: false) })
    }

    mutating func reserve() -> PDFReference {
        defer { nextNumber += 1 }
        return PDFReference(number: nextNumber, generation: 0)
    }

    mutating func add(_ value: PDFValue) -> PDFReference {
        let reference = reserve()
        objects.append((reference, body(value, reference)))
        return reference
    }

    mutating func addStream(_ dictionary: PDFDictionary, data: Data) -> PDFReference {
        let reference = reserve()
        writeStream(reference, dictionary: dictionary, data: data)
        return reference
    }

    mutating func writeStream(_ reference: PDFReference, dictionary: PDFDictionary, data: Data) {
        let data = security?.encrypt(data, reference: reference, isStream: true) ?? data
        let stream = Self.streamBody(dictionary, data: data) { body($0, reference) }
        objects.append((reference, stream))
    }

    // Length counts the stored bytes, including encryption overhead for ordinary
    // streams. Cross-reference streams always use the plain serializer.
    private static func streamBody(_ dictionary: PDFDictionary, data: Data, serialize: (PDFValue) -> Data) -> Data {
        var dictionary = dictionary
        dictionary["Length"] = .integer(data.count)
        var output = serialize(.dictionary(dictionary))
        output.append(contentsOf: "\nstream\n".utf8)
        output.append(data)
        output.append(contentsOf: "\nendstream".utf8)
        return output
    }

    /// Writes a new version of an existing object.
    mutating func replace(_ reference: PDFReference, with value: PDFValue) {
        if let index = replaced[reference.number] {
            objects[index].body = body(value, reference)
        } else {
            replaced[reference.number] = objects.count
            objects.append((reference, body(value, reference)))
        }
    }

    /// The bytes to append to a file of `baseLength` bytes, whose newest trailer and
    /// cross-reference section are `file`'s.
    func serialized(file: PDFFile? = nil, baseLength: Int = 0, trailer overrides: PDFDictionary) -> Data {
        var output = file == nil ? Data("%PDF-1.7\n%âãÏÓ\n".utf8) : Data("\n".utf8)
        var offsets: [Int: (offset: Int, generation: Int)] = [:]
        for (reference, body) in objects {
            offsets[reference.number] = (baseLength + output.count, reference.generation)
            output.append(contentsOf: Array("\(reference.number) \(reference.generation) obj\n".utf8))
            output.append(body)
            output.append(contentsOf: Array("\nendobj\n".utf8))
        }
        var trailer = PDFDictionary()
        if let file {
            for key in ["Root", "Info", "ID", "Encrypt"] { trailer[key] = file.trailer[key] }
            trailer["Prev"] = .integer(file.lastXRefOffset)
        }
        for (key, value) in overrides.entries { trailer[key] = value }
        let xrefOffset = baseLength + output.count
        if file?.usesXRefStreams == true {
            let streamNumber = nextNumber
            offsets[streamNumber] = (xrefOffset, 0)
            trailer["Size"] = .integer(streamNumber + 1)
            output.append(Self.xrefStream(offsets, number: streamNumber, trailer: trailer))
        } else {
            trailer["Size"] = .integer(nextNumber)
            output.append(Self.xrefTable(offsets, initial: file == nil))
            output.append(contentsOf: Array("trailer\n".utf8))
            output.append(PDFSerializer.data(.dictionary(trailer)))
            output.append(contentsOf: Array("\n".utf8))
        }
        output.append(contentsOf: Array("startxref\n\(xrefOffset)\n%%EOF\n".utf8))
        return output
    }

    private static func runs(_ numbers: [Int]) -> [[Int]] {
        var runs: [[Int]] = []
        for number in numbers.sorted() {
            if let last = runs.last?.last, last + 1 == number {
                runs[runs.count - 1].append(number)
            } else {
                runs.append([number])
            }
        }
        return runs
    }

    private static func xrefTable(_ offsets: [Int: (offset: Int, generation: Int)], initial: Bool) -> Data {
        var text = "xref\n"
        if initial { text += "0 1\n0000000000 65535 f\r\n" }
        for run in runs(Array(offsets.keys)) {
            text += "\(run[0]) \(run.count)\n"
            for number in run {
                let entry = offsets[number]!
                text += String(format: "%010d %05d n\r\n", entry.offset, entry.generation)
            }
        }
        return Data(text.utf8)
    }

    private static func xrefStream(_ offsets: [Int: (offset: Int, generation: Int)], number: Int, trailer: PDFDictionary) -> Data {
        let offsetWidth = (offsets.values.map(\.offset).max() ?? 0) > Int(UInt32.max) ? 8 : 4
        var rows = Data()
        var index: [PDFValue] = []
        for run in runs(Array(offsets.keys)) {
            index += [.integer(run[0]), .integer(run.count)]
            for objectNumber in run {
                let entry = offsets[objectNumber]!
                rows.append(1)
                for shift in stride(from: (offsetWidth - 1) * 8, through: 0, by: -8) { rows.append(UInt8((entry.offset >> shift) & 0xFF)) }
                rows.append(contentsOf: [UInt8((entry.generation >> 8) & 0xFF), UInt8(entry.generation & 0xFF)])
            }
        }
        var dictionary = trailer
        dictionary["Type"] = .name("XRef")
        dictionary["W"] = .array([.integer(1), .integer(offsetWidth), .integer(2)])
        dictionary["Index"] = .array(index)
        var output = Data("\(number) 0 obj\n".utf8)
        output.append(streamBody(dictionary, data: rows, serialize: PDFSerializer.data))
        output.append(contentsOf: "\nendobj\n".utf8)
        return output
    }
}
