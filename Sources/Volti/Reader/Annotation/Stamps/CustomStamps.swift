import Foundation
import Observation

/// Stamps the user added from images or SF Symbols, kept beside the built-in sets.
@MainActor
@Observable
final class CustomStamps {
    static let shared = CustomStamps(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CustomStamps", isDirectory: true))
    static let setID = "custom"

    private(set) var ids: [String]

    private static let maxPixels: CGFloat = 288
    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    init(directory: URL) {
        self.directory = directory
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

    func remove(_ removed: Set<String>) {
        // Saved marks, clones and open undo stacks reference the PNG by ID.
        // Removing an item from the palette must preserve that original artwork.
        save(ids.filter { !removed.contains($0) })
    }

    func moveToFront(_ id: String) {
        guard ids.contains(id) else { return }
        save([id] + ids.filter { $0 != id })
    }

    @discardableResult
    private func save(_ next: [String]) -> Bool {
        guard (try? JSONEncoder().encode(next).write(to: indexURL, options: .atomic)) != nil else { return false }
        ids = next
        return true
    }
}

#if canImport(UIKit)
import UIKit

extension CustomStamps {
    var set: StampSet { StampSet(id: Self.setID, title: "Custom", stamps: ids.map(stamp(id:))) }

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
