@preconcurrency import PDFKit
import SwiftUI
import UIKit
import VisionKit

enum GeneratedPDF {
    static func temporaryURL(named name: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(name).pdf")
    }

    static var timestamp: String {
        Date().formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
    }
}

// MARK: Scan

struct ScanTool: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var scanning = false
    @State private var saving = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "doc.viewfinder")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(Theme.panel.accent)
                .padding(.top, 70)
            Text("Photograph paper music with the camera. Pages are straightened and saved as a new score.")
                .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText).multilineTextAlignment(.center)
                .padding(.horizontal, 60)
            if VNDocumentCameraViewController.isSupported {
                PillTextButton(title: saving ? "Saving\u{2026}" : "Start Scanning", isEnabled: !saving, isProminent: true) { scanning = true }
                    .accessibilityIdentifier("menu.tool.scan.start")
            } else {
                Text("This iPad's camera can't scan documents.")
                    .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { images in
                scanning = false
                save(images)
            } onCancel: {
                scanning = false
            }
            .ignoresSafeArea()
        }
    }

    private func save(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        saving = true
        let url = GeneratedPDF.temporaryURL(named: "Scan \(GeneratedPDF.timestamp)")
        Task {
            await Task.detached(priority: .userInitiated) { Self.writePDF(images, to: url) }.value
            await app.importGenerated(url)
            saving = false
            shell.dismissPanel()
        }
    }

    nonisolated private static func writePDF(_ images: [UIImage], to url: URL) {
        let letter = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: letter)
        try? renderer.writePDF(to: url) { context in
            for image in images {
                let size = image.size
                let bounds = size.width > size.height ? CGRect(x: 0, y: 0, width: 792, height: 612) : letter
                context.beginPage(withBounds: bounds, pageInfo: [:])
                let scale = min(bounds.width / size.width, bounds.height / size.height)
                let drawn = CGSize(width: size.width * scale, height: size.height * scale)
                image.draw(in: CGRect(x: (bounds.width - drawn.width) / 2, y: (bounds.height - drawn.height) / 2,
                                      width: drawn.width, height: drawn.height))
            }
        }
    }
}

private struct DocumentScanner: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage]) -> Void
        let onCancel: () -> Void

        init(onFinish: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) {
            self.onFinish = onFinish
            self.onCancel = onCancel
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish((0..<scan.pageCount).map(scan.imageOfPage(at:)))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onCancel() }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            DebugLog.write("scan failed: \(error.localizedDescription)")
            onCancel()
        }
    }
}

// MARK: Templates

enum PaperTemplate: String, CaseIterable, Identifiable {
    case blank, staves12, staves10, grandStaff, tablature

    var id: String { rawValue }

    var title: String {
        switch self {
        case .staves12: "Staff Paper (12 staves)"
        case .staves10: "Staff Paper (10 staves)"
        case .grandStaff: "Piano (6 systems)"
        case .tablature: "Guitar Tablature"
        case .blank: "Blank"
        }
    }

    /// Each group is a number of lines drawn together; groups are spaced evenly down the page.
    var groups: [Int] {
        switch self {
        case .staves12: Array(repeating: 5, count: 12)
        case .staves10: Array(repeating: 5, count: 10)
        case .grandStaff: Array(repeating: 5, count: 12)
        case .tablature: Array(repeating: 6, count: 8)
        case .blank: []
        }
    }

    var pairsSystems: Bool { self == .grandStaff }

    func draw(in rect: CGRect, context: CGContext) {
        let margin = rect.width * 0.08
        let top = rect.minY + rect.height * 0.08
        let usable = rect.height * 0.86
        let count = groups.count
        guard count > 0 else { return }
        let slot = usable / CGFloat(count)
        let lineGap = min(slot / 9, rect.height * 0.0105)
        context.setStrokeColor(UIColor.black.cgColor)
        context.setLineWidth(max(0.6, rect.height * 0.0009))
        for (index, lines) in groups.enumerated() {
            var y = top + CGFloat(index) * slot + (pairsSystems && index % 2 == 1 ? -slot * 0.25 : 0)
            let firstY = y
            for _ in 0..<lines {
                context.move(to: CGPoint(x: rect.minX + margin, y: y))
                context.addLine(to: CGPoint(x: rect.maxX - margin, y: y))
                y += lineGap
            }
            context.strokePath()
            if pairsSystems && index % 2 == 1 {
                let previousTop = top + CGFloat(index - 1) * slot
                context.move(to: CGPoint(x: rect.minX + margin, y: previousTop))
                context.addLine(to: CGPoint(x: rect.minX + margin, y: y - lineGap))
                context.strokePath()
            } else if !pairsSystems {
                context.move(to: CGPoint(x: rect.minX + margin, y: firstY))
                context.addLine(to: CGPoint(x: rect.minX + margin, y: y - lineGap))
                context.move(to: CGPoint(x: rect.maxX - margin, y: firstY))
                context.addLine(to: CGPoint(x: rect.maxX - margin, y: y - lineGap))
                context.strokePath()
            }
        }
    }
}

