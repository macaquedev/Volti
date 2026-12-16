import SwiftUI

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
            content
                .padding(.top, 20)
                .padding(.bottom, 28)
                .frame(width: frame.width, height: frame.height)
                .background(Theme.annotationBar.icon.opacity(stamps ? 0.04 : 0.06))
                .background(Theme.annotationBar.toolRow)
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
        .tint(Theme.annotationBar.accent)
        .annotationBarSurface()
    }

    @ViewBuilder private var content: some View {
        switch preset.kind {
        case .arc: ShapesPanel(annotations: annotations, preset: preset)
        case .stamp: StampPanel(annotations: annotations)
        case .pen, .highlighter: EmptyView()
        }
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
