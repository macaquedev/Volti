import Foundation

/// Only controls annotations already embedded in the source PDF. The app's
/// editable layers and exported files are independent of these preferences.
struct PDFAnnotationVisibility: OptionSet, Sendable {
    let rawValue: Int

    static let drawings = Self(rawValue: 1 << 0)
    static let hyperlinks = Self(rawValue: 1 << 1)
    static let text = Self(rawValue: 1 << 2)
    static let shapes = Self(rawValue: 1 << 3)
    static let markup = Self(rawValue: 1 << 4)
    static let other = Self(rawValue: 1 << 5)
    static let all: Self = [.drawings, .hyperlinks, .text, .shapes, .markup, .other]

    static let key = "setting.pdfAnnotationVisibility"
    static var current: Self {
        let mask = UserDefaults.standard.object(forKey: key) as? Int ?? all.rawValue
        return Self(rawValue: mask).intersection(.all)
    }

    func shows(_ subtype: String?) -> Bool {
        let name = subtype ?? ""
        let kind: Self
        switch name.drop(while: { $0 == "/" }).lowercased() {
        case "ink": kind = .drawings
        case "link": kind = .hyperlinks
        case "text", "freetext": kind = .text
        case "line", "square", "circle", "polygon", "polyline": kind = .shapes
        case "highlight", "underline", "squiggly", "strikeout": kind = .markup
        default: kind = .other
        }
        return contains(kind)
    }
}

/// The displayed CropBox is bottom-left in the renderer, top-left in the reader.
struct PDFInternalLink {
    let paperBounds: CGRect
    let target: Int
    private let area: CGRect

    init?(bounds: CGRect, paper: CGRect, target: Int) {
        let rect = bounds.intersection(paper)
        guard !rect.isNull, !rect.isEmpty, !paper.isEmpty else { return nil }
        paperBounds = rect
        self.target = target
        area = CGRect(x: rect.minX / paper.width, y: 1 - rect.maxY / paper.height,
                      width: rect.width / paper.width, height: rect.height / paper.height)
    }

    static func target(in links: [Self], frame: PageFrame, at point: CGPoint) -> Int? {
        guard !links.isEmpty, let local = frame.paperPoint(at: point) else { return nil }
        return links.last { $0.area.contains(local) }?.target
    }
}

extension PageFrame {
    /// Inverse of viewPoint. A crop may include blank padding outside the PDF.
    func paperPoint(at unit: CGPoint) -> CGPoint? {
        guard PageCrop.full.contains(unit) else { return nil }
        let paper = CGPoint(x: region.minX + unit.x * region.width, y: region.minY + unit.y * region.height)
        let local = Self.rotate(paper, degrees: -angle, aspect: aspect)
        return PageCrop.full.contains(local) ? local : nil
    }
}
