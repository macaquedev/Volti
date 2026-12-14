import SwiftUI

/// The floating panel forScore opens when the selected stamp tool is tapped again.
struct StampPanel: View {
    let annotations: AnnotationModel
    @State private var set: StampSet
    @State private var page = 0

    private static let columns = 5
    private static let rowsPerPage = 7
    private static let width: CGFloat = 322

    init(annotations: AnnotationModel) {
        self.annotations = annotations
        _set = State(initialValue: StampLibrary.set(containing: annotations.selectedPreset?.stamp ?? StampLibrary.defaultID))
    }

    private var preset: AnnotationPreset? { annotations.selectedPreset }

    private var pages: [[Stamp]] {
        let size = Self.columns * Self.rowsPerPage
        return stride(from: 0, to: set.stamps.count, by: size).map { Array(set.stamps[$0..<min($0 + size, set.stamps.count)]) }
    }

    var body: some View {
        VStack(spacing: 6) {
            Capsule().fill(.secondary.opacity(0.6)).frame(width: 44, height: 5).padding(.top, 6)
            header
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, stamps in
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: Self.columns), spacing: 2) {
                        ForEach(stamps) { stamp in cell(stamp) }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .id(set.id)
            controls
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(width: Self.width, height: 590)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .accessibilityIdentifier("annotation.stampPanel")
        .annotationBarSurface()
    }

    private var header: some View {
        HStack {
            Menu {
                Section("Add Stamp") {
                    ForEach(["Draw", "Photo Library", "Files", "Browse Images", "Symbol"], id: \.self) { Button($0) {}.disabled(true) }
                }
                Section("Edit") {
                    ForEach(["Rearrange...", "Select..."], id: \.self) { Button($0) {}.disabled(true) }
                }
            } label: {
                circleLabel("ellipsis")
            }
            .tint(.primary)
            .accessibilityIdentifier("annotation.stampPanel.menu")
            Spacer()
            Menu {
                ForEach(StampLibrary.sets) { option in
                    Button(option.title) { set = option; page = 0 }
                        .accessibilityIdentifier("annotation.stampSet.\(option.id)")
                }
                ForEach(StampLibrary.comingSoonSetTitles, id: \.self) { title in
                    Button(title) {}.disabled(true)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(set.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .tint(.primary)
            .accessibilityIdentifier("annotation.stampSet.menu")
            Spacer()
            Button { annotations.showsStampPanel = false } label: { circleLabel("xmark") }
                .buttonStyle(.plain)
                .tint(.primary)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("annotation.stampPanel.close")
        }
        .padding(.top, 4)
    }

    private func circleLabel(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .background(Color(uiColor: .systemBackground), in: Circle())
    }

    private func cell(_ stamp: Stamp) -> some View {
        let isSelected = preset.map { StampLibrary.stamp(id: $0.stamp).id == stamp.id } ?? false
        return Button {
            guard var updated = preset else { return }
            updated.stamp = stamp.id
            annotations.update(updated)
        } label: {
            StampGlyph(stamp: stamp, colour: .primary)
                .frame(width: 48, height: 46)
                .background(isSelected ? Theme.annotationBar.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stamp.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("annotation.stamp.\(stamp.id)")
    }

    private var controls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Slider(value: widthBinding, in: 16...120)
                    .accessibilityIdentifier("annotation.stampPanel.size")
                Text("\(Int(preset?.width ?? 0))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.annotationBar.accent)
                    .frame(width: 28, height: 28)
                    .overlay(Circle().stroke(Theme.annotationBar.accent.opacity(0.5), lineWidth: 2))
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(uiColor: .systemBackground), in: Capsule())
            HStack(spacing: 10) {
                Image(systemName: "paintbrush.pointed.fill").font(.system(size: 20)).foregroundStyle(.primary)
                ColorPicker("Colour", selection: colourBinding, supportsOpacity: true).labelsHidden()
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(uiColor: .systemBackground), in: Capsule())
        }
    }

    private var widthBinding: Binding<Double> {
        Binding(
            get: { preset?.width ?? 40 },
            set: { value in
                guard var updated = preset else { return }
                updated.width = value
                annotations.update(updated)
            })
    }

    private var colourBinding: Binding<Color> {
        Binding(
            get: { preset?.colour.color ?? .black },
            set: { value in
                guard var updated = preset else { return }
                updated.colour = RGBA(UIColor(value))
                annotations.update(updated)
            })
    }
}
