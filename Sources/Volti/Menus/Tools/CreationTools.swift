import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import CoreText
import VisionKit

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
            .panelPresentation()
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

extension PaperTemplate {
    func pdf(pages: Int) async throws -> Data {
        if case .custom(let id) = self {
            return try TemplateFiles.shared.document(id, count: pages)
        }
        return UIGraphicsPDFRenderer(bounds: Self.bounds).pdfData { context in
            for _ in 0..<pages {
                context.beginPage()
                draw(in: Self.bounds, context: context.cgContext)
            }
        }
    }

    func draw(in rect: CGRect, context: CGContext) {
        guard let layout else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / Self.bounds.width, y: rect.height / Self.bounds.height)
        context.setStrokeColor(UIColor.black.cgColor)
        context.setFillColor(UIColor.black.cgColor)
        context.setLineWidth(layout.weight)
        for (index, system) in layout.systems.enumerated() {
            guard let first = system.first, let last = system.last else { continue }
            let bottom = last + layout.staffHeight
            let left = self == .piano && index == 0 ? layout.left + 35 : layout.left
            for top in system {
                for line in 0..<layout.lines {
                    let y = top + CGFloat(line) * layout.gap
                    context.move(to: CGPoint(x: left, y: y))
                    context.addLine(to: CGPoint(x: layout.right, y: y))
                }
            }
            if system.count > 1 {
                context.move(to: CGPoint(x: left, y: first))
                context.addLine(to: CGPoint(x: left, y: bottom))
            }
            context.strokePath()
            if self == .piano {
                drawBrace(at: left - 3, top: first, bottom: bottom, in: context)
                if index == 0 {
                    context.saveGState()
                    context.translateBy(x: layout.left - 15, y: (first + bottom) / 2 + 4)
                    context.scaleBy(x: 1, y: -1)
                    context.textMatrix = .identity
                    let text = NSAttributedString(string: "Piano", attributes: [
                        .font: UIFont(name: "TimesNewRomanPSMT", size: 12) ?? UIFont.systemFont(ofSize: 12),
                        .foregroundColor: UIColor.black
                    ])
                    context.textPosition = .zero
                    CTLineDraw(CTLineCreateWithAttributedString(text), context)
                    context.restoreGState()
                }
            } else if system.count > 1 {
                context.fill(CGRect(x: left - 6, y: first, width: 4, height: bottom - first))
                for (y, tip) in [(first, first - 6), (bottom, bottom + 6)] {
                    context.move(to: CGPoint(x: left - 6, y: y))
                    context.addLine(to: CGPoint(x: left + 2, y: tip))
                    context.addLine(to: CGPoint(x: left - 2, y: y))
                    context.fillPath()
                }
            }
        }
    }

    private func drawBrace(at x: CGFloat, top: CGFloat, bottom: CGFloat, in context: CGContext) {
        let middle = (top + bottom) / 2
        for y in [top, bottom] {
            let dy = (middle - y) / 3
            context.move(to: CGPoint(x: x, y: y))
            context.addCurve(to: CGPoint(x: x - 7, y: middle),
                             control1: CGPoint(x: x - 14, y: y + dy),
                             control2: CGPoint(x: x + 6, y: middle - dy))
            context.addCurve(to: CGPoint(x: x, y: y),
                             control1: CGPoint(x: x + 14, y: middle - dy),
                             control2: CGPoint(x: x - 11, y: y + dy))
            context.fillPath()
        }
    }
}

/// Tools saves a new score. Rearrange takes one complete page and its repeat count.
struct TemplatesTool: View {
    var onInsert: ((Data, Int) -> Void)?
    var onCancel: (() -> Void)?
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var custom: [UUID] = []
    @State private var selected: PaperTemplate?
    @State private var pages = 1
    @State private var picking = false
    @State private var pending: Score?
    @State private var naming = false
    @State private var busy = false
    @State private var failure: String?

    private var inserting: Bool { onInsert != nil }
    private var options: [PaperTemplate] { custom.map(PaperTemplate.custom) + PaperTemplate.builtIn }

