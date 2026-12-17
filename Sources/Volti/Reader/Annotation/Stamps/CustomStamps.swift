import Foundation
import Observation

/// Stamps the user added from images or SF Symbols, kept beside the built-in sets.
@MainActor
@Observable
final class CustomStamps {
    static let shared = CustomStamps(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CustomStamps", isDirectory: true))

    private struct Order: Codable {
        private struct Header: Decodable { let version: Int }
        static let currentVersion = 1
        var version = currentVersion
        var ids: [String] = []
        var hidden: Set<String> = []

        static func load(_ data: Data?) -> Self {
            guard let data else { return Self() }
            let decoder = JSONDecoder()
            if let legacy = try? decoder.decode([String].self, from: data) { return Self(ids: legacy) }
            // A newer layout may have different fields. Display the default
            // order but retain its version so no mutation overwrites it.
            if let header = try? decoder.decode(Header.self, from: data), header.version != currentVersion {
                return Self(version: header.version)
            }
            guard let value = try? decoder.decode(Self.self, from: data),
                  value.hidden.isDisjoint(with: value.ids) else { return Self() }
            return value
        }

        func encoded() throws -> Data {
            // Preserve the original array format whenever no stock is hidden.
            if hidden.isEmpty { return try JSONEncoder().encode(ids) }
            return try JSONEncoder().encode(self)
        }
    }

    private(set) var ids: [String] = []
    private var order = Order()
    @ObservationIgnored private var indexData: Data?
    @ObservationIgnored private var orderData: Data?

    private static let maxPixels: CGFloat = 288
    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("index.json") }
    private var orderURL: URL { directory.appendingPathComponent("order.json") }

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode([String].self, from: data) {
            indexData = data
            ids = saved
        }
        orderData = try? Data(contentsOf: orderURL)
        order = Order.load(orderData)
    }

    func imageURL(for id: String) -> URL {
        directory.appendingPathComponent(String(id.dropFirst("img.".count))).appendingPathExtension("png")
    }

    func storePNG(_ png: Data) -> String? {
        storePNG(png) { save(ids + [$0]) }
    }

    /// Publish a picker selection in its original order with one catalog update.
    func insertPNGs(_ pngs: [Data], after anchor: String?, including builtIns: [String]) -> [String]? {
        var next = order
        next.ids = orderedIDs(including: builtIns)
        var insertion = next.ids.endIndex
        if let anchor {
            guard let index = next.ids.firstIndex(of: anchor) else { return nil }
            insertion = index + 1
        }
        return storePNGs(pngs) { added in
            next.ids.insert(contentsOf: added, at: insertion)
            return save(ids + added, order: next)
        }
    }

    /// Editing replaces the palette slot. Saved marks and undo stacks retain
    /// the original ID and must always resolve to the same artwork.
    func publish(_ png: Data, source: String, replacing: Bool, including builtIns: [String]) -> String? {
        var next = order
        next.ids = orderedIDs(including: builtIns)
        guard let slot = next.ids.firstIndex(of: source) else { return nil }
        if source.hasPrefix("img.") {
            guard UUID(uuidString: String(source.dropFirst(4))) != nil,
                  let original = try? Data(contentsOf: imageURL(for: source)), !original.isEmpty else { return nil }
        }
        return storePNG(png) { id in
            var members = ids
            if replacing {
                next.ids[slot] = id
                if builtIns.contains(source) { next.hidden.insert(source) }
                if let index = members.firstIndex(of: source) {
                    members[index] = id
                    members.removeAll { $0 == source }
                } else { members.append(id) }
            } else {
                next.ids.insert(id, at: slot + 1)
                members.append(id)
            }
            return save(members, order: next)
        }
    }

    private func storePNG(_ png: Data, commit: (String) -> Bool) -> String? {
        storePNGs([png]) { commit($0[0]) }?.first
    }

    private func storePNGs(_ pngs: [Data], commit: ([String]) -> Bool) -> [String]? {
        guard !pngs.isEmpty, isCurrent else { return nil }
        var written: [String] = []
        for png in pngs {
            let id = "img.\(UUID().uuidString)"
            guard !png.isEmpty, (try? png.write(to: imageURL(for: id), options: .withoutOverwriting)) != nil else { break }
            written.append(id)
        }
        if written.count == pngs.count, commit(written) { return written }
        // If a concurrent writer kept a new ID, leave its artwork intact.
        if matches(indexURL, indexData) {
            for (id, png) in zip(written, pngs) {
                let url = imageURL(for: id)
                if matches(url, png) { try? FileManager.default.removeItem(at: url) }
            }
        }
        return nil
    }

    @discardableResult
    func remove(_ removed: Set<String>) -> Bool {
        remove(removed, including: [])
    }

    @discardableResult
    func remove(_ removed: Set<String>, including builtIns: [String]) -> Bool {
        guard !removed.isEmpty, removed.isSubset(of: orderedIDs(including: builtIns)) else { return false }
        var next = order
        next.ids.removeAll { removed.contains($0) }
        next.hidden.formUnion(removed.intersection(builtIns))
        return save(ids.filter { !removed.contains($0) }, order: next)
    }

    // The index remains authoritative for custom membership. Only stock
    // artwork can be hidden by the optional order file.
    func orderedIDs(including builtIns: [String]) -> [String] {
        let available = builtIns.filter { !order.hidden.contains($0) } + ids
        var remaining = Set(available)
        return (order.ids + available).filter { remaining.remove($0) != nil }
    }

    @discardableResult
    func place(_ id: String, relativeTo target: String, after: Bool = false, including builtIns: [String]) -> Bool {
        var next = order
        next.ids = orderedIDs(including: builtIns)
        guard id != target, let from = next.ids.firstIndex(of: id), let to = next.ids.firstIndex(of: target) else { return false }
        next.ids.remove(at: from)
        // Dragging replaces the target slot. Adding inserts immediately after the selection.
        next.ids.insert(id, at: after && from > to ? to + 1 : to)
        return save(ids, order: next)
    }

    /// Restore catalog order and append custom stamps in their original index order.
    func resetOrder() -> Bool {
        save(ids, order: Order())
    }

    private func matches(_ url: URL, _ expected: Data?) -> Bool {
        do { return try Data(contentsOf: url) == expected }
        catch CocoaError.fileReadNoSuchFile { return expected == nil }
        catch { return false }
    }

    private var isCurrent: Bool {
        order.version == Order.currentVersion && matches(indexURL, indexData) && matches(orderURL, orderData)
    }

    // Commit membership first so an interrupted stock edit cannot hide the
    // source before publishing its replacement. Never roll back a newer index.
    private func save(_ next: [String], order layout: Order? = nil) -> Bool {
        guard isCurrent else { return false }
        do {
            let updated = next == ids ? nil : try JSONEncoder().encode(next)
            let presentation = try layout?.encoded()
            if let updated { try updated.write(to: indexURL, options: .atomic) }
            if let presentation, let layout {
                guard matches(indexURL, updated ?? indexData), matches(orderURL, orderData),
                      (try? presentation.write(to: orderURL, options: .atomic)) != nil else {
                    if let updated, matches(indexURL, updated) {
                        if let indexData { try indexData.write(to: indexURL, options: .atomic) }
                        else { try FileManager.default.removeItem(at: indexURL) }
                    }
                    return false
                }
                orderData = presentation
                order = layout
            }
            if let updated {
                indexData = updated
                ids = next
            }
            return true
        } catch { return false }
    }
}

#if canImport(UIKit)
import UIKit

extension CustomStamps {
    func stamp(id: String) -> Stamp {
        if id.hasPrefix("img.") { return Stamp(id: id, title: "Image", artwork: .image(imageURL(for: id))) }
        return Stamp.symbol(String(id.dropFirst("sf.".count)))
    }

    @discardableResult
    func addImage(_ data: Data) -> String? {
        guard let source = UIImage(data: data) else { return nil }
        return Self.normalizedPNG(source).flatMap { storePNG($0) }
    }

    static func normalizedPNG(_ source: UIImage) -> Data? {
        guard source.size.width > 0, source.size.height > 0 else { return nil }
        let scale = min(1, Self.maxPixels / max(source.size.width, source.size.height))
        let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            source.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    @discardableResult
    func addSymbol(named name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard UIImage(systemName: trimmed) != nil else { return nil }
        let id = "sf.\(trimmed)"
        guard ids.contains(id) || save(ids + [id]) else { return nil }
        return id
    }
}
#endif
