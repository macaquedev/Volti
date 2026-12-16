import SwiftUI

/// The iPad action sheet doesn't display SwiftUI's dialog suppression switch.
struct AnnotationDiscardPrompt: View {
    static let preference = "annotation.discardWithoutAsking"
    let annotations: AnnotationModel
    @State private var remember = false

    var body: some View {
        ZStack(alignment: annotations.barAtBottom ? .bottomLeading : .topLeading) {
            Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                .onTapGesture { keepWorking() }
            VStack(spacing: 8) {
                Text("Are you sure?")
                    .font(.system(size: 16))
                    .padding(.top, 6)
                HStack(spacing: 12) {
                    Text("Always:").font(.system(size: 13)).foregroundStyle(.secondary)
                    Toggle("Always", isOn: $remember)
                        .labelsHidden()
                        .tint(Theme.panel.accent)
                        .accessibilityIdentifier("annotation.discard.always")
                }
                .frame(height: 44)
                .offset(x: 4, y: 2)
                Spacer(minLength: 0)
                action("Keep Working", id: "keep", perform: keepWorking)
                    .keyboardShortcut(.cancelAction)
                action("Do Not Save", id: "discard", destructive: true) {
                    if annotations.finishEditing(saving: false) && remember {
                        UserDefaults.standard.set(true, forKey: Self.preference)
                    }
                }
            }
            .padding(16)
            .frame(width: 300, height: 248)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 36))
            .shadow(color: Theme.shadow.opacity(0.22), radius: 20, y: 5)
            .padding(.leading, 10)
            .padding(.vertical, 3)
            .accessibilityAddTraits(.isModal)
        }
        .panelSurface()
    }

    private func action(_ title: String, id: String, destructive: Bool = false,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(destructive ? Theme.status.destructiveText : Theme.panel.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Theme.panel.ink.opacity(0.20), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("annotation." + id)
    }

    private func keepWorking() { annotations.showsDiscardPrompt = false }
}