enum PaperSize: String, CaseIterable, Identifiable {
    case letter, a4

    var id: String { rawValue }
    var title: String { self == .letter ? "Letter" : "A4" }
    var bounds: CGRect { self == .letter ? CGRect(x: 0, y: 0, width: 612, height: 792) : CGRect(x: 0, y: 0, width: 595, height: 842) }
}

struct TemplatesTool: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var selected: [PaperTemplate] = []
    @State private var pages = 1
    private let size = Locale.current.region?.identifier == "US" ? PaperSize.letter : .a4

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: "Templates", topInset: 12, height: 64) {
                CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                    .accessibilityIdentifier("menu.tool.close")
            } trailing: {
                PillTextButton(title: "Save", isEnabled: !selected.isEmpty, action: create)
                    .accessibilityIdentifier("menu.tool.templates.create")
            }
            HStack(spacing: 10) {
                Spacer()
                Text("\(pages) \(pages == 1 ? "Page" : "Pages")").font(.system(size: 15)).foregroundStyle(Theme.panel.primaryText)
                HStack(spacing: 0) {
                    stepButton("minus", enabled: pages > 1) { pages -= 1 }
                    Rectangle().fill(Theme.panel.secondaryText.opacity(0.4)).frame(width: 1, height: 20)
                    stepButton("plus", enabled: pages < 40) { pages += 1 }
                }
                .background(Theme.panel.group, in: Capsule())
            }
            .padding(.horizontal, 14).frame(height: 44)
            .background(Theme.panel.group.opacity(0.6), in: Capsule())
            .padding(.horizontal, 6)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 88), GridItem(.flexible())], spacing: 24) {
                    ForEach(PaperTemplate.allCases) { option in cell(option) }
                }
                .padding(.horizontal, 60).padding(.top, 24).padding(.bottom, 24)
            }
        }
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.panel.primaryText.opacity(enabled ? 1 : 0.35))
                .frame(width: 44, height: 30)
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(symbol == "plus" ? "More pages" : "Fewer pages")
    }

    private func cell(_ option: PaperTemplate) -> some View {
        let isSelected = selected.contains(option)
        return Button {
            if let index = selected.firstIndex(of: option) { selected.remove(at: index) } else { selected.append(option) }
        } label: {
            Canvas { context, canvasSize in
                let rect = CGRect(origin: .zero, size: canvasSize)
                context.fill(Path(rect), with: .color(Theme.page.paper))
                context.withCGContext { option.draw(in: rect, context: $0) }
            }
            .aspectRatio(size.bounds.width / size.bounds.height, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(isSelected ? Theme.panel.accent : Color.gray)
                    .padding(8)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("menu.tool.templates.\(option.rawValue)")
    }

    private func create() {
        let url = GeneratedPDF.temporaryURL(named: selected.count == 1 ? selected[0].title : "Templates")
        let renderer = UIGraphicsPDFRenderer(bounds: size.bounds)
        try? renderer.writePDF(to: url) { context in
            for template in selected {
                for _ in 0..<pages {
                    context.beginPage()
                    template.draw(in: size.bounds, context: context.cgContext)
                }
            }
        }
        Task {
            await app.importGenerated(url)
            shell.dismissPanel()
        }
    }
}

struct RearrangedPage: Identifiable, Hashable {
    let id = UUID()
    let source: Int
    var rotation: Int
    var startsSection = false

    static let blankSource = -1
    var isBlank: Bool { source == Self.blankSource }

    nonisolated static func write(_ pages: [RearrangedPage], from source: URL, to destination: URL) -> Bool {
        guard let original = PDFDocument(url: source), !original.isEncrypted, !original.isLocked else { return false }
        let output = PDFDocument()
        for (index, page) in pages.enumerated() {
            let copy: PDFPage
            if page.isBlank {
                let bounds = original.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
                let blank = PDFPage()
                blank.setBounds(bounds, for: .mediaBox)
                copy = blank
            } else if let existing = original.page(at: page.source)?.copy() as? PDFPage {
                copy = existing
            } else { continue }
            copy.rotation = (copy.rotation + page.rotation) % 360
            output.insert(copy, at: index)
        }
        return output.write(to: destination)
    }
}
