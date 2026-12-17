import SwiftUI

struct BookmarkIndexEditor: View {
    let file: DiskFile
    let document: Score
    let close: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(LibraryModel.self) private var library
    @State private var index: BookmarkIndex?
    @State private var saving = false
    @State private var incompatibleMetadata = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: "", topInset: 10, horizontalInset: 10, height: 68) {
                GlassCircleButton(symbol: "chevron.left", label: "Back", identifier: "menu.bookmarks.index.back", size: 44) {
                    dismiss()
                }
            } trailing: {
                PillTextButton(title: "Save", isEnabled: index?.canSave == true && !saving,
                               isProminent: true, disabledFill: Theme.panel.disabledAction) { save() }
            }
            SidebarTitle(title: file.name).padding(.horizontal, 16)
            if let draft = Binding($index) {
                IndexMapper(index: draft, document: document)
            } else if failure == nil {
                ProgressView()
            }
        }
        .cardPage()
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .task(id: file) {
            guard index == nil else { return }
            do { index = try await BookmarkIndex.load(file) }
            catch { failure = error.localizedDescription }
        }
        .background {
            PanelPrompt(isPresented: $incompatibleMetadata, title: "Incompatible Metadata",
                        message: "Bookmarks without an end page cannot use some of the selected metadata types. Would you like to keep the metadata by using the start page value as an end page value?",
                        action: "Keep Metadata",
                        alternative: .init(title: "Discard Metadata") { _ in save(.discard) }) { _ in
                save(.keep)
            }
            .frame(width: 0, height: 0)
        }
        .alert("Indexes", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { if index == nil { dismiss() } }
        } message: {
            Text(failure ?? "")
        }
    }

    private func save(_ choice: BookmarkIndex.PageMetadata? = nil) {
        guard !saving, let index, index.canSave else { return }
        guard !app.restoringLibrary, let id = document.id, let active = tabs.active,
              let parent = library.document(for: active.score), parent.id == id,
              parent.sha256 == document.sha256, parent.addedAt == document.addedAt else {
            failure = "The score or index has changed. Reopen the index and try again."
            return
        }
        let target = AnnotationDocument(scoreID: id, sha256: document.sha256, addedAt: document.addedAt)
        let collections = app.collections
        saving = true
        Task {
            defer { saving = false }
            do {
                let entries = try index.entries(pageCount: document.pageCount, pageMetadata: choice)
                try DelimitedFileDirectory(directory: app.store.documentsURL).validate(file)
                try await collections.importBookmarkRanges(entries, for: target)
                close()
            } catch is BookmarkIndex.IncompatibleMetadata {
                incompatibleMetadata = true
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct IndexMapper: View {
    @Binding var index: BookmarkIndex
    let document: Score
    private let size = CGSize(width: 190, height: 248)

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let page = index.preview(pageCount: document.pageCount) {
                    PageThumbnail(score: document, page: page, size: size, revealOnPaper: true)
                } else {
                    Theme.page.paper.frame(width: size.width, height: size.height)
                }
                SettingsGroup(header: "Entries", footer: "Select a value to specify how it should be used when creating bookmarks. A title and start page are required, other values are optional.") {
                    ForEach(index.current.indices, id: \.self) { column in
                        NavigationLink {
                            IndexEntryPicker(index: $index, column: column)
                        } label: {
                            HStack {
                                Text(index.display(column)).lineLimit(1)
                                Spacer()
                                if let field = index.columns[column] {
                                    Text(field.rawValue).foregroundStyle(Theme.panel.accent)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.panel.mutedIcon)
                            }
                            .modifier(SettingsRowFrame(hasIcon: false))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 4)
                SettingsGroup(header: "Settings") {
                    stepper("Skip header rows", $index.header, maximum: index.header + index.count - 1)
                    stepper("Skip footer rows", $index.footer, maximum: index.footer + index.count - 1)
                    stepper("Page number offset", $index.offset, maximum: nil)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 17)
            .environment(\.settingsCardLayout, true)
        }
        recordControls
    }

    private func stepper(_ title: String, _ value: Binding<Int>, maximum: Int?) -> some View {
        HStack(spacing: 20) {
            Text(title)
            Spacer()
            Text(String(value.wrappedValue)).foregroundStyle(Theme.panel.accent)
            if let maximum {
                Stepper(title, value: value, in: 0...maximum).labelsHidden()
            } else {
                Stepper(title, value: value).labelsHidden()
            }
        }
        .modifier(SettingsRowFrame(hasIcon: false))
    }

    private var recordControls: some View {
        HStack(spacing: 24) {
            arrow("arrow.left.to.line", "First", to: 0, dimmed: index.record == 0)
            arrow("arrow.left", "Previous", to: index.record - 1, dimmed: index.record == 0)
            Spacer()
            arrow("arrow.right", "Next", to: index.record + 1)
            arrow("arrow.right.to.line", "Last", to: index.count - 1)
        }
        .overlay {
            Text("Record \(index.record + 1) of \(index.count)").font(.system(size: 11))
        }
        .padding(10)
    }

    private func arrow(_ symbol: String, _ label: String, to record: Int, dimmed: Bool = false) -> some View {
        Button { index.record = record } label: {
            Image(systemName: symbol)
        }
        .accessibilityLabel(label)
        .buttonStyle(RecordArrowStyle(dimmed: dimmed))
        .disabled(!(0..<index.count).contains(record) || index.record == record)
    }

    // Only the backward glyphs dim at the start. The forward pair stays bright even on the last record.
    private struct RecordArrowStyle: ButtonStyle {
        let dimmed: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 22))
                .foregroundStyle(Theme.panel.primaryText.opacity(dimmed ? 0.26 : 1))
                .frame(width: 44, height: 44)
                .glassCircle()
                .opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}

private struct IndexEntryPicker: View {
    @Binding var index: BookmarkIndex
    let column: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: "", topInset: 10, horizontalInset: 10, height: 68) {
                GlassCircleButton(symbol: "chevron.left", label: "Back", identifier: "menu.bookmarks.index.back", size: 44) {
                    dismiss()
                }
            } trailing: { EmptyView() }
            SidebarTitle(title: "Entry").padding(.horizontal, 16)
            ScrollView {
                VStack(spacing: 35) {
                    SettingsGroup(tint: Theme.panel.accent) {
                        ForEach(index.choices(for: column), id: \.self) { field in
                            choice(field)
                        }
                    }
                    SettingsGroup(tint: Theme.panel.accent) { choice(nil) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 7)
                .padding(.bottom, 16)
                .environment(\.settingsCardLayout, true)
            }
        }
        .cardPage()
    }

    private func choice(_ field: BookmarkIndex.Field?) -> some View {
        SettingsCheckRow(title: field?.rawValue ?? "None", isOn: Binding(
            get: { index.columns[column] == field },
            set: { _ in
                index.assign(field, to: column)
                dismiss()
            }
        ))
    }
}
