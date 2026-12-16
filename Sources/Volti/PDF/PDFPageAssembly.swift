import Foundation

/// Copies the objects reachable from a page range into a new PDF. The source page
/// tree and prior revisions must never bring excluded pages along for the ride.
struct PDFPageAssembly {
    private var output = PDFUpdate()
    private let root: PDFReference
    private var pages: [PDFValue] = []
    private(set) var placeholderPages = IndexSet()
    private var info: PDFDictionary?
    private var groups: [PDFValue] = []
    private var hidden: [PDFValue] = []

    init() {
        root = output.reserve()
    }

    var pageCount: Int { pages.count }

    /// A cue consumes exactly one output page, with its own paper size.
    mutating func appendPlaceholder(_ data: Data) throws {
        let page = pageCount
        try append(file: PDFFile(bytes: [UInt8](data)), pages: 0..<1)
        placeholderPages.insert(page)
    }

    mutating func append(file: PDFFile, pages selection: Range<Int>? = nil) throws {
        if let error = file.encryptionProblem { throw PDFError(error) }
        if let security = file.security, security.permissions & 16 == 0 {
            throw PDFError("This document does not permit copying pages.")
        }
        let all = try file.pages()
        let range = selection ?? all.indices
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= all.count else {
            throw PDFError("Select a valid page range.")
        }
        if pages.isEmpty {
            var attributes = PDFDictionary()
            for (key, value) in file.info.entries {
                if let bytes = file.resolve(value).stringData { attributes[key] = .string(bytes) }
            }
            info = attributes
        } else {
            info = nil
        }

        let excluded = Set(all.indices.filter { !range.contains($0) }.map { all[$0].reference })
        // Reserve all selected pages first, so links to later pages can be remapped.
        var references: [PDFReference: PDFReference] = [:]
        for page in all[range] {
            let new = output.reserve()
            references[page.reference] = new
            pages.append(.reference(new))
        }

        // Indirect references form a graph. Queue each object once, including
        // shared fonts, photos, cyclic annotations and their appearance streams.
        var pending: [(source: PDFReference, target: PDFReference)] = []
        func copy(_ value: PDFValue) -> PDFValue {
            switch value {
            case .reference(let old):
                if let new = references[old] { return .reference(new) }
                guard !excluded.contains(old), old != file.catalogReference else { return .null }
                let new = output.reserve()
                references[old] = new
                pending.append((old, new))
                return .reference(new)
            case .array(let values):
                return .array(values.map(copy))
            case .dictionary(let dictionary):
                var result = PDFDictionary()
                for (key, entry) in dictionary.entries {
                    if key == "Dest" || key == "D",
                       let target = file.resolve(entry).array?.first?.reference, excluded.contains(target) { continue }
                    result[key] = copy(entry)
                }
                return .dictionary(result)
            default:
                return value
            }
        }

        for page in all[range] {
            var leaf = page.dictionary
            leaf["Parent"] = nil
            guard var mapped = copy(.dictionary(leaf)).dictionary, let target = references[page.reference] else {
                throw PDFError("Could not copy a PDF page.")
            }
            mapped["Parent"] = .reference(root)
            output.replace(target, with: .dictionary(mapped))
        }

        let layers = file.resolve(file.catalog["OCProperties"]).dictionary
        let config = file.resolve(layers?["D"]).dictionary
        let baseOff = config?["BaseState"]?.name == "OFF"
        let on = Set((file.resolve(config?["ON"]).array ?? []).compactMap(\.reference))
        let off = Set((file.resolve(config?["OFF"]).array ?? []).compactMap(\.reference))
        while let item = pending.popLast() {
            try Task.checkCancellation()
            if let stream = file.stream(item.source) {
                var dictionary = stream.dictionary
                dictionary["Length"] = nil
                let mapped = copy(.dictionary(dictionary)).dictionary ?? PDFDictionary()
                output.writeStream(item.target, dictionary: mapped, data: stream.data)
            } else {
                let value = file.object(item.source)
                let type = value.dictionary?["Type"]?.name
                if type == "OCG" {
                    groups.append(.reference(item.target))
                    if off.contains(item.source) || (baseOff && !on.contains(item.source)) {
                        hidden.append(.reference(item.target))
                    }
                }
                let mapped: PDFValue = type == "Pages" || type == "Page" || type == "Catalog" ? .null : copy(value)
                output.replace(item.target, with: mapped)
            }
        }
    }

    func document() throws -> Data {
        guard !pages.isEmpty else { throw PDFError("Select at least one page.") }
        var writer = output
        writer.replace(root, with: .dictionary(PDFDictionary([
            "Type": .name("Pages"), "Count": .integer(pages.count), "Kids": .array(pages),
        ])))
        var catalog = PDFDictionary(["Type": .name("Catalog"), "Pages": .reference(root)])
        if !groups.isEmpty {
            let config = PDFDictionary(["Order": .array(groups), "OFF": .array(hidden)])
            catalog["OCProperties"] = .dictionary(PDFDictionary(["OCGs": .array(groups), "D": .dictionary(config)]))
        }
        var trailer = PDFDictionary(["Root": .reference(writer.add(.dictionary(catalog)))])
        if let info, !info.keys.isEmpty { trailer["Info"] = .reference(writer.add(.dictionary(info))) }
        return writer.serialized(trailer: trailer)
    }
}
