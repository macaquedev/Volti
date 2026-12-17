import Foundation
import zlib

enum WordDocumentChecks {
    private static let types = """
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
      <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
      <Default Extension="xml" ContentType="application/xml"/>
      <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
    </Types>
    """
    private static let relationships = """
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
      <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
    </Relationships>
    """
    private static let fixture = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
      <w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Test 4731 Word</w:t></w:r></w:p>
      <w:p><w:r><w:t>Cue and pause.</w:t></w:r></w:p>
      <w:sectPr><w:pgSz w:w="12240" w:h="15840"/><w:pgMar w:top="1440" w:bottom="1440" w:left="1440" w:right="1440"/></w:sectPr>
    </w:body></w:document>
    """

    static func run() throws -> Data {
        let data = archive()
        let expected = WordDocument(runs: [.init(text: "Test 4731 Word\n", bold: true), .init(text: "Cue and pause.")])
        for file in [data, archive(stored: true), archive(descriptor: true)] {
            let decoded = try WordDocument.read(file)
            precondition(decoded == expected)
        }
        let formatted = fixture.replacingOccurrences(of: "<w:b/>", with: #"<w:i/><w:b w:val="0"/><w:sz w:val="35"/>"#)
            .replacingOccurrences(of: "Test 4731 Word", with: "Café &amp; 中文</w:t><w:tab/><w:br/><w:t xml:space=\"preserve\"> 𝄞 ")
        let decoded = try WordDocument.read(archive(formatted))
        precondition(decoded.runs.first == .init(text: "Café & 中文\t\n 𝄞 \n", italic: true, pointSize: 17.5))
        // Equivalent XML prefixes must preserve page geometry and formatting.
        let renamed = formatted.replacingOccurrences(of: "w:", with: "doc:")
            .replacingOccurrences(of: "xmlns:w=", with: "xmlns:doc=")
        let aliased = try WordDocument.read(archive(renamed))
        precondition(aliased == decoded)
        let alias = #"xmlns:a="http://schemas.openxmlformats.org/wordprocessingml/2006/main""#
        let mixed = fixture.replacingOccurrences(of: "<w:b/>", with: #"<w:b \#(alias) a:val="false"/>"#)
        let regular = try WordDocument.read(archive(mixed))
        precondition(regular.runs.first?.bold == false)
        let scoped = fixture.replacingOccurrences(of: "<w:rPr><w:b/>", with:
            #"<w:rPr \#(alias)><w:b xmlns:a="urn:other" a:val="false"/><w:i a:val="false"/>"#)
        let restored = try WordDocument.read(archive(scoped))
        precondition(restored == expected)
        let pageBreak = fixture.replacingOccurrences(of: "<w:t>Cue", with: #"<w:br \#(alias) a:type="page"/><w:t>Cue"#)
        try reject(archive(pageBreak))
        // Generated paragraph separators are part of the imported UTF-8 text.
        let remaining = 256 * 1024 - "Test 4731 Word\n".utf8.count
        let full = fixture.replacingOccurrences(of: "Cue and pause.", with: String(repeating: "X", count: remaining))
        _ = try WordDocument.read(archive(full))
        try reject(archive(full.replacingOccurrences(of: "<w:sectPr>", with: "<w:p/><w:sectPr>")))
        for invalid in [
            Data(), Data(repeating: 0, count: 2 * 1024 * 1024 + 1), data.dropLast(),
            archive(textByte: 0), archive(textByte: 0xff),
            archive(extra: "word/document.xml"), archive(extra: "../notes"), archive(extra: "WORD/document.xml"),
            archive(method: 99), archive(flags: 1), archive(sizeDelta: -1), archive(sizeDelta: 1),
            archive(sizeDelta: 2 * 1024 * 1024), archive(corruptCRC: true), archive(extraCompressedByte: true),
            archive(relationships: relationships.replacingOccurrences(of: "word/document.xml", with: "https://invalid.example")),
            archive(types: types.replacingOccurrences(of: "wordprocessingml.document", with: "wordprocessingml.macroEnabled")),
            archive("<!DOCTYPE x [<!ENTITY x SYSTEM 'file:///invalid'>]>" + fixture),
            archive(fixture.replacingOccurrences(of: "Cue and pause.", with: String(repeating: "X", count: 262145))),
            archive(fixture.replacingOccurrences(of: "w:top=\"1440\"", with: "w:top=\"0\"")),
            archive(fixture.replacingOccurrences(of: "w:body", with: "w:header")),
            archive(fixture.replacingOccurrences(of: "w:document", with: "x:document"))
        ] { try reject(invalid) }
        for item in ["drawing", "tbl", "object", "altChunk", "hyperlink", "instrText", "footnoteReference", "del", "vanish"] {
            try reject(archive(fixture.replacingOccurrences(of: "<w:b/>", with: "<w:\(item)/>")))
        }
        var broken = data
        broken[0] = 0
        try reject(broken)
        broken = data
        broken.replaceSubrange((data.count - 6)..<(data.count - 2), with: [255, 255, 255, 255])
        try reject(broken)
        print("PASS DOCX text, emphasis, ZIP integrity, bounded input and unsupported content")
        return data
    }

    private static func reject(_ data: Data) throws {
        do {
            _ = try WordDocument.read(data)
            preconditionFailure("Invalid document accepted")
        } catch is CocoaError {}
    }

    /// Construct the package in memory using zlib's encoder, with deliberate
    /// fixture variations for corrupt inputs. No Word installation or files.
    private static func archive(_ xml: String = fixture, types: String = types, relationships: String = relationships,
                                stored: Bool = false, descriptor: Bool = false, extra: String? = nil,
                                method: Int = 8, flags: Int = 0, sizeDelta: Int = 0, corruptCRC: Bool = false,
                                extraCompressedByte: Bool = false, textByte: UInt8? = nil) -> Data {
        func le16(_ n: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)] }
        func le32(_ n: Int) -> [UInt8] { le16(n) + le16(n >> 16) }
        var files = [("[Content_Types].xml", types), ("_rels/.rels", relationships), ("word/document.xml", xml)]
        if let extra { files.append((extra, xml)) }
        var data = Data(), directory = Data()
        for (name, text) in files {
            let offset = data.count
            var input = [UInt8](text.utf8)
            let document = name == "word/document.xml"
            // Corrupt the XML text before computing a valid ZIP payload and checksum.
            if document, let textByte { input[input.firstIndex(of: UInt8(ascii: "C"))!] = textByte }
            var payload = input
            if !stored {
                var length = compressBound(uLong(input.count))
                var buffer = [UInt8](repeating: 0, count: Int(length))
                let status = compress2(&buffer, &length, input, uLong(input.count), Z_DEFAULT_COMPRESSION)
                precondition(status == Z_OK)
                payload = Array(buffer[2..<(Int(length) - 4)])
            }
            if document && extraCompressedByte { payload.append(1) }
            let crc = Int(crc32(0, input, uInt(input.count))) ^ (document && corruptCRC ? 1 : 0)
            let shared = le16(20) + le16(flags | (descriptor ? 8 : 0)) + le16(stored ? 0 : method) + le32(0)
            let sizes = le32(crc) + le32(payload.count) + le32(input.count + (document ? sizeDelta : 0))
            let lengths = le16(name.utf8.count) + le16(0)
            data += le32(0x04034b50) + shared + (descriptor ? [UInt8](repeating: 0, count: 12) : sizes) + lengths
            data += name.utf8
            data += payload
            if descriptor { data += le32(0x08074b50) + sizes }
            directory += le32(0x02014b50) + le16(20) + shared + sizes + lengths
            directory += [UInt8](repeating: 0, count: 10) + le32(offset)
            directory += name.utf8
        }
        let offset = data.count
        data += directory
        data += le32(0x06054b50) + le32(0) + le16(files.count) + le16(files.count)
        data += le32(directory.count) + le32(offset) + le16(0)
        return data
    }
}
