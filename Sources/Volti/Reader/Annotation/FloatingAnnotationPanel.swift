import SwiftUI

/// Both presentations edit the preset displayed in the palette. A tiled
/// palette can remain visible while a different drawing tool is active.
struct AnnotationToolPanel: View {
    let annotations: AnnotationModel
    let preset: AnnotationPreset
    let tiled: Bool

    var body: some View {
        let panel = PanelPreset(annotations: annotations, value: preset, tiled: tiled)
        Group {
            switch preset.kind {
            case .arc: ShapesPanel(panel: panel)
            case .stamp: StampPanel(panel: panel)
            case .pen, .highlighter: EmptyView()
            }
        }
        .id(preset.id)
        .padding(.top, tiled ? 0 : 20)
        .padding(.bottom, tiled ? 0 : 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.annotationBar.icon.opacity(preset.kind == .stamp ? 0.04 : 0.06))
        .background(Theme.annotationBar.toolRow)
        .tint(Theme.annotationBar.accent)
        .annotationBarSurface()
    }
}

@MainActor
struct PanelPreset {
    let annotations: AnnotationModel
    let value: AnnotationPreset
    let tiled: Bool

    // Pickers and imports can outlive the row that opened them. Read the latest
    // version by ID, and never redirect a pending change to the active pen.
    var current: AnnotationPreset? {
        guard annotations.isEditing, tiled || annotations.selectedPreset?.id == value.id,
              let current = annotations.presets.first(where: { $0.id == value.id }),
              current.kind == value.kind else { return nil }
        // Another scene can edit the shared palette before this scene sees the
        // preferences notification. Check before any stamp artwork is written.
        guard PresetLibrary.isCurrent(current) else {
            annotations.refreshPresets()
            return nil
        }
        return current
    }

    func update(activate: Bool = false, _ edit: (inout AnnotationPreset) -> Void) {
        guard let current else { return }
        var updated = current
        edit(&updated)
        if updated != current { annotations.update(updated) }
        if activate, tiled, annotations.selectedPreset?.id != updated.id, annotations.presets.contains(updated) {
            annotations.tool = .preset(updated.id)
        }
    }
}

/// Only the palette intercepts touches. The rest of the editor stays live while it is open.
struct FloatingAnnotationPanel: View {
    let annotations: AnnotationModel
    let preset: AnnotationPreset
    @State private var placement: CGRect?
    @GestureState private var preview: CGRect? = nil

    private var stamps: Bool { preset.kind == .stamp }
    private var identifier: String { stamps ? "annotation.stampPanel" : "annotation.shapePanel" }

    var body: some View {
        GeometryReader { area in
            let layout = PanelLayout(space: area.size, stamps: stamps)
            let base = layout.fitted(placement ?? layout.initial)
            let frame = preview ?? base
            let outline = RoundedRectangle(cornerRadius: 16, style: .continuous)
            AnnotationToolPanel(annotations: annotations, preset: preset, tiled: false)
                .frame(width: frame.width, height: frame.height)
                .clipShape(outline)
                .contentShape(outline)
                .overlay(alignment: .top) {
                    grip
                        .gesture(drag(.move, from: base, in: layout))
                        .onTapGesture(count: 2) { withAnimation(Motion.layersPanel) { placement = nil } }
                        .accessibilityLabel("Move panel")
                        .accessibilityIdentifier(identifier + ".handle")
                }
                .overlay(alignment: .bottom) {
                    grip
                        .gesture(drag(.height, from: base, in: layout))
                        .accessibilityLabel("Resize panel")
                        .accessibilityIdentifier(identifier + ".resize")
                }
                .overlay(alignment: .trailing) {
                    if stamps {
                        Color.clear.frame(width: 10, height: 88)
                            .contentShape(Rectangle())
                            .gesture(drag(.width, from: base, in: layout))
                            .accessibilityIdentifier(identifier + ".resizeWidth")
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if stamps {
                        Capsule().fill(.secondary.opacity(0.6))
                            .frame(width: 12, height: 5)
                            .rotationEffect(.degrees(-45))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                            .gesture(drag(.corner, from: base, in: layout))
                            .accessibilityIdentifier(identifier + ".resizeCorner")
                    }
                }
                .shadow(color: Theme.shadow.opacity(0.23), radius: 20, y: 5)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(identifier)
                .position(x: frame.midX, y: frame.midY)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .padding(annotations.barAtBottom ? .bottom : .top, AnnotationToolbarMetrics.height)
        .annotationBarSurface()
    }

    private var grip: some View {
        Capsule().fill(.secondary.opacity(0.6))
            .frame(width: 44, height: 5)
            .frame(width: 108, height: 26)
            .contentShape(Rectangle())
    }

    private func drag(_ action: PanelLayout.Action, from base: CGRect, in layout: PanelLayout) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .updating($preview) { value, frame, _ in
                frame = layout.applying(action, translation: value.translation, to: base)
            }
            .onEnded { value in
                placement = layout.applying(action, translation: value.translation, to: base)
            }
    }
}

/// Geometry is relative to the free space between the toolbar and the opposite screen edge.
private struct PanelLayout {
    enum Action { case move, height, width, corner }

    let space: CGSize
    let stamps: Bool

    var initial: CGRect {
        CGRect(x: 0, y: stamps ? 180 : 0, width: stamps ? 320 : 260, height: 600)
    }

    func fitted(_ frame: CGRect) -> CGRect {
        let width = min(space.width, stamps ? min(620, max(320, frame.width)) : 260)
        let height = min(space.height, min(860, max(390, frame.height)))
        return CGRect(x: min(space.width - width, max(0, frame.minX)),
                      y: min(space.height - height, max(0, frame.minY)), width: width, height: height)
    }

    func applying(_ action: Action, translation: CGSize, to base: CGRect) -> CGRect {
        if action == .move { return fitted(base.offsetBy(dx: translation.width, dy: translation.height)) }
        var frame = base
        if action != .height {
            frame.size.width = min(space.width - base.minX, max(0, base.width + translation.width))
        }
        if action != .width {
            frame.size.height = min(space.height - base.minY, max(0, base.height + translation.height))
        }
        return fitted(frame)
    }
}
