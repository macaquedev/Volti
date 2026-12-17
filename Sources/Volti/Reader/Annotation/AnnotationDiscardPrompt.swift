import SwiftUI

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
                RememberChoiceToggle(remember: $remember, spacing: 12, identifier: "annotation.discard.always")
                    .frame(height: 44)
                    .offset(x: 4, y: 2)
                Spacer(minLength: 0)
                PromptChoiceButton(title: "Keep Working", action: keepWorking)
                    .accessibilityIdentifier("annotation.keep")
                    .keyboardShortcut(.cancelAction)
                PromptChoiceButton(title: "Do Not Save", destructive: true) {
                    if annotations.finishEditing(saving: false) && remember {
                        UserDefaults.standard.set(true, forKey: Self.preference)
                    }
                }
                .accessibilityIdentifier("annotation.discard")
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

    private func keepWorking() { annotations.showsDiscardPrompt = false }
}
