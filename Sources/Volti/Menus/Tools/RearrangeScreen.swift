@preconcurrency import PDFKit
import SwiftUI

private typealias LayoutDraft = RearrangementDraft<RearrangementPage.Source>

/// Keep the source snapshot for the lifetime of this editor, including trips to
/// the insertion picker. Saving publishes new scores without rewriting the PDF.
struct RearrangeScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @State private var original: Score?
    @State private var activeLibraryID: Int64?
    @State private var draft = LayoutDraft([])
    @State private var preview: LayoutDraft.Card?
    @State private var inserting = false
    @State private var pendingInsert: RearrangeInsertion?
    @State private var busy = false
    @State private var failure: String?
    @State private var confirmingSave = false
    @State private var namingCopy = false
    @State private var copyName = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            grid
            footer
        }
        .background(Theme.panel.editorBackground.ignoresSafeArea())
        .disabled(busy || original == nil)
        // The preview scrim dims the controls once. Keep the grid inert behind it.
        .allowsHitTesting(preview == nil)
        .accessibilityHidden(preview != nil)
        .overlay {
            if let preview { enlarged(preview) }
            if busy || original == nil { ProgressView().controlSize(.large) }
        }
        .task {
            guard original == nil else { return }
            guard let score = tabs.active?.score else { shell.dismissPanel(); return }
            do {
                activeLibraryID = app.library.membership.activeID
                let pages = try await pages(in: [score])
                guard !Task.isCancelled else { return }
                draft = LayoutDraft(pages)
                original = score
            } catch {
                guard !Task.isCancelled else { return }
                shell.dismissPanel()
                app.errorMessage = error.localizedDescription
            }
        }
        .fullScreenCover(isPresented: $inserting, onDismiss: insertSelection) {
            RearrangeInsertCard { pendingInsert = $0 }
                .panelOverlay()
        }
        .alert("Rearrange", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Menu {
                Button("Discard Changes", systemImage: "xmark", role: .destructive) { shell.dismissPanel() }
            } label: {
                menuIcon("xmark")
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("menu.tool.close")
            Text("Rearrange").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
            Spacer(minLength: 0)
            PillTextButton(title: "Save", isEnabled: draft.sections.count == 1) {
                copyName = suggestedName
                confirmingSave = true
            }
            .accessibilityIdentifier("menu.tool.rearrange.save")
            .background {
                PanelPrompt(isPresented: $confirmingSave, title: "Warning!",
                            message: "Rearranging will create a new copy named “\(copyName)”. The original PDF will stay unchanged.",
                            action: "Save Copy") { _ in save(copyName) }
            }
            PillTextButton(title: "Save As...", isEnabled: !draft.sections.isEmpty) {
                copyName = suggestedName
                namingCopy = true
            }
            .accessibilityIdentifier("menu.tool.rearrange.saveAs")
            .background {
                PanelPrompt(isPresented: $namingCopy, title: "Save as:", initialValue: copyName, action: "Save",
                            configureField: { $0.clearButtonMode = .always },
                            isValid: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                            submit: save)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private var suggestedName: String {
        guard let original else { return "" }
        return app.store.uniqueDestination(for: original.filename).deletingPathExtension().lastPathComponent
    }

    private var footer: some View {
        HStack(spacing: 22) {
            CircleIconButton(symbol: "rotate.right", label: "Rotate all right") { draft.rotate(by: 90) }
            CircleIconButton(symbol: "rotate.left", label: "Rotate all left") { draft.rotate(by: -90) }
            Spacer(minLength: 0)
            CircleIconButton(symbol: "plus", label: "Add pages") { inserting = true }
                .accessibilityIdentifier("menu.tool.rearrange.insert")
            Spacer(minLength: 0)
            CircleIconButton(symbol: "arrowshape.turn.up.backward", label: "Undo") {
                withAnimation(Motion.reorder) { draft.undoDeletion() }
            }
            .opacity(draft.canUndo ? 1 : 0.4).disabled(!draft.canUndo)
            Menu {
                Section("Reset layout?") {
                    Button("Reset", systemImage: "xmark", role: .destructive) {
                        withAnimation(Motion.reorder) { draft.reset() }
                    }
                }
            } label: {
                menuIcon("arrowshape.turn.up.backward.2")
            }
            .accessibilityLabel("Undo all")
        }
        .padding(.horizontal, 10)
        .frame(height: 54)
    }

    private func menuIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 21))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(width: 44, height: 44)
            .glassCircle()
    }

    private var grid: some View {
        GeometryReader { proxy in
            let layout = RearrangementGrid(width: proxy.size.width)
            let column = GridItem(.fixed(RearrangementGrid.card.width), spacing: layout.gap)
            let columns = Array(repeating: column, count: layout.count)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(draft.sections) { section in
                        if section.id != draft.sections.first?.id { divider(section.id) }
                        LazyVGrid(columns: columns, spacing: 30) {
                            ForEach(section.cards) { card in
                                cell(card, first: card.id == section.cards.first?.id)
                            }
                        }
                    }
                }
                .padding(.vertical, 30)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func divider(_ sectionID: UUID) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(Theme.panel.separator).frame(height: 1)
            Button {
                withAnimation(Motion.reorder) { draft.join(sectionID) }
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.system(size: 23))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Theme.panel.primaryText)
            }
            .accessibilityLabel("Join sections")
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .frame(height: 60)
    }

    private func cell(_ card: LayoutDraft.Card, first: Bool) -> some View {
        let size = RearrangementGrid.card
        return VStack(spacing: 0) {
            RearrangementThumbnail(card: card, size: size, enlarged: false)
                .frame(width: size.width, height: size.height - RearrangementGrid.toolbarHeight, alignment: .top)
                .clipped()
                .overlay {
                    if case .score(let score, let page) = card.source {
                        VStack(spacing: 0) {
                            if card.inserted {
                                Text(score.title).font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1).foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                            }
                            Spacer()
                            Text("\(page + 1)").font(.system(size: 48, weight: .regular))
                                .foregroundStyle(Theme.panel.annotationAccent.opacity(0.8))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .padding(.horizontal, 10).padding(.bottom, 4)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { preview = card }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(pageLabel(card))
                .accessibilityAddTraits(.isButton)
                .draggable(card.id.uuidString)
            HStack(spacing: 0) {
                tool("xmark.circle", "Remove") { draft.remove(card.id) }
                tool("arrow.clockwise.circle", "Rotate") { draft.rotate(card.id) }
                tool("slash.circle", "Start new section", enabled: !first) { draft.split(before: card.id) }
                tool("plus.circle", "Duplicate") { draft.duplicate(card.id) }
            }
            .frame(width: size.width, height: RearrangementGrid.toolbarHeight)
            .background(Theme.page.paper.overlay(Theme.shadow.opacity(0.025)))
            .overlay(alignment: .top) { Theme.shadow.opacity(0.15).frame(height: 0.5) }
        }
        .background(Theme.page.paper)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .dropDestination(for: String.self) { values, _ in
            let ids = values.compactMap(UUID.init(uuidString:))
            guard ids.count == values.count else { return false }
            return withAnimation(Motion.reorder) { draft.move(ids, onto: card.id) }
        }
    }

    private func pageLabel(_ card: LayoutDraft.Card) -> String {
        switch card.source {
        case .score(let score, let page): "\(score.title), page \(page + 1)"
        case .template: "Template page"
        }
    }

    private func tool(_ symbol: String, _ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.reorder) { action() } } label: {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Theme.panel.annotationAccent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func enlarged(_ card: LayoutDraft.Card) -> some View {
        GeometryReader { proxy in
            let limit = RearrangementGrid.preview
            let area = CGSize(width: min(proxy.size.width - 32, limit.width), height: min(proxy.size.height - 32, limit.height))
            ZStack {
                Theme.shadow.opacity(0.15).ignoresSafeArea()
                RearrangementThumbnail(card: card, size: area.fittingPage(aspect: limit.width / limit.height), enlarged: true)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .contentShape(Rectangle())
            .onTapGesture { preview = nil }
            .accessibilityAddTraits([.isButton, .isModal])
            .accessibilityLabel("Close preview")
        }
        .ignoresSafeArea()
    }

    private func pages(in scores: [Score]) async throws -> [RearrangementPage.Source] {
        let store = app.store
        return try await Task.detached(priority: .userInitiated) {
            var result: [RearrangementPage.Source] = []
            for score in scores {
                guard let document = try store.pdfSource(for: score).document(), document.pageCount > 0,
                      !document.isEncrypted, !document.isLocked else {
                    throw CocoaError(.fileReadCorruptFile, userInfo: [
                        NSLocalizedDescriptionKey: "This document cannot be opened for rearranging. Protected PDFs are unsupported."
                    ])
                }
                for page in 0..<document.pageCount { result.append(.score(score, page: page)) }
            }
            return result
        }.value
    }

    // Delay work until dismissal so a failed insert can present its error here.
    private func insertSelection() {
        guard let selection = pendingInsert else { return }
        pendingInsert = nil
        switch selection {
        case .scores(let scores):
            busy = true
            Task {
                defer { busy = false }
                do {
                    let inserted = try await pages(in: scores)
                    draft.append(inserted)
                } catch { failure = error.localizedDescription }
            }
        case .template(let data, let count):
            guard count > 0 else { return }
            draft.append(Array(repeating: .template(data), count: count))
        }
    }

    private func save(_ name: String) {
        guard let original, !busy, !draft.sections.isEmpty else { return }
        let sections = draft.output { RearrangementPage(source: $0, rotation: $1) }
        busy = true
        Task {
            defer { busy = false }
            do {
                let results = try await app.store.rearrange(original, sections: sections, named: name, activeID: activeLibraryID)
                guard let last = results.last else { throw CocoaError(.fileWriteUnknown) }
                shell.dismissPanel()
                app.open(last, startPage: 0)
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct RearrangementThumbnail: View {
    let card: LayoutDraft.Card
    let size: CGSize
    let enlarged: Bool
    @Environment(\.displayScale) private var displayScale
    @State private var template: UIImage?

    var body: some View {
        // The full preview shows the unturned page. Quarter-turn thumbnails
        // fit across the card, aligned to its top instead of filling its height.
        let angle = enlarged ? 0 : card.rotation
        let sideways = !angle.isMultiple(of: 180)
        let imageSize = sideways ? CGSize(width: size.width * size.width / size.height, height: size.width) : size
        Group {
            switch card.source {
            case .score(let score, let page):
                PageThumbnail(score: score, page: page, size: imageSize, originalPage: true)
            case .template(let data):
                Theme.page.paper.overlay {
                    if let template { Image(uiImage: template).resizable().scaledToFit() }
                }
                .task {
                    let pixels = CGSize(width: size.width * displayScale, height: size.height * displayScale)
                    template = PDFDocument(data: data)?.page(at: 0)?.thumbnail(of: pixels, for: .cropBox)
                }
            }
        }
        .frame(width: imageSize.width, height: imageSize.height)
        .rotationEffect(.degrees(Double(angle)))
        .frame(width: size.width, height: sideways ? imageSize.width : size.height)
    }
}
