import SwiftUI

struct MetadataCSVMenu: View {
    @Binding var delivery: ShareDelivery?
    let importFiles: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @AppStorage("setting.csv.encoding") private var encoding = MetadataCSV.Encoding.utf8
    @AppStorage("setting.csv.separator") private var separator = MetadataCSV.Separator.comma
    @State private var showingSettings = false
    @State private var exportNotice: String?

    var body: some View {
        Menu {
            Section("Metadata › CSV") {
                Button("Export", systemImage: "tray.and.arrow.up") {
                    if let warning = MetadataCSV.exportWarning(library.visibleEntries) { exportNotice = warning }
                    else { export() }
                }
                Button("Import", systemImage: "tray.and.arrow.down", action: importFiles)
            }
            Button("Settings…", systemImage: "gearshape") { showingSettings = true }
        } label: {
            Image(systemName: "scroll")
                .font(.system(size: 19))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44)
                .glassCircle()
        }
        .tint(Theme.panel.primaryText)
        .menuOrder(.fixed)
        .disabled(app.restoringLibrary || delivery != nil)
        .accessibilityLabel("CSV")
        .accessibilityIdentifier("menu.backups.csv")
        .sheet(isPresented: $showingSettings) {
            if #available(iOS 18.0, *) {
                settings.frame(idealWidth: 580, idealHeight: 640, maxHeight: 640).presentationSizing(.fitted).panelPresentation()
            } else {
                settings.panelPresentation()
            }
        }
        .alert("CSV Export", isPresented: Binding(
            get: { exportNotice != nil }, set: { if !$0 { exportNotice = nil } }
        )) {
            Button("Cancel", role: .cancel) {}
            Button("Export") { export() }
        } message: {
            Text(exportNotice ?? "")
        }
    }

    private var settings: some View {
        VStack(spacing: 20) {
            CardHeader(title: "CSV Export", topInset: 10, horizontalInset: 10, height: 64) {
                EmptyView()
            } trailing: {
                GlassCircleButton(symbol: "xmark", label: "Close", identifier: "menu.backups.csv.close", size: 44) {
                    showingSettings = false
                }
            }
            SettingsGroup {
                SettingsPickerRow(title: "Encoding", options: MetadataCSV.Encoding.allCases.map { ($0, $0.rawValue) },
                                  selection: $encoding)
                SettingsPickerRow(title: "Separator", options: MetadataCSV.Separator.allCases.map { ($0, $0.rawValue) },
                                  selection: $separator)
            }
            .menuOrder(.fixed)
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.panel.primaryText)
        .background(Theme.panel.card)
    }

    private func export() {
        guard !app.restoringLibrary, delivery == nil else { return }
        do {
            let entries = SortKey.ordered(library.visibleEntries, ignoreArticles: library.ignoreArticles)
            let data = try MetadataCSV.exportData(entries, encoding: encoding, separator: separator)
            let file = try ExportedFile(data: data, title: "Export", kind: separator == .tab ? .tsv : .csv)
            delivery = ShareDelivery(content: .file(file), print: false)
        } catch {
            app.errorMessage = error.localizedDescription
        }
    }
}
