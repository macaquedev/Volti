import SwiftUI

struct ShareSheet: View {
    @Environment(AppModel.self) private var app
    let source: ShareSource
    @Binding var delivery: ShareDelivery?
    let close: () -> Void
    @State var printing: Bool
    @AppStorage("share.pdf.aspect") private var defaultAspect = PDFExportAspect.standard
    @AppStorage("share.archive.preferences") private var savedPreferences = Data()
    @State private var options: ShareFormat?
    @State private var preparing: ShareSelection?
    @State private var copyNotice: UUID?
    @State private var failure: String?

    private let size = CGSize(width: 134, height: 175)
    private var actionTitle: String { printing ? "Print" : "Share" }

    private var formats: [ShareFormat] {
        source.formats(printing: printing)
    }

    private func preferences(for format: ShareFormat) -> Binding<ArchivePreferences> {
        func saved() -> [String: ArchivePreferences] {
            (try? JSONDecoder().decode([String: ArchivePreferences].self, from: savedPreferences)) ?? [:]
        }
        return Binding(get: { saved()[format.id] ?? ArchivePreferences() }, set: { changes in
            var values = saved()
            values[format.id] = changes.unrestricted
            if let data = try? JSONEncoder().encode(values) { savedPreferences = data }
        })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: 54) {
                        ForEach(formats, id: \.self) { format in card(format) }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 32)
                }
            }
            .cardPage(background: Theme.panel.shareBackground)
            .navigationDestination(item: $options) { format in
                switch format.options(for: source) {
                case .archive(let kind):
                    ArchiveShareOptions(title: format.rawValue, kind: kind, action: actionTitle,
                                        defaults: preferences(for: format)) { prefs in
                        preparing = ShareSelection(format: format, preferences: prefs)
                    }
                case .pdf:
                    PDFShareOptions(title: format.rawValue, action: actionTitle, annotated: format.annotatedPDF,
                                    rangeScore: source.rangeScore, defaultAspect: $defaultAspect) { pages, aspect in
                        preparing = ShareSelection(format: format, pages: pages, aspect: aspect)
                    }
                case nil: EmptyView()
                }
            }
        }
        .disabled(preparing != nil || delivery != nil)
        .task(id: preparing) { if let preparing { await export(preparing) } }
        .alert("Share", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private var header: some View {
        ZStack {
            Text("\(actionTitle) “\(source.title)”")
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 98)
            HStack {
                HStack(spacing: 0) {
                    mode(false, symbol: "square.and.arrow.up")
                    mode(true, symbol: "printer")
                }
                .background(Theme.panel.selectedRow, in: Capsule())
                Spacer()
                CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.selectedRow, action: close)
                    .accessibilityIdentifier("menu.tool.close")
            }
            if copyNotice != nil {
                Label("Copied", systemImage: "checkmark.circle")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 24)
                    .frame(height: 44)
                    .background(Theme.panel.control, in: Capsule())
                    .task(id: copyNotice) {
                        try? await Task.sleep(for: .seconds(1.5))
                        if !Task.isCancelled { withAnimation { copyNotice = nil } }
                    }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 64)
    }

    private func card(_ format: ShareFormat) -> some View {
        VStack(spacing: 14) {
            Group {
                if format == .automation {
                    Menu { automation } label: { preview(format) }
                } else {
                    Button {
                        preparing = ShareSelection(format: format, aspect: defaultAspect, preferences: preferences(for: format).wrappedValue)
                    } label: { preview(format) }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(format.rawValue)
            .accessibilityIdentifier(format.id)
            .overlay(alignment: .bottomTrailing) {
                if format.options(for: source) != nil {
                    Button { options = format } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 32, weight: .regular))
                            .foregroundStyle(Theme.panel.accent)
                            .environment(\.colorScheme, .light)
                            .frame(width: 44, height: 44)
                            .background(Theme.page.paper, in: Circle())
                            .shadow(color: Theme.shadow.opacity(0.18), radius: 4)
                    }
                    .buttonStyle(.plain)
                    .offset(x: 1, y: 3)
                    .accessibilityLabel("\(format.rawValue) options")
                    .accessibilityIdentifier(format.id + ".options")
                }
            }
            Text(format.rawValue).font(.system(size: 14)).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func preview(_ format: ShareFormat) -> some View {
        ZStack {
            Theme.page.paper
            switch format {
            case .setlist, .include, .score: symbol("shippingbox")
            case .automation: symbol("arrow.up.right.square")
            case .text: textPreview
            case .plain, .annotated, .merged, .marked:
                if let score = coverScore {
                    PageThumbnail(score: score, page: 0, size: size, showsAnnotations: format.annotatedPDF)
                } else if let placeholder = coverPlaceholder {
                    Text(placeholder).font(.system(size: 4.4, weight: .semibold))
                        .foregroundStyle(.gray.opacity(0.6)).offset(y: -19)
                }
            }
            if preparing?.format == format { ProgressView().tint(.black) }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: Theme.shadow.opacity(0.15), radius: 5)
    }

    private func symbol(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 66, weight: .regular, design: .rounded))
            .foregroundStyle(Theme.panel.accent.opacity(0.5))
            .environment(\.colorScheme, .light)
    }

    private var coverScore: Score? {
        switch source {
        case .score(let score): score
        case .setlist(let list): app.library.score(id: app.library.items(in: list.id).first?.scoreID)
        case .placeholder: nil
        }
    }

    private var coverPlaceholder: String? {
        switch source {
        case .score: nil
        case .setlist(let list): app.library.items(in: list.id).first?.placeholderTitle
        case .placeholder(let title): title
        }
    }

    @ViewBuilder private var textPreview: some View {
        if case .setlist(let list) = source,
           let snapshot = try? SetlistExport(setlist: list, library: app.library) {
            Text(snapshot.text(preferences(for: .text).wrappedValue) { app.library.score(id: $0)?.composer })
                .font(.system(size: 4))
                .foregroundStyle(.black)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(8)
        }
    }

    private var automation: some View {
        Section("Copy Link") {
            ForEach(source.links, id: \.self) { link in
                let label: (title: String, symbol: String, id: String) = switch link {
                case .bookmark: ("Bookmark", "book", "share.copyBookmarkLink")
                case .score: ("Score", "music.note", "share.copyLink")
                case .setlist: ("Setlist", "list.bullet", "share.copyLink")
                }
                Button(label.title, systemImage: label.symbol) {
                    let url: URL? = switch source {
                    case .score(let score): try? app.store.linkURL(link, from: score)
                    case .setlist(let list): try? app.store.linkURL(link, from: list)
                    case .placeholder: nil
                    }
                    guard let url else { failure = "This item cannot be linked."; return }
                    UIPasteboard.general.string = url.absoluteString
                    withAnimation { copyNotice = UUID() }
                }
                .accessibilityIdentifier(label.id)
            }
        }
    }

    private func mode(_ print: Bool, symbol: String) -> some View {
        Button { printing = print } label: {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .frame(width: 44, height: 44)
                .background(printing == print ? Theme.panel.card : .clear, in: Circle().inset(by: 3))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(print ? "Print" : "Share")
        .accessibilityIdentifier(print ? "share.print" : "share.share")
        .accessibilityAddTraits(printing == print ? .isSelected : [])
    }

    private func export(_ selection: ShareSelection) async {
        defer { preparing = nil }
        do {
            let content = try await source.prepare(selection, in: app)
            guard !Task.isCancelled else { content.discard(); return }
            delivery = ShareDelivery(content: content, print: printing)
            if !printing { close() }
        } catch is CancellationError {
        } catch { failure = error.localizedDescription }
    }
}

struct ScoreShareButton: View {
    let source: ShareSource
    @Environment(ShellModel.self) private var shell

    init(score: Score) { source = .score(score) }
    init(source: ShareSource) { self.source = source }

    var body: some View {
        Button {
            shell.showShare(source, keepingMenu: true)
        } label: {
            PanelActionLabel("Share", systemImage: "square.and.arrow.up")
        }
    }
}
