import SwiftUI

/// Legacy entry point kept for callers that still present properties as a sheet.
struct PropertiesSheet: View {
    let score: Score

    var body: some View {
        MetadataPanel(scoreIDs: score.id.map { [$0] } ?? [], initialTab: .properties)
            .background(PanelPalette.card)
            .environment(\.colorScheme, .dark)
    }
}
