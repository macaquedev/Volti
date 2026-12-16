import SwiftUI

/// Page range controls use physical page numbers, even if the score has printed labels.
struct PDFShareOptions: View {
    let title: String
    let action: String
    let annotated: Bool
    let pageCount: Int
    @Binding var defaultAspect: PDFExportAspect
    let submit: (Range<Int>, PDFExportAspect) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var first = 1
    @State private var last: Int?
    @State private var aspect: PDFExportAspect?
    @State private var setDefault = false

    private var end: Int { last ?? max(1, pageCount) }
    private var selection: PDFExportAspect { aspect ?? defaultAspect }

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: title, topInset: 10, height: 77) {
                Button { dismiss() } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.system(size: 17, weight: .medium))
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(Theme.panel.selectedRow, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("share.back")
            } trailing: {
                PillTextButton(title: action, isEnabled: pageCount > 0, isProminent: true) {
                    if annotated && setDefault { defaultAspect = selection }
                    submit((first - 1)..<end, selection)
                }
                .accessibilityIdentifier("share.submit")
            }
            .padding(.horizontal, -6)
            ScrollView {
                VStack(spacing: 25) {
                    SettingsGroup(header: "Page Range") {
                        counter("Start page", value: $first, range: 1...end, id: "start")
                        counter("End page", value: Binding(get: { end }, set: { last = $0 }),
                                range: first...max(1, pageCount), id: "end")
                    }
                    if annotated {
                        SettingsGroup(header: "Aspect Ratio", tint: Theme.panel.accent) {
                            ForEach(PDFExportAspect.allCases, id: \.self) { option in
                                Button { aspect = option } label: {
                                    HStack {
                                        SettingsLabel(title: option.rawValue)
                                        Spacer()
                                        if selection == option {
                                            Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Theme.panel.accent)
                                        }
                                    }
                                    .modifier(SettingsRowFrame(hasIcon: false))
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selection == option ? .isSelected : [])
                                .accessibilityIdentifier("share.aspect." + option.rawValue.lowercased())
                            }
                            SettingsToggleRow(title: "Set as default", isOn: $setDefault, identifier: "share.default")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
        .cardPage()
    }

    private func counter(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, id: String) -> some View {
        Stepper(value: value, in: range) {
            HStack {
                SettingsLabel(title: title)
                Spacer()
                Text(String(value.wrappedValue)).foregroundStyle(Theme.panel.secondaryText)
            }
        }
        .accessibilityIdentifier("share.range." + id)
        .modifier(SettingsRowFrame(hasIcon: false))
    }
}
