import PDFKit
import SwiftUI

/// Full-screen page grid: reorder by dragging, rotate, remove, duplicate or split into sections.
/// Saving always writes new scores, so the original file is never rewritten.
struct RearrangeScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @State private var pages: [RearrangedPage] = []
    @State private var history: [[RearrangedPage]] = []
    @State private var dragging: RearrangedPage?
    @State private var saving = false
    @State private var confirmingDiscard = false
    @State private var namingCopy = false
    @State private var copyName = ""

    var body: some View {
        if let score = tabs.active?.score {
            VStack(spacing: 0) {
                header(score)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 63)], spacing: 24) {
                        ForEach(pages) { page in cell(page, score: score) }
                    }
                    .padding(.horizontal, 33).padding(.vertical, 24)
                }
                footer
            }
            .background(Theme.panel.card.ignoresSafeArea())
            .onAppear { load(score) }
            .confirmationDialog("", isPresented: $confirmingDiscard, titleVisibility: .hidden) {
                Button("Discard Changes", role: .destructive) { shell.dismissPanel() }
            }
            .alert("Save As\u{2026}", isPresented: $namingCopy) {
                TextField("Name", text: $copyName).alertTextField()
                Button("Cancel", role: .cancel) {}
                Button("Save") { save(score, as: copyName) }
            }
        }
    }

    private func header(_ score: Score) -> some View {
        HStack(spacing: 14) {
            CircleIconButton(symbol: "xmark", label: "Close") { confirmingDiscard = true }
            .accessibilityIdentifier("menu.tool.close")
            Text("Rearrange").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
            PillTextButton(title: "Save", isEnabled: !saving && !pages.isEmpty) { save(score, as: "\(score.title) (rearranged)") }
                .accessibilityIdentifier("menu.tool.rearrange.save")
            PillTextButton(title: "Save As\u{2026}", isEnabled: !saving && !pages.isEmpty) {
                copyName = "\(score.title) (rearranged)"
                namingCopy = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            CircleIconButton(symbol: "rotate.left", label: "Rotate all left") { rotateAll(by: 270) }
            CircleIconButton(symbol: "rotate.right", label: "Rotate all right") { rotateAll(by: 90) }
            Spacer()
            Menu {
                Button("Blank Page") { change { $0.append(RearrangedPage(source: RearrangedPage.blankSource, rotation: 0)) } }
                Button("Copy of Last Page") {
                    change { list in if let last = list.last { list.append(RearrangedPage(source: last.source, rotation: last.rotation)) } }
                }
            } label: {
                Image(systemName: "plus").font(.system(size: 20, weight: .regular))
                    .frame(width: 44, height: 44)
                    .background(Theme.panel.accent.opacity(0.12), in: Circle())
                    .foregroundStyle(Theme.panel.accent)
            }
            .accessibilityLabel("Add pages")
            Spacer()
            CircleIconButton(symbol: "arrow.uturn.backward", label: "Undo") { if let last = history.popLast() { pages = last } }
                .opacity(history.isEmpty ? 0.4 : 1).disabled(history.isEmpty)
            CircleIconButton(symbol: "arrow.uturn.backward.circle", label: "Undo all") {
                if let first = history.first { pages = first; history = [] }
            }
            .opacity(history.isEmpty ? 0.4 : 1).disabled(history.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func cell(_ page: RearrangedPage, score: Score) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                PageThumbnail(score: score, page: max(page.source, 0), size: CGSize(width: 190, height: 208), originalPage: true)
                    .rotationEffect(.degrees(Double(page.rotation)))
                    .frame(width: 190, height: 208)
                    .clipped()
                    .overlay { if page.isBlank { Rectangle().fill(Theme.page.paper) } }
                Text("\((pages.firstIndex(of: page) ?? 0) + 1)")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Theme.panel.accent)
                    .padding(8)
            }
            HStack(spacing: 14) {
                tool("xmark.circle", "Remove") { change { $0.removeAll { $0 == page } } }
                tool("arrow.clockwise.circle", "Rotate") { change { $0.modify(page) { $0.rotation = ($0.rotation + 90) % 360 } } }
                tool("slash.circle", "Start new section", isOn: page.startsSection, isEnabled: pages.first != page) {
                    change { $0.modify(page) { $0.startsSection.toggle() } }
                }
                tool("plus.circle", "Duplicate") {
                    change { list in
                        if let index = list.firstIndex(of: page) {
                            list.insert(RearrangedPage(source: page.source, rotation: page.rotation), at: index + 1)
                        }
                    }
                }
            }
            .frame(height: 38)
            .frame(width: 190)
            .background(Theme.page.paper)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(dragging == page ? 0.4 : 1)
        .onDrag {
            dragging = page
            return NSItemProvider(object: page.id.uuidString as NSString)
        }
        .onDrop(of: [.text], delegate: PageDropDelegate(target: page, pages: $pages, dragging: $dragging, onMove: { history.append($0) }))
        .accessibilityLabel(page.isBlank ? "Blank page" : "Page \(page.source + 1)")
    }

    private func tool(_ symbol: String, _ label: String, isOn: Bool = false, isEnabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.panel.accent.opacity(isEnabled ? 1 : 0.3))
                .symbolVariant(isOn ? .fill : .none)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private func change(_ edit: (inout [RearrangedPage]) -> Void) {
        history.append(pages)
        dragging = nil
        withAnimation(Motion.reorder) { edit(&pages) }
    }

    private func rotateAll(by degrees: Int) {
        change { list in for index in list.indices { list[index].rotation = (list[index].rotation + degrees) % 360 } }
    }

    private func load(_ score: Score) {
        guard let document = PDFDocument(url: app.store.fileURL(for: score)),
              !document.isEncrypted, !document.isLocked else {
            shell.dismissPanel()
            app.errorMessage = "This document cannot be opened for rearranging. Protected PDFs are unsupported."
            return
        }
        pages = (0..<document.pageCount).map { RearrangedPage(source: $0, rotation: 0) }
        history = []
    }

    private func save(_ score: Score, as name: String) {
        saving = true
        let source = app.store.fileURL(for: score)
        let sections = pages.sectioned()
        Task {
            for (index, layout) in sections.enumerated() {
                let title = sections.count > 1 ? "\(name) \(index + 1)" : name
                let url = GeneratedPDF.temporaryURL(named: title)
                let written = await Task.detached(priority: .userInitiated) { RearrangedPage.write(layout, from: source, to: url) }.value
                guard written, let created = await app.importGenerated(url) else { continue }
                var copy = created
                copy.copyMetadata(from: score)
                copy.title = title
                await app.save([copy], originals: [created])
            }
            saving = false
            shell.dismissPanel()
        }
    }
}

private extension Array where Element == RearrangedPage {
    mutating func modify(_ page: RearrangedPage, _ change: (inout RearrangedPage) -> Void) {
        guard let index = firstIndex(of: page) else { return }
        change(&self[index])
    }

    func sectioned() -> [[RearrangedPage]] {
        var result: [[RearrangedPage]] = []
        for page in self {
            if page.startsSection || result.isEmpty { result.append([page]) } else { result[result.count - 1].append(page) }
        }
        return result
    }
}

private struct PageDropDelegate: DropDelegate {
    let target: RearrangedPage
    @Binding var pages: [RearrangedPage]
    @Binding var dragging: RearrangedPage?
    let onMove: ([RearrangedPage]) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let from = pages.firstIndex(of: dragging), let to = pages.firstIndex(of: target) else { return }
        onMove(pages)
        withAnimation(Motion.reorder) { pages.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
