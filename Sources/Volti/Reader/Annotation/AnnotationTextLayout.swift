import UIKit

/// The editor, layer renderer and PDF writer all lay out text in page units.
/// Scaling the finished layout keeps line breaks stable across zoom and export.
@MainActor
struct AnnotationTextLayout {
    struct Line {
        let text: String
        let origin: CGPoint
        let baseline: CGPoint
    }

    static let defaultWidth: CGFloat = 209
    static let minimumWidth: CGFloat = 60
    static let handleY: CGFloat = 18
    static let padding = UIEdgeInsets(top: 12, left: 6, bottom: 9, right: 6)

    let box: CGRect
    let insets: UIEdgeInsets
    private let storage: NSTextStorage
    private let manager: NSLayoutManager
    private let glyphs: NSRange

    private var textOrigin: CGPoint { CGPoint(x: box.minX + insets.left, y: box.minY + insets.top) }

    init(_ mark: AnnotationMark) {
        let padding = Self.padding
        let lineWidth = mark.textWidth.map { max(1, $0 - padding.left - padding.right) } ?? 10_000
        let container = NSTextContainer(size: CGSize(width: lineWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let manager = NSLayoutManager()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        let storage = NSTextStorage(string: mark.content, attributes: [
            .font: mark.font, .foregroundColor: RGBA(hex: mark.colour).uiColor, .paragraphStyle: paragraph,
        ])
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        self.storage = storage
        self.manager = manager
        glyphs = manager.glyphRange(for: container)
        let used = manager.usedRect(for: container)
        let height = mark.content.isEmpty ? 0 : max(used.maxY, manager.extraLineFragmentUsedRect.maxY)
        let boxHeight = max(Self.handleY * 2, height + padding.top + padding.bottom)
        if let width = mark.textWidth {
            box = CGRect(x: mark.x, y: mark.y, width: width, height: boxHeight)
            insets = padding
        } else {
            // Legacy text was centered as a block. Preserve its anchor until
            // the user explicitly resizes it into a wrapping box.
            let width = max(Self.minimumWidth, ceil(used.width) + padding.left + padding.right)
            box = CGRect(x: mark.x - width / 2, y: mark.y - boxHeight / 2, width: width, height: boxHeight)
            let leading = (width - used.width) / 2
            let vertical = (boxHeight - height) / 2
            insets = UIEdgeInsets(top: vertical, left: leading, bottom: vertical, right: padding.right)
        }
    }

    /// Soft wraps are used only for painting. The stored string retains the
    /// explicit line breaks and Unicode content typed by the reader.
    var lines: [Line] {
        var result: [Line] = []
        let origin = textOrigin
        manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, range, _ in
            guard range.length > 0 else { return }
            let characters = manager.characterRange(forGlyphRange: range, actualGlyphRange: nil)
            let text = (storage.string as NSString).substring(with: characters).trimmingCharacters(in: .newlines)
            let start = CGPoint(x: origin.x + fragment.minX, y: origin.y + fragment.minY)
            let offset = manager.location(forGlyphAt: range.location)
            result.append(Line(text: text, origin: start, baseline: CGPoint(x: start.x + offset.x, y: start.y + offset.y)))
        }
        return result
    }

    func draw(transform: CGAffineTransform) {
        guard glyphs.length != 0, let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        context.concatenate(transform)
        manager.drawGlyphs(forGlyphRange: glyphs, at: textOrigin)
        context.restoreGState()
    }
}
