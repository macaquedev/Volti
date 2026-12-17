import SwiftUI

/// The first row exists even while Find is hidden or scrolled off screen.
enum FindAnchor: Hashable { case top }

extension View {
    func menuFind(_ target: FindTarget?, reveal: Binding<Bool>, proxy: ScrollViewProxy? = nil) -> some View {
        modifier(MenuFind(target: target, revealed: reveal, proxy: proxy))
    }
}

private struct MenuFind: ViewModifier {
    let target: FindTarget?
    @Binding var revealed: Bool
    let proxy: ScrollViewProxy?
    @Environment(ShellModel.self) private var shell
    @State private var pendingFocus = false

    func body(content: Content) -> some View {
        if let proxy {
            listen(content, using: proxy)
        } else {
            ScrollViewReader { listen(content, using: $0) }
        }
    }

    private func listen(_ content: Content, using proxy: ScrollViewProxy) -> some View {
        content
            .environment(\.pendingFindFocus, $pendingFocus)
            .onChange(of: shell.findRequest) {
                guard let target, shell.findRequest?.target == target else { return }
                proxy.scrollTo(FindAnchor.top, anchor: .top)
                revealed = true
                pendingFocus = true
            }
            .task(id: shell.libraryReveal) {
                guard let request = shell.libraryReveal, request.target == target else { return }
                // Initial appearance also populates the derived score list.
                await Task.yield()
                guard !Task.isCancelled, shell.libraryReveal == request else { return }
                // ForEach uses optional database IDs. A nil anchor scrolls only as far as needed.
                proxy.scrollTo(Optional(request.rowID))
            }
            .onDisappear { pendingFocus = false }
    }
}

private struct FindFocusKey: EnvironmentKey {
    static var defaultValue: Binding<Bool>? { nil }
}

private extension EnvironmentValues {
    var pendingFindFocus: Binding<Bool>? {
        get { self[FindFocusKey.self] }
        set { self[FindFocusKey.self] = newValue }
    }
}

/// A lazy list may create the field only after scrollTo has completed.
/// Consume the request once, so later pull-to-reveal gestures never steal focus.
struct MenuFindFocus: ViewModifier {
    @Environment(\.pendingFindFocus) private var pending
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        if let pending {
            content
                .focused($focused)
                .onChange(of: pending.wrappedValue, initial: true) {
                    guard pending.wrappedValue else { return }
                    pending.wrappedValue = false
                    focused = true
                }
                .onKeyPress(.escape) {
                    guard focused else { return .ignored }
                    focused = false
                    return .handled
                }
        } else {
            content
        }
    }
}
