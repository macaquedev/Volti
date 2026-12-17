import Foundation
import Observation

/// Stamps the user added from images or SF Symbols, kept beside the built-in sets.
@MainActor
@Observable
final class CustomStamps {
    static let shared = CustomStamps(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CustomStamps", isDirectory: true))

    private(set) var ids: [String]
    private var order: [String]

    private static let maxPixels: CGFloat = 288
    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    init(directory: URL) {
        self.directory = directory
        order = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: directory.appendingPathComponent("order.json")))) ?? []
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ids = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: directory.appendingPathComponent("index.json")))) ?? []
    }

    func imageURL(for id: String) -> URL {
        directory.appendingPathComponent(String(id.dropFirst("img.".count))).appendingPathExtension("png")
    }

    func storePNG(_ png: Data) -> String? {
        let id = "img.\(UUID().uuidString)"
        let url = imageURL(for: id)
        guard (try? png.write(to: url, options: .atomic)) != nil else { return nil }
        guard save(ids + [id]) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return id
    }

    @discardableResult
    func remove(_ removed: Set<String>) -> Bool {
        // Saved marks, clones and open undo stacks reference the PNG by ID.
        // Removing an item from the palette must preserve that original artwork.
        guard !removed.isEmpty, removed.isSubset(of: ids),
              save(ids.filter { !removed.contains($0) }) else { return false }
        saveOrder(order.filter { !removed.contains($0) })
        return true
    }

    // The old index remains authoritative for custom artwork. Optional presentation
    // order can never introduce an ID, hide a new stamp or duplicate a restored one.
    func orderedIDs(including builtIns: [String]) -> [String] {
        let available = builtIns + ids
        var remaining = Set(available)
        return (order + available).filter { remaining.remove($0) != nil }
    }

    @discardableResult
    func place(_ id: String, relativeTo target: String, after: Bool = false, including builtIns: [String]) -> Bool {
        var next = orderedIDs(including: builtIns)
        guard id != target, let from = next.firstIndex(of: id), let to = next.firstIndex(of: target) else { return false }
        next.remove(at: from)
        // Dragging replaces the target slot. Adding inserts immediately after the selection.
        next.insert(id, at: after && from > to ? to + 1 : to)
        return saveOrder(next)
    }

    @discardableResult
    private func saveOrder(_ next: [String]) -> Bool {
        let url = directory.appendingPathComponent("order.json")
        guard (try? JSONEncoder().encode(next).write(to: url, options: .atomic)) != nil else { return false }
        order = next
        return true
    }

    /// Restore catalog order and append custom stamps in their original index order.
    func resetOrder() -> Bool {
        indexIsCurrent() && saveOrder([])
    }

    // A failed initial read looks like an empty palette. Never replace an unreadable
    // index or membership that has changed since this palette loaded.
    private func indexIsCurrent() -> Bool {
        do {
            let data = try Data(contentsOf: indexURL)
            return try JSONDecoder().decode([String].self, from: data) == ids
        } catch CocoaError.fileReadNoSuchFile {
            return ids.isEmpty
        } catch { return false }
    }

    @discardableResult
    private func save(_ next: [String]) -> Bool {
        guard indexIsCurrent() else { return false }
        guard (try? JSONEncoder().encode(next).write(to: indexURL, options: .atomic)) != nil else { return false }
        ids = next
        return true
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
        let scale = min(1, Self.maxPixels / max(source.size.width, source.size.height))
        let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in source.draw(in: CGRect(origin: .zero, size: size)) }
        return storePNG(png)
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
