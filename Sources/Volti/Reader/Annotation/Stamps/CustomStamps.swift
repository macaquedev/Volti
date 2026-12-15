import SwiftUI
import UIKit

/// Stamps the user added from images or SF Symbols, kept beside the built-in sets.
@MainActor
@Observable
final class CustomStamps {
    static let shared = CustomStamps()
    static let setID = "custom"

    private(set) var ids: [String]

    private static let maxPixels: CGFloat = 288
    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("CustomStamps", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ids = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: directory.appendingPathComponent("index.json")))) ?? []
    }

    var set: StampSet { StampSet(id: Self.setID, title: "Custom", stamps: ids.map(stamp(id:))) }

    func imageURL(for id: String) -> URL {
        directory.appendingPathComponent(String(id.dropFirst("img.".count))).appendingPathExtension("png")
    }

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
        let name = UUID().uuidString
        guard (try? png.write(to: directory.appendingPathComponent(name).appendingPathExtension("png"))) != nil else { return nil }
        ids.append("img.\(name)")
        save()
        return ids.last
    }

    @discardableResult
    func addSymbol(named name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard UIImage(systemName: trimmed) != nil else { return nil }
        let id = "sf.\(trimmed)"
        if !ids.contains(id) { ids.append(id); save() }
        return id
    }

    func remove(_ removed: Set<String>) {
        for id in removed where id.hasPrefix("img.") { try? FileManager.default.removeItem(at: imageURL(for: id)) }
        ids.removeAll { removed.contains($0) }
        save()
    }

    func moveToFront(_ id: String) {
        guard let index = ids.firstIndex(of: id) else { return }
        ids.insert(ids.remove(at: index), at: 0)
        save()
    }

    private func save() {
        try? JSONEncoder().encode(ids).write(to: indexURL)
    }
}
