import SwiftUI

struct MetronomePanel: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case metronome = "Metronome", pitch = "Pitch", tuner = "Tuner"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .metronome

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Picker("Utility", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("menu.metronome.tabs")
                .padding(.horizontal, 16)

                ContentUnavailableView(
                    tab.rawValue, systemImage: symbol,
                    description: Text("The \(tab.rawValue.lowercased()) arrives in a later phase."))
            }
            .padding(.top, 12)
            .navigationTitle("Audio")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var symbol: String {
        switch tab {
        case .metronome: "metronome"
        case .pitch: "pianokeys"
        case .tuner: "tuningfork"
        }
    }
}
