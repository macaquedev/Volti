import SwiftUI

struct ScoreMergePrompt: ViewModifier {
    @Binding var pending: [Score]
    @Binding var isEditing: Bool
    @Environment(AppModel.self) private var app
    @AppStorage("setting.mergeOriginals") private var disposition = ScoreMerge.Disposition.ask
    @State private var completed: ScoreMerge?

    func body(content: Content) -> some View {
        content
            .background {
                let scores = pending
                PanelPrompt(isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }),
                            title: "Save as:", initialValue: "", action: "Merge",
                            isValid: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { name in
                    Task {
                        guard let merge = await app.merge(scores, title: name) else { return }
                        isEditing = false
                        switch disposition.effective(preventsDeleting: Restrictions.preventsDeleting) {
                        case .ask: completed = merge
                        case .keep: break
                        case .delete: await app.trashOriginals(of: merge)
                        }
                    }
                }
            }
            .fullScreenCover(item: $completed) { merge in
                MergeOriginalsPrompt { choice, remember in
                    completed = nil
                    guard !Restrictions.preventsDeleting else { return }
                    if remember { disposition = choice }
                    if choice == .delete { Task { await app.trashOriginals(of: merge) } }
                }
                .panelOverlay()
            }
    }
}

private struct MergeOriginalsPrompt: View {
    let choose: (ScoreMerge.Disposition, Bool) -> Void
    @State private var remember = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 0) {
                Text("Delete the original files?")
                    .font(.system(size: 17))
                    .padding(.top, 22)
                RememberChoiceToggle(remember: $remember, spacing: 8, identifier: "menu.scores.merge.always")
                    .padding(.horizontal, 13)
                    .frame(height: 40)
                    .background(Theme.panel.ink.opacity(0.12), in: Capsule())
                    .padding(.top, 25)
                Spacer()
                HStack(spacing: 8) {
                    PromptChoiceButton(title: "Keep") { choose(.keep, remember) }
                        .keyboardShortcut(.cancelAction)
                    PromptChoiceButton(title: "Delete", destructive: true) { choose(.delete, remember) }
                }
                .padding(16)
            }
            .frame(width: 320, height: 206)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 36))
            .accessibilityAddTraits(.isModal)
        }
        .panelSurface()
    }
}
