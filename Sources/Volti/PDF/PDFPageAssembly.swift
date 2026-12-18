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

    private typealias ReplyTarget = (page: PDFReference, annotation: PDFReference)

    /// Only plain image pages can share their image streams between copies.
    /// Keep the ordinary graph for annotations, forms, colour overrides and masks.
    private static func simplePageImages(_ pages: [PDFPageEntry], in file: PDFFile) throws -> Set<PDFReference> {
        guard file.security == nil else { return [] }
        let pageKeys: Set<String> = ["Type", "Parent", "Resources", "Contents", "Annots", "Rotate", "UserUnit",
                                     "MediaBox", "CropBox", "TrimBox", "BleedBox", "ArtBox"]
        let imageKeys: Set<String> = ["Type", "Subtype", "ColorSpace", "Filter", "Width", "Height",
                                      "BitsPerComponent", "Interpolate", "Length"]
        var images = Set<PDFReference>()
        var seenResources = Set<PDFReference>()
        var seenObjectTables = Set<PDFReference>()
        for page in pages {
            try Task.checkCancellation()
            let leaf = page.dictionary
            guard leaf.keys.allSatisfy(pageKeys.contains),
                  leaf["Annots"] == nil || leaf["Annots"] == .null || file.resolve(leaf["Annots"]).array?.isEmpty == true
            else { return [] }
            guard let entry = leaf["Resources"], entry != .null else { continue }
            if let ref = entry.reference, !seenResources.insert(ref).inserted { continue }
            guard let resources = file.resolve(entry).dictionary,
                  resources.keys.allSatisfy({ $0 == "ProcSet" || $0 == "XObject" })
            else { return [] }
            if let procSet = resources["ProcSet"] {
                guard let names = file.resolve(procSet).array, names.allSatisfy({ $0.name != nil }) else { return [] }
            }
            guard let entry = resources["XObject"] else { continue }
            if let ref = entry.reference, !seenObjectTables.insert(ref).inserted { continue }
            guard let objects = file.resolve(entry).dictionary else { return [] }
            for (_, object) in objects.entries {
                guard let ref = object.reference else { return [] }
                if !images.insert(ref).inserted { continue }
                let image = file.object(ref).dictionary
                guard let image, image.keys.allSatisfy(imageKeys.contains),
                      image["Type"] == .name("XObject"), image["Subtype"] == .name("Image"),
                      case .integer(let width) = image["Width"], width > 0,
                      case .integer(let height) = image["Height"], height > 0,
                      case .integer(let bits) = image["BitsPerComponent"], [1, 2, 4, 8, 16].contains(bits),
                      case .integer(let length) = image["Length"], length >= 0,
                      let space = image["ColorSpace"]?.name, ["DeviceGray", "DeviceRGB", "DeviceCMYK"].contains(space),
                      [nil, .name("FlateDecode"), .name("DCTDecode")].contains(image["Filter"]),
                      [nil, .bool(false), .bool(true)].contains(image["Interpolate"])
                else { return [] }
            }
        }
        return images
    }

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

    /// Parse the page tree once even when the same document feeds several sections.
    struct Source {
        let file: PDFFile
        let pages: [PDFPageEntry]
        private let baseOff: Bool
        private let on: Set<PDFReference>
        private let off: Set<PDFReference>

        // The output catalog has no destination tables. Expand local names to
        // explicit destinations so copies and merged files need no global names.
        private let legacy: PDFDictionary
        private let named: [Data: PDFValue]

        private static func destinations(in file: PDFFile, root: PDFValue?) throws -> [Data: PDFValue] {
            var result: [Data: PDFValue] = [:]
            guard let root else { return [:] }
            var pending = [root]
            var seen = Set<PDFReference>()
            while let node = pending.popLast() {
                try Task.checkCancellation()
                if let ref = node.reference, !seen.insert(ref).inserted { continue }
                guard let tree = file.resolve(node).dictionary else { continue }
                if let kids = file.resolve(tree["Kids"]).array {
                    // Name-tree children must be indirect. Avoid cycles via indirect Kids arrays.
                    pending += kids.filter { $0.reference != nil }
                }
                guard let pairs = file.resolve(tree["Names"]).array else { continue }
                for i in stride(from: 1, to: pairs.count, by: 2) {
                    if let name = file.resolve(pairs[i - 1]).stringData { result[name] = pairs[i] }
                }
            }
            return result
        }

        fileprivate func destination(_ value: PDFValue) -> PDFValue {
            let entry: PDFValue?
            switch file.resolve(value) {
            case .name(let key): entry = legacy[key]
            case .string(let key): entry = named[key]
            default: return value
            }
            guard let entry else { return value }
            let target = file.resolve(entry).dictionary?["D"] ?? entry
            // Do not recursively expand malformed names or nested dictionaries.
            guard let array = file.resolve(target).array, array.first?.reference != nil,
                  array.allSatisfy({ $0.dictionary == nil && $0.array == nil }) else { return value }
            return target
        }

        init(_ file: PDFFile) throws {
            if let error = file.encryptionProblem { throw PDFError(error) }
            if let security = file.security, security.permissions & 16 == 0 {
                throw PDFError("This document does not permit copying pages.")
            }
            self.file = file
            pages = try file.pages()
            let catalog = file.catalog
            legacy = file.resolve(catalog["Dests"]).dictionary ?? PDFDictionary()
            named = try Self.destinations(in: file, root: file.resolve(catalog["Names"]).dictionary?["Dests"])
            let layers = file.optionalContent
            baseOff = file.resolve(layers.defaults["BaseState"]).name == "OFF"
            on = Set(layers.on.compactMap(\.reference))
            off = Set(layers.off.compactMap(\.reference))
        }

        func isHidden(_ layer: PDFReference) -> Bool {
            off.contains(layer) || (baseOff && !on.contains(layer))
        }
    }

    mutating func append(file: PDFFile, pages selection: Range<Int>? = nil) throws {
        let source = try Source(file)
        let range = selection ?? source.pages.indices
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= source.pages.count else {
            throw PDFError("Select a valid page range.")
        }
        try append(source, selecting: range.map { ($0, 0) })
    }

    /// Each occurrence gets a separate object graph for independently editable
    /// embedded annotations. Internal links prefer the matching occurrence of the
    /// target page, falling back to its first copy when only one was selected.
    mutating func append(_ source: Source, selecting selection: [(page: Int, rotation: Int)]) throws {
        let file = source.file
        guard !selection.isEmpty, selection.allSatisfy({
            source.pages.indices.contains($0.page) && $0.rotation.isMultiple(of: 90)
        }) else { throw PDFError("Invalid page or rotation.") }
        if pages.isEmpty {
            var attributes = PDFDictionary()
            for (key, value) in file.info.entries {
                if let bytes = file.resolve(value).stringData { attributes[key] = .string(bytes) }
            }
            info = attributes
        } else {
            info = nil
        }
        var first: [PDFReference: PDFReference] = [:]
        var counts: [Int: Int] = [:]
        var occurrences: [[(PDFPageEntry, PDFReference, Int)]] = []
        for (index, rotation) in selection {
            let page = source.pages[index]
            let target = output.reserve()
            pages.append(.reference(target))
            let occurrence = counts[index, default: 0]
            counts[index] = occurrence + 1
            if occurrence == 0 { first[page.reference] = target }
            if occurrences.count == occurrence { occurrences.append([]) }
            occurrences[occurrence].append((page, target, rotation))
        }
        var excluded = Set(source.pages.map(\.reference)).subtracting(first.keys)
        var annotationPages: [PDFReference: PDFReference] = [:]
        var sharedAnnotations = Set<PDFReference>()
        if !excluded.isEmpty || occurrences.count > 1 {
            // A reply can reach another page's annotation through /IRT even
            // when the target has no /P link back to its page. Keep objects
            // listed on a selected page if a producer reused a reference.
            var selectedMarks = Set<PDFReference>()
            var excludedMarks = Set<PDFReference>()
            for page in source.pages {
                try Task.checkCancellation()
                guard let marks = file.resolve(page.dictionary["Annots"]).array else { continue }
                if first[page.reference] == nil {
                    excludedMarks.formUnion(marks.compactMap(\.reference))
                } else {
                    let refs = marks.compactMap(\.reference)
                    selectedMarks.formUnion(refs)
                    if occurrences.count > 1 {
                        for ref in refs {
                            if let owner = annotationPages.updateValue(page.reference, forKey: ref), owner != page.reference {
                                sharedAnnotations.insert(ref)
                            }
                        }
                    }
                }
            }
            excluded.formUnion(excludedMarks.subtracting(selectedMarks))
        }
        var firstReplies: [PDFReference: ReplyTarget] = [:]
        var imageCandidates = occurrences.count > 1
            ? try Self.simplePageImages(occurrences[0].map { $0.0 }, in: file) : []
        for (index, group) in occurrences.enumerated() {
            try Task.checkCancellation()
            let copied = try appendGroup(group, source: source, first: first, excluded: excluded, firstReplies: firstReplies,
                                         imageCandidates: &imageCandidates)
            if index == 0 {
                // Group zero visits every selected page once. Later groups can
                // reuse its scan data through the same lookup as page links.
                for image in imageCandidates {
                    if let target = copied[image] { first[image] = target }
                }
                imageCandidates.removeAll()
                for (ref, page) in annotationPages where !sharedAnnotations.contains(ref) {
                    if let annotation = copied[ref] { firstReplies[ref] = (page, annotation) }
                }
            }
        }
    }

    private mutating func appendGroup(_ group: [(PDFPageEntry, PDFReference, Int)], source: Source,
                                      first: [PDFReference: PDFReference], excluded: Set<PDFReference>,
                                      firstReplies: [PDFReference: ReplyTarget],
                                      imageCandidates: inout Set<PDFReference>) throws -> [PDFReference: PDFReference] {
        let file = source.file
        var references: [PDFReference: PDFReference] = [:]
        for (page, target, _) in group { references[page.reference] = target }

        func includedDestination(_ entry: PDFValue) -> PDFValue? {
            let destination = source.destination(entry)
            if let target = file.resolve(destination).array?.first?.reference, excluded.contains(target) { return nil }
            return destination
        }

        // Drop the whole action before its reference enters the copy queue.
        // A GoTo without its destination would leave a broken link.
        func omittedAction(_ value: PDFValue) -> Bool {
            guard let action = file.resolve(value).dictionary,
                  file.resolve(action["S"]).name == "GoTo", let target = action["D"] else { return false }
            return includedDestination(target) == nil
        }

        // Indirect references form a graph. Queue each object once, including
        // shared fonts, photos, cyclic annotations and their appearance streams.
        var pending: [(source: PDFReference, target: PDFReference)] = []
        func copy(_ value: PDFValue) -> PDFValue {
            switch value {
            case .reference(let old):
                if let new = references[old] ?? first[old] { return .reference(new) }
                guard !excluded.contains(old), old != file.catalogReference else { return .null }
                let new = output.reserve()
                references[old] = new
                pending.append((old, new))
                return .reference(new)
            case .array(let values):
                return .array(values.map(copy))
            case .dictionary(let dictionary):
                var result = PDFDictionary()
                let detached = dictionary["IRT"]?.reference.map(excluded.contains) == true
                for (key, entry) in dictionary.entries {
                    if key == "AP", !imageCandidates.isEmpty { imageCandidates.removeAll() }
                    if detached && (key == "IRT" || key == "RT") { continue }
                    // When an occurrence lacks the reply's parent page, reference its
                    // first listed annotation instead of creating an unlisted copy.
                    if key == "IRT", let ref = entry.reference, let parent = firstReplies[ref], references[parent.page] == nil {
                        result[key] = .reference(parent.annotation)
                        continue
                    }
                    if !excluded.isEmpty {
                        if key == "A", omittedAction(entry) { continue }
                        if key == "Next", file.resolve(dictionary["S"]).name != nil {
                            if let chain = file.resolve(entry).array {
                                let kept = chain.filter { !omittedAction($0) }
                                if kept.count != chain.count {
                                    if !kept.isEmpty { result[key] = .array(kept.map(copy)) }
                                    continue
                                }
                            } else if omittedAction(entry) { continue }
                        }
                    }
                    if key == "Dest" || (key == "D" && file.resolve(dictionary["S"]).name == "GoTo") {
                        guard let destination = includedDestination(entry) else { continue }
                        result[key] = copy(destination)
                    } else {
                        result[key] = copy(entry)
                    }
                }
                return .dictionary(result)
            default:
                return value
            }
        }

        for (page, target, rotation) in group {
            var leaf = page.dictionary
            leaf["Parent"] = nil
            if rotation % 360 != 0 {
                leaf["Rotate"] = .integer((page.geometry.rotation + rotation % 360 + 360) % 360)
            }
            guard var mapped = copy(.dictionary(leaf)).dictionary else {
                throw PDFError("Could not copy a PDF page.")
            }
            mapped["Parent"] = .reference(root)
            output.replace(target, with: .dictionary(mapped))
        }

        while let item = pending.popLast() {
            try Task.checkCancellation()
            let (value, stream) = try file.fetch(item.source, includingStream: true)
            if let stream {
                var dictionary = stream.dictionary
                dictionary["Length"] = nil
                let mapped = copy(.dictionary(dictionary)).dictionary ?? PDFDictionary()
                output.writeStream(item.target, dictionary: mapped, data: stream.data)
                if imageCandidates.contains(item.source), stream.dictionary["Length"] != .integer(stream.data.count) {
                    imageCandidates.remove(item.source)
                }
            } else {
                if !imageCandidates.isEmpty { imageCandidates.remove(item.source) }
                let type = file.resolve(value.dictionary?["Type"]).name
                if type == "OCG" {
                    groups.append(.reference(item.target))
                    if source.isHidden(item.source) {
                        hidden.append(.reference(item.target))
                    }
                }
                let mapped: PDFValue = type == "Pages" || type == "Page" || type == "Catalog" ? .null : copy(value)
                output.replace(item.target, with: mapped)
            }
        }
        return references
    }

    /// Rearrangement copies each source graph together, then interleaves
    /// the resulting pages without duplicating any of their shared resources.
    func document(pageOrder: [Int]? = nil, includeSourceInfo: Bool = true) throws -> Data {
        guard !pages.isEmpty else { throw PDFError("Select at least one page.") }
        let ordered: [PDFValue]
        if let pageOrder {
            guard pageOrder.count == pages.count, Set(pageOrder) == Set(pages.indices) else {
                throw PDFError("Invalid PDF page order.")
            }
            ordered = pageOrder.map { pages[$0] }
        } else {
            ordered = pages
        }
        var writer = output
        writer.replace(root, with: .dictionary(PDFDictionary([
            "Type": .name("Pages"), "Count": .integer(pages.count), "Kids": .array(ordered),
        ])))
        var catalog = PDFDictionary(["Type": .name("Catalog"), "Pages": .reference(root)])
        if !groups.isEmpty {
            let config = PDFDictionary(["Order": .array(groups), "OFF": .array(hidden)])
            catalog["OCProperties"] = .dictionary(PDFDictionary(["OCGs": .array(groups), "D": .dictionary(config)]))
        }
        var trailer = PDFDictionary(["Root": .reference(writer.add(.dictionary(catalog)))])
        if includeSourceInfo, let info, !info.keys.isEmpty { trailer["Info"] = .reference(writer.add(.dictionary(info))) }
        return writer.serialized(trailer: trailer)
    }
}
