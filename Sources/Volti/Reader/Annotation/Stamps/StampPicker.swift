import SwiftUI

struct StampGlyph: View {
    let stamp: Stamp
    let colour: Color

    var body: some View {
        switch stamp.artwork {
        case .music(let glyph):
            Canvas { context, size in
                let path = StampGeometry.path(for: glyph, centre: CGPoint(x: size.width / 2, y: size.height / 2), box: min(size.width, size.height))
                context.fill(Path(path), with: .color(colour))
            }
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 18)).foregroundStyle(colour)
        case .image(let url):
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFit().frame(width: 30, height: 30)
            }
        }
    }
}

/// A five-column grid that pages through one stamp set, with a menu to switch sets.
struct StampPicker: View {
    @Binding var selection: String
    @State private var set: StampSet
    @State private var page = 0

    private static let columns = 5
    private static let rowsPerPage = 6

    init(selection: Binding<String>) {
        _selection = selection
        let current = StampLibrary.set(containing: selection.wrappedValue)
        _set = State(initialValue: current)
        let index = current.stamps.firstIndex { $0.id == StampLibrary.stamp(id: selection.wrappedValue).id } ?? 0
        _page = State(initialValue: index / (Self.columns * Self.rowsPerPage))
    }

    private var pages: [[Stamp]] {
        let size = Self.columns * Self.rowsPerPage
        return stride(from: 0, to: set.stamps.count, by: size).map { Array(set.stamps[$0..<min($0 + size, set.stamps.count)]) }
    }

    var body: some View {
        VStack(spacing: 8) {
            Menu {
                ForEach(StampLibrary.sets) { option in
                    Button(option.title) {
                        set = option
                        page = 0
                    }
                    .accessibilityIdentifier("annotation.stampSet.\(option.id)")
                }
                ForEach(StampLibrary.comingSoonSetTitles, id: \.self) { title in
                    Button("\(title) (coming soon)") {}
                        .disabled(true)
                        .accessibilityIdentifier("annotation.stampSet.\(title.lowercased())")
                }
            } label: {
                HStack(spacing: 4) {
                    Text(set.title).font(.headline)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
            }
            .accessibilityIdentifier("annotation.stampSet.menu")
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, stamps in
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: Self.columns), spacing: 8) {
                        ForEach(stamps) { stamp in cell(stamp) }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .frame(height: 340)
            .id(set.id)
        }
    }

    private func cell(_ stamp: Stamp) -> some View {
        let isSelected = StampLibrary.stamp(id: selection).id == stamp.id
        return Button { selection = stamp.id } label: {
            StampGlyph(stamp: stamp, colour: .primary)
                .frame(width: 40, height: 40)
                .background(isSelected ? Theme.annotationBar.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stamp.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("annotation.stamp.\(stamp.id)")
    }
}
