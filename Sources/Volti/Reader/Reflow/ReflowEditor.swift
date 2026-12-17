import SwiftUI

@MainActor
struct ReflowEditor: View {
    @Environment(AppModel.self) private var app
    let renderer: PageRenderer
    let scoreID: Int64
    let automatic: [Int: [CGRect]]
    @Binding var overrides: [Int: [CGRect]]
    @Binding var page: Int
    let saving: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    let onRescan: () -> Void
    let onTurn: (Int) -> Void

    private typealias Editing = ReflowZoneEditing
    private static let splitColor = Color(red: 148 / 255, green: 217 / 255, blue: 37 / 255)
    private static let resizeColor = Color(red: 36 / 255, green: 166 / 255, blue: 217 / 255)

    @Environment(\.displayScale) private var displayScale
    @State private var selected: Int?
    @State private var showingDelete = false
    @State private var confirmingRescan = false
    @State private var image: UIImage?
    @State private var loadedPage: Int?
    @State private var failed = false
    @State private var toolbarOffset: CGFloat = 0
    @GestureState private var toolbarDrag: CGFloat = 0
    @GestureState private var drag: DragGesture.Value?

    private var zones: [CGRect] { overrides[page] ?? automatic[page] ?? [] }
    private var ready: Bool { loadedPage == page && image != nil }

    private struct Request: Equatable {
        let page: Int
        let width: CGFloat
    }

    var body: some View {
        GeometryReader { proxy in
            // The sheet starts below the status bar and extends under the home
            // indicator. Only the floating toolbar stops at the bottom safe area.
            let available = CGSize(width: proxy.size.width, height: proxy.size.height + proxy.safeAreaInsets.bottom)
            let size = available.fittingPage(aspect: renderer.pageAspect(of: page))
            let windowHeight = available.height + proxy.safeAreaInsets.top
            let request = Request(page: page, width: min(3072, ceil(size.width * displayScale)))
            ZStack {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                    .onTapGesture { select(nil) }
                if ready, let image {
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                        .overlay {
                            SavedPageAnnotations(store: AnnotationStore(dbQueue: app.store.dbQueue),
                                                 scoreID: scoreID, page: page, size: size)
                                .id(page)
                                .allowsHitTesting(false)
                        }
                        .overlay { canvas(size) }
                        .frame(maxHeight: .infinity, alignment: .top)
                } else if failed {
                    ContentUnavailableView("Couldn’t load this page", systemImage: "doc")
                } else {
                    ProgressView()
                }
            }
            .frame(width: available.width, height: available.height)
            .frame(height: proxy.size.height, alignment: .top)
            .overlay(alignment: .bottom) {
                toolbar(size: proxy.size, initial: Editing.newZone(pageHeight: size.height, windowHeight: windowHeight))
                    .offset(y: Editing.toolbarOffset(toolbarOffset, by: toolbarDrag, height: proxy.size.height))
            }
            .task(id: request) {
                guard request.width > 0 else { return }
                failed = false
                let result = await renderer.originalPageImage(physical: request.page, width: request.width)
                guard !Task.isCancelled, request.page == page else { return }
                image = result
                loadedPage = request.page
                failed = result == nil
            }
        }
        .disabled(saving)
    }

    private func select(_ index: Int?) {
        selected = index
        showingDelete = false
    }

