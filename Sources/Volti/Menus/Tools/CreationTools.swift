@preconcurrency import PDFKit
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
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
    @State private var pages: [ScanPage] = []
    @State private var scanning = false
    @State private var camera = false
    @State private var showFiles = false
    @State private var showDocuments = false
    @State private var showPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var last = Source.scanner
    @State private var editing: ScanPage?
    @State private var allPages = false
    @State private var busy = false
    @State private var naming = false
    @State private var name = ""
    @State private var discarding = false
    @State private var errorText: String?

    private enum Source { case scanner, camera, photos, files, documents }

    var body: some View {
        VStack {
            CardHeader(title: "Scan") {
                CircleIconButton(symbol: "xmark", label: "Close") {
                    if pages.isEmpty { shell.dismissPanel() } else { discarding = true }
                }
                .accessibilityIdentifier("menu.tool.close")
            } trailing: {
                PillTextButton(title: "Save", isEnabled: !pages.isEmpty) {
                    name = "Scan \(GeneratedPDF.timestamp)"
                    naming = true
                }
                .accessibilityIdentifier("menu.tool.scan.save")
            }
            HStack(spacing: 18) {
                if VNDocumentCameraViewController.isSupported {
                    source("Start Scanning", "doc.viewfinder", .scanner, "start")
                }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    source("Camera", "camera", .camera, "camera")
                }
                source("Photos", "photo.on.rectangle", .photos, "photos")
                source("Files", "folder", .files, "files")
                source("Documents", "tray", .documents, "documents")
            }
            if pages.isEmpty {
                ContentUnavailableView("Add Pages", systemImage: "doc.viewfinder",
                    description: Text("Scan paper music or choose images to make a PDF."))
            } else {
                grid
                HStack(spacing: 32) {
                    Button("Enhance All", systemImage: "wand.and.stars") {
                        let enabled = !pages.allSatisfy { $0.adjustments.enhanced }
                        for i in pages.indices { pages[i].adjustments.enhanced = enabled }
                    }
                    Button("Adjust All", systemImage: "slider.horizontal.3") { allPages = true; editing = pages.first }
                }
                .padding()
            }
        }
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { images in
                scanning = false
                append(images)
            } onCancel: {
                scanning = false
            }.ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $camera) {
            ScanCamera { image in
                camera = false
                if let image { append([image]) }
            }.ignoresSafeArea()
        }
        .fullScreenCover(item: $editing) { page in
            ScanEditor(page: page, allPages: allPages) { updated, all in
                for i in pages.indices {
                    if pages[i].id == updated.id { pages[i] = updated }
                    else if all { pages[i].adjustments = updated.adjustments }
                }
            }
        }
        .sheet(isPresented: $showDocuments) {
            ScanDocuments(directory: app.store.documentsURL) { read([$0]) }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photos, selectionBehavior: .ordered, matching: .images)
        .onChange(of: photos) { _, chosen in
            guard !chosen.isEmpty else { return }
            photos = []
            busy = true
            Task {
                defer { busy = false }
                for item in chosen {
                    do { append(try await item.loadTransferable(type: Data.self)) }
                    catch { errorText = error.localizedDescription }
                }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            do { read(try result.get()) } catch { errorText = error.localizedDescription }
        }
        .alert("Save Scan", isPresented: $naming) {
            TextField("Filename", text: $name).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Save") { save() }.disabled(ScanPage.filename(name) == nil)
        }
        .confirmationDialog("Discard this scan?", isPresented: $discarding, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { shell.dismissPanel() }
        }
        .alert("Scan", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK") {}
        } message: { Text(errorText ?? "") }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 18)], spacing: 20) {
                ForEach(pages) { page in
                    Button { allPages = false; editing = page } label: {
                        ScanImage(page: page, limit: 360).frame(height: 180)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit page")
                    .overlay(alignment: .topLeading) {
                        Button { pages.removeAll { $0.id == page.id } } label: {
                            Image(systemName: "xmark.circle.fill").font(.title2)
                                .foregroundStyle(.white, .blue).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Remove page")
                    }
                    .simultaneousGesture(RotationGesture().onEnded { angle in
                        if abs(angle.degrees) >= 45, let index = pages.firstIndex(where: { $0.id == page.id }) {
                            pages[index].rotate(clockwise: angle.degrees > 0)
                        }
                    })
                    .draggable(page.id.uuidString)
                    .dropDestination(for: String.self) { values, _ in
                        guard let id = values.first, let from = pages.firstIndex(where: { $0.id.uuidString == id }),
                              let to = pages.firstIndex(where: { $0.id == page.id }) else { return false }
                        pages.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
                        return true
                    }
                }
                Button { start(last) } label: {
                    Image(systemName: "plus.circle").font(.largeTitle).frame(height: 180)
                }
                .accessibilityLabel("Add page")
            }.padding()
        }
    }

    private func source(_ label: String, _ icon: String, _ source: Source, _ identifier: String) -> some View {
        CircleIconButton(symbol: icon, label: label) { start(source) }
            .accessibilityIdentifier("menu.tool.scan.\(identifier)")
    }

    private func start(_ source: Source) {
        last = source
        switch source {
        case .scanner: scanning = true
        case .camera: camera = true
        case .photos: showPhotos = true
        case .files: showFiles = true
        case .documents: showDocuments = true
        }
    }

    private func read(_ urls: [URL]) {
        busy = true
        Task {
            defer { busy = false }
            for url in urls {
                do {
                    let data = try await Task.detached {
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        return try Data(contentsOf: url)
                    }.value
                    append(data)
                } catch { errorText = error.localizedDescription }
            }
        }
    }

    private func append(_ images: [UIImage]) {
        for image in images { append(image.jpegData(compressionQuality: 0.98)) }
    }

    private func append(_ data: Data?) {
        guard let data, UIImage(data: data) != nil else {
            errorText = "An image could not be opened."
            return
        }
        pages.append(ScanPage(original: data))
    }

    private func save() {
        guard !pages.isEmpty, !busy, let title = ScanPage.filename(name) else { return }
        busy = true
        let url = GeneratedPDF.temporaryURL(named: title)
        Task {
            defer {
                busy = false
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            }
            do {
                try await ScanRendering.shared.write(pages, to: url)
                if await app.importGenerated(url) != nil { shell.dismissPanel() }
                else { errorText = "Could not import the PDF. Your scan is still available." }
            } catch { errorText = error.localizedDescription }
        }
    }
}

private struct ScanDocuments: View {
    let directory: URL
    let select: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files: [URL] = []

    var body: some View {
        NavigationStack {
            List(files, id: \.self) { file in
                Button(file.lastPathComponent) { dismiss(); select(file) }
            }
            .overlay { if files.isEmpty { ContentUnavailableView("No Images", systemImage: "tray") } }
            .navigationTitle("Documents")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                         options: [.skipsHiddenFiles])
                files = (items ?? []).filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            }
        }
    }
}

private struct ScanCamera: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(finish: @escaping (UIImage?) -> Void) { self.finish = finish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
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