    var body: some View {
        grid
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    header
                    stepper.glassCapsule().padding(.horizontal, 8)
                }
            }
            .disabled(busy)
            .overlay { if busy { ProgressView() } }
            .onAppear {
                do { custom = try TemplateFiles.shared.list() }
                catch { failure = error.localizedDescription }
            }
            .background {
                PanelPrompt(isPresented: $naming, title: "Save as:", initialValue: "", action: "Save",
                            isValid: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { name in
                    finish(name: name)
                }
                .frame(width: 0, height: 0)
            }
            .nestedCard(isPresented: $picking, onDismiss: addTemplate) {
                TemplateScorePicker(mode: .custom { score in
                    pending = score
                    picking = false
                }, cancel: { picking = false })
            }
            .alert("Templates", isPresented: Binding(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: { Text(failure ?? "") }
    }

    private var header: some View {
        CardHeader(title: inserting ? "Insert" : "Templates", topInset: 10, height: 72) {
            CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.control.opacity(0.5),
                             action: onCancel ?? shell.dismissPanel)
                .accessibilityIdentifier(inserting ? "rearrange.insert.close" : "menu.tool.close")
        } trailing: {
            if inserting {
                FilledCheckButton(label: "Insert", isEnabled: selected != nil) { finish() }
                    .accessibilityIdentifier("rearrange.insert.confirm")
            } else {
                CircleIconButton(symbol: "plus", label: "Add Template", fill: Theme.panel.control.opacity(0.5)) {
                    picking = true
                }
                .accessibilityIdentifier("menu.tool.templates.add")
                Button("Save") { naming = true }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(selected == nil ? Theme.panel.disabledLabel : Color.white)
                    .frame(width: 72, height: 44)
                    .background(selected == nil ? Theme.panel.ink.opacity(0.1) : Theme.panel.accent, in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(selected == nil)
                    .accessibilityIdentifier("menu.tool.templates.create")
            }
        }
        .padding(.horizontal, -6)
        .background(Theme.panel.card.opacity(0.92))
    }

    private var stepper: some View {
        HStack(spacing: 12) {
            Spacer()
            Text("\(pages) \(pages == 1 ? "Page" : "Pages")")
                .font(.system(size: 16)).foregroundStyle(Theme.panel.primaryText)
            HStack(spacing: 0) {
                stepButton("minus", enabled: pages > 1) { pages -= 1 }
                Rectangle().fill(Theme.panel.secondaryText.opacity(0.4)).frame(width: 1, height: 20)
                stepButton("plus", enabled: pages < TemplateFiles.maxPages) { pages += 1 }
            }
            .background(Theme.panel.ink.opacity(0.04), in: Capsule())
        }
        .padding(.horizontal, 7)
        .frame(height: 44)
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

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 88), GridItem(.flexible())], spacing: 30) {
                ForEach(options) { option in
                    if case .custom(let id) = option {
                        cell(option).contextMenu {
                            PanelDeleteMenu { remove(id) }
                        }
                    } else {
                        cell(option)
                    }
                }
            }
            .padding(.horizontal, 60)
            .padding(.top, 146)
            .padding(.bottom, inserting ? 114 : 40)
        }
    }

    private func cell(_ option: PaperTemplate) -> some View {
        let active = selected == option
        let outline = RoundedRectangle(cornerRadius: 4)
        return Button { option.toggle(&selected) } label: {
            ZStack {
                Theme.page.paper
                if case .custom(let id) = option {
                    TemplateThumbnail(id: id)
                } else {
                    Canvas { context, size in
                        context.withCGContext { option.draw(in: CGRect(origin: .zero, size: size), context: $0) }
                    }
                }
            }
            .aspectRatio(PaperTemplate.bounds.width / PaperTemplate.bounds.height, contentMode: .fit)
            .clipShape(outline)
            .overlay(outline.strokeBorder(active ? Theme.panel.accent : Color.gray.opacity(0.4), lineWidth: active ? 2 : 1))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(active ? Theme.panel.accent : Color.gray.opacity(0.45))
                    .padding(8)
            }
            .scaleEffect(active ? 1.03 : 1)
            .shadow(color: Theme.shadow.opacity(active ? 0.1 : 0), radius: 7, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("menu.tool.templates.\(option)")
    }

    private func remove(_ id: UUID) {
        do {
            try TemplateFiles.shared.remove(id)
            custom.removeAll { $0 == id }
            if selected == .custom(id) { selected = nil }
        } catch { failure = error.localizedDescription }
    }

    private func addTemplate() {
        guard let score = pending else { return }
        pending = nil
        let source = app.store.pdfSource(for: score)
        perform {
            let id = try await Task.detached(priority: .userInitiated) {
                try TemplateFiles.shared.add(verifiedPDF: source.data())
            }.value
            custom.insert(id, at: 0)
        }
    }

    private func finish(name: String? = nil) {
        guard let selected else { return }
        let count = pages
        perform {
            let data = try await selected.pdf(pages: inserting ? 1 : count)
            if let onInsert {
                onInsert(data, count)
            } else if let name {
                let url = GeneratedPDF.temporaryURL(named: name)
                defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                try data.write(to: url, options: .withoutOverwriting)
                if await app.importGenerated(url) != nil {
                    shell.dismissPanel()
                } else {
                    failure = "The new score could not be saved."
                }
            }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch { failure = error.localizedDescription }
        }
    }
}

private struct TemplateThumbnail: View {
    let id: UUID
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit() }
        }
        .task(id: id) {
            let url = TemplateFiles.shared.url(id)
            guard let hash = try? await Task.detached(priority: .utility, operation: {
                try FileHash.sha256(of: url)
            }).value else { return }
            image = await ThumbnailCache.shared.thumbnail(
                for: PDFSource(url: url, legacyLength: nil, sha256: hash),
                key: "template-\(id)", size: CGSize(width: 384, height: 496))
        }
    }
}
