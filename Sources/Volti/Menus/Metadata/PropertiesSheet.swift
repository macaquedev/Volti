import SwiftUI

/// Legacy entry point kept for callers that still present properties as a sheet.
struct PropertiesSheet: View {
    let score: Score
    @Environment(LibraryModel.self) private var library

    var body: some View {
        MetadataPanel(scores: [score], library: library, initialTab: .properties)
            .background(Theme.panel.card)
            .panelSurface()
    }
}
