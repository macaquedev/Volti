import SwiftUI

extension View {
    func comingSoonAlert(_ feature: Binding<String?>) -> some View {
        alert(
            feature.wrappedValue ?? "",
            isPresented: Binding(get: { feature.wrappedValue != nil }, set: { if !$0 { feature.wrappedValue = nil } })
        ) {
            Button("OK") { feature.wrappedValue = nil }
        } message: {
            Text("This feature is not available yet.")
        }
    }
}
