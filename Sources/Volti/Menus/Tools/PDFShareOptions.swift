import SwiftUI

struct ShareOptionsPage<Content: View>: View {
    let title: String
    let action: String
    var isEnabled = true
    let submit: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss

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
                PillTextButton(title: action, isEnabled: isEnabled, isProminent: true, action: submit)
                    .accessibilityIdentifier("share.submit")
            }
            .padding(.horizontal, -6)
            ScrollView {
                VStack(spacing: 25) { content() }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
            }
        }
        .cardPage(background: Theme.panel.shareBackground)
    }
}

/// Item controls show physical page numbers. The submitted range stays relative
/// to the selected score, so export applies the bookmark offset exactly once.
struct PDFShareOptions: View {
    let title: String
    let action: String
    let annotated: Bool
    let rangeScore: Score?
    @Binding var defaultAspect: PDFExportAspect
    let submit: (Range<Int>?, PDFExportAspect) -> Void

    @State private var first = 1
    @State private var last: Int?
    @State private var aspect: PDFExportAspect?
    @State private var setDefault = false

    private var selection: PDFExportAspect { aspect ?? defaultAspect }

    private var pages: ClosedRange<Int>? {
        guard let pageCount = rangeScore?.pageCount, pageCount > 0 else { return nil }
        let end = min(pageCount, last ?? pageCount)
        return min(first, end)...end
    }

    var body: some View {
        ShareOptionsPage(title: title, action: action, isEnabled: rangeScore == nil || pages != nil, submit: {
            if annotated && setDefault { defaultAspect = selection }
            submit(pages.map { ($0.lowerBound - 1)..<$0.upperBound }, selection)
        }) {
            if let pageCount = rangeScore?.pageCount, let pages {
                SettingsGroup(header: "Page Range") {
                    counter("Start page", value: Binding(get: { pages.lowerBound }, set: { first = $0 }),
                            range: 1...pages.upperBound, id: "start")
                    counter("End page", value: Binding(get: { pages.upperBound }, set: { last = $0 }),
                            range: pages.lowerBound...pageCount, id: "end")
                }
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
    }

    private func counter(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, id: String) -> some View {
        Stepper(value: value, in: range) {
            HStack {
                SettingsLabel(title: title)
                Spacer()
                if let physical = rangeScore?.physicalPage(forRelativePage: value.wrappedValue - 1) {
                    Text(String(physical + 1)).foregroundStyle(Theme.panel.secondaryText)
                }
            }
        }
        .accessibilityIdentifier("share.range." + id)
        .modifier(SettingsRowFrame(hasIcon: false))
    }
}