    private func toolbar(size: CGSize, initial: CGRect) -> some View {
        let small = size.width < 500
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                if !small { grip(height: size.height, alignment: .leading) }
                button("xmark", "Cancel", onCancel)
            }.glassCapsule()
            Spacer(minLength: 0)
            HStack(spacing: small ? 2 : 12) {
                button("chevron.left", "Previous page") { turn(-1) }
                    .glassCircle().disabled(!renderer.documentRange.contains(page - 1))
                button("viewfinder", "Rescan") { confirmingRescan = true }
                    .glassCircle()
                    .background {
                        PanelPrompt(isPresented: $confirmingRescan, title: "Rescan",
                                    message: "Are you sure? This action cannot be undone.",
                                    action: "Rescan", destructive: true, style: .actionSheet) { _ in
                            select(nil)
                            onRescan()
                        }
                    }
                button("plus", "Add zone") {
                    var updated = zones
                    let index = Editing.insert(initial, into: &updated)
                    overrides[page] = updated
                    select(index)
                }.glassCircle().disabled(!ready)
                button("chevron.right", "Next page") { turn(1) }
                    .glassCircle().disabled(!renderer.documentRange.contains(page + 1))
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                button("checkmark", "Done", onSave)
                if !small { grip(height: size.height, alignment: .trailing) }
            }.glassCapsule()
        }
        .padding(.horizontal, small ? 4 : 30)
    }

    private func grip(height: CGFloat, alignment: Alignment) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(.tertiary)
            .frame(width: 44, height: 44)
            .frame(width: 52, alignment: alignment)
            .contentShape(Rectangle())
            .gesture(DragGesture(coordinateSpace: .global)
                .updating($toolbarDrag) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    toolbarOffset = Editing.toolbarOffset(toolbarOffset, by: value.translation.height, height: height)
                })
            .accessibilityLabel("Move toolbar")
            .accessibilityAdjustableAction { direction in
                toolbarOffset = Editing.toolbarOffset(toolbarOffset, by: direction == .increment ? -44 : 44, height: height)
            }
    }

    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if symbol == "viewfinder" {
                    Image(systemName: symbol).resizable().frame(width: 25, height: 20)
                } else {
                    Image(systemName: symbol).font(.system(size: 22, weight: .medium))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier("reflow.editor.\(symbol)")
    }

    private func turn(_ step: Int) {
        guard renderer.documentRange.contains(page + step) else { return }
        select(nil)
        onTurn(page + step)
    }

    private func canvas(_ size: CGSize) -> some View {
        let boxes = zones
        let frames = boxes.map { Editing.frame($0, in: size) }
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(frames.indices, id: \.self) { index in
                if index != selected {
                    shade(frames[index], selected: false)
                }
            }
            if let selected, boxes.indices.contains(selected) {
                let rect = drag.flatMap { moved(boxes[selected], by: $0, in: size) } ?? boxes[selected]
                let frame = Editing.frame(rect, in: size)
                shade(frame, selected: true)
                ForEach(Editing.Handle.allCases, id: \.self) { handle in
                    Circle()
                        .fill(handle == .split ? Self.splitColor : Self.resizeColor)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                        .position(handle.point(in: frame))
                        .offset(y: -1)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped() // Edge handles stay on the paper, below the status bar.
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($drag) { value, state, _ in state = value }
            .onEnded { value in
                guard !saving, ready, boxes == zones else { return }
                finish(value, frames: frames, size: size)
            })
        .overlay {
            if showingDelete, let selected, frames.indices.contains(selected), drag == nil {
                let frame = frames[selected]
                Button("Delete", role: .destructive) {
                    var updated = zones
                    updated.remove(at: selected)
                    overrides[page] = updated
                    select(nil)
                }
                .font(.system(size: 15))
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .frame(width: 84, height: 44)
                .glassCapsule()
                .position(x: max(42, min(size.width - 42, frame.midX)),
                          y: frame.minY > 60 ? frame.minY - 36 : min(size.height - 22, frame.maxY + 36))
            }
        }
    }

    private func shade(_ rect: CGRect, selected: Bool) -> some View {
        Rectangle()
            .fill(Color.black.opacity(selected ? 0.15 : 0.07))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private func moved(_ zone: CGRect, by touch: DragGesture.Value, in size: CGSize) -> CGRect? {
        let frame = Editing.frame(zone, in: size)
        let handle = Editing.handle(at: touch.startLocation, in: frame)
        guard handle != .split, handle != nil || frame.contains(touch.startLocation),
              hypot(touch.translation.width, touch.translation.height) >= 3 else { return nil }
        return Editing.drag(zone, handle: handle, by: touch.translation, in: size)
    }

    private func finish(_ touch: DragGesture.Value, frames: [CGRect], size: CGSize) {
        var updated = zones
        if let selected, updated.indices.contains(selected) {
            let zone = updated[selected]
            if let changed = moved(zone, by: touch, in: size) {
                updated.remove(at: selected)
                let index = Editing.insert(changed, into: &updated)
                overrides[page] = updated
                select(index)
                return
            }
            if let handle = Editing.handle(at: touch.startLocation, in: frames[selected]) {
                if handle == .split, let parts = Editing.split(zone, in: size) {
                    updated.replaceSubrange(selected...selected, with: parts)
                    overrides[page] = updated
                }
                showingDelete = false
                return
            }
            if frames[selected].contains(touch.startLocation) {
                showingDelete.toggle()
                return
            }
        }
        select(frames.lastIndex { $0.contains(touch.startLocation) })
    }
}
