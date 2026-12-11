import SwiftUI

struct SegmentItem<ID: Hashable>: Identifiable {
    let id: ID
    let symbol: String
    let label: String
}

struct IconSegmentBar<ID: Hashable>: View {
    let items: [SegmentItem<ID>]
    @Binding var selection: ID

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items) { item in
                    let isSelected = item.id == selection
                    Button { selection = item.id } label: {
                        Image(systemName: item.symbol)
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 52, height: 34)
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .background(isSelected ? Color.openScoreAccent : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.label)
                    .accessibilityIdentifier("segment.\(item.label.lowercased())")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(4)
        }
        .background(.quaternary.opacity(0.6), in: Capsule())
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}
