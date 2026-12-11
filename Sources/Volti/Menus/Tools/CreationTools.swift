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
    case staves12, staves10, grandStaff, tablature, blank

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
    @State private var template = PaperTemplate.staves12
    @State private var size = Locale.current.region?.identifier == "US" ? PaperSize.letter : .a4
    @State private var pages = 4

    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            Canvas { context, canvasSize in
                let rect = CGRect(origin: .zero, size: canvasSize)
                context.fill(Path(rect), with: .color(Theme.page.paper))
                context.withCGContext { template.draw(in: rect, context: $0) }
            }
            .aspectRatio(size.bounds.width / size.bounds.height, contentMode: .fit)
            .frame(width: 190)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 0) {
                    ForEach(PaperTemplate.allCases) { option in
                        Button { template = option } label: {
                            HStack {
                                Text(option.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                                Spacer()
                                if option == template { Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent) }
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 46)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("menu.tool.templates.\(option.rawValue)")
                    }
                }
                .background(Theme.panel.group, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Picker("Paper size", selection: $size) {
                    ForEach(PaperSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Stepper("\(pages) \(pages == 1 ? "page" : "pages")", value: $pages, in: 1...40)
                    .foregroundStyle(Theme.panel.primaryText)
                PillTextButton(title: "Create Score", isProminent: true, action: create)
                    .accessibilityIdentifier("menu.tool.templates.create")
            }
        }
        .padding(.horizontal, 30)
        .padding(.top, 10)
    }

    private func create() {
        let url = GeneratedPDF.temporaryURL(named: template.title)
        let renderer = UIGraphicsPDFRenderer(bounds: size.bounds)
        try? renderer.writePDF(to: url) { context in
            for _ in 0..<pages {
                context.beginPage()
                template.draw(in: size.bounds, context: context.cgContext)
            }
        }
        Task {
            await app.importGenerated(url)
            shell.dismissPanel()
        }
    }
}

// MARK: Rearrange

/// Reorders, rotates or removes pages, saving the result as a new score so the original stays intact.
struct RearrangeTool: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @State private var pages: [RearrangedPage] = []
    @State private var dragging: RearrangedPage?
    @State private var saving = false

    var body: some View {
        if let score = tabs.active?.score {
            VStack(spacing: 14) {
                Text("Drag pages to reorder. Tap a page to rotate it, or remove it from its menu. The result is saved as a new score.")
                    .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 16)], spacing: 18) {
                        ForEach(pages) { page in cell(page, score: score) }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                }
                HStack(spacing: 14) {
                    PillTextButton(title: "Reset") { load(score) }
                    PillTextButton(title: saving ? "Saving\u{2026}" : "Save as New Score", isEnabled: !saving && !pages.isEmpty && isChanged, isProminent: true) {
                        save(score)
                    }
                    .accessibilityIdentifier("menu.tool.rearrange.save")
                }
                .padding(.bottom, 20)
            }
            .onAppear { load(score) }
        } else {
            ToolInfo(symbol: "square.grid.3x3", message: "Open a score to rearrange its pages.", status: "")
        }
    }

    private var isChanged: Bool {
        pages.enumerated().contains { $0.offset != $0.element.source || $0.element.rotation != 0 } || pages.count != (tabs.active?.score.pageCount ?? 0)
    }

    private func cell(_ page: RearrangedPage, score: Score) -> some View {
        VStack(spacing: 6) {
            PageThumbnail(score: score, page: page.source, size: CGSize(width: 110, height: 142))
                .rotationEffect(.degrees(Double(page.rotation)))
                .frame(width: 110, height: 142)
                .shadow(color: Theme.shadow.opacity(0.4), radius: 3)
            Text("\(page.source + 1)").font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
        }
        .opacity(dragging == page ? 0.4 : 1)
        .rowAction { rotate(page) }
        .contextMenu {
            Button("Rotate", systemImage: "rotate.right") { rotate(page) }
            Button("Duplicate", systemImage: "plus.square.on.square") {
                if let index = pages.firstIndex(of: page) { pages.insert(RearrangedPage(source: page.source, rotation: page.rotation), at: index + 1) }
            }
            Button("Remove", systemImage: "trash", role: .destructive) { pages.removeAll { $0 == page } }
        }
        .onDrag {
            dragging = page
            return NSItemProvider(object: page.id.uuidString as NSString)
        }
        .onDrop(of: [.text], delegate: PageDropDelegate(target: page, pages: $pages, dragging: $dragging))
        .accessibilityLabel("Page \(page.source + 1)")
    }

    private func rotate(_ page: RearrangedPage) {
        guard let index = pages.firstIndex(of: page) else { return }
        pages[index].rotation = (pages[index].rotation + 90) % 360
    }

    private func load(_ score: Score) {
        pages = (0..<max(score.pageCount, 0)).map { RearrangedPage(source: $0, rotation: 0) }
    }

    private func save(_ score: Score) {
        saving = true
        let source = app.store.fileURL(for: score)
        let layout = pages
        let url = GeneratedPDF.temporaryURL(named: "\(score.title) (rearranged)")
        Task {
            let written = await Task.detached(priority: .userInitiated) { RearrangedPage.write(layout, from: source, to: url) }.value
            if written, let created = await app.importGenerated(url) {
                var copy = created
                copy.copyMetadata(from: score)
                copy.title = "\(score.title) (rearranged)"
                await app.save([copy])
            }
            saving = false
            shell.dismissPanel()
        }
    }
}

struct RearrangedPage: Identifiable, Hashable {
    let id = UUID()
    let source: Int
    var rotation: Int

    nonisolated static func write(_ pages: [RearrangedPage], from source: URL, to destination: URL) -> Bool {
        guard let original = PDFDocument(url: source) else { return false }
        let output = PDFDocument()
        for (index, page) in pages.enumerated() {
            guard let copy = original.page(at: page.source)?.copy() as? PDFPage else { continue }
            copy.rotation = (copy.rotation + page.rotation) % 360
            output.insert(copy, at: index)
        }
        return output.write(to: destination)
    }
}

private struct PageDropDelegate: DropDelegate {
    let target: RearrangedPage
    @Binding var pages: [RearrangedPage]
    @Binding var dragging: RearrangedPage?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let from = pages.firstIndex(of: dragging), let to = pages.firstIndex(of: target) else { return }
        withAnimation(Motion.reorder) { pages.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
