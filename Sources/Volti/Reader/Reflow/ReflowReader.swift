import SwiftUI

@MainActor
struct ReflowReader: View {
    let renderer: PageRenderer
    let viewport: ReflowViewport
    @Binding var speed: Double
    let scrolling: Bool
    @Binding var playing: Bool
    @Binding var controlsVisible: Bool

    @Environment(\.scenePhase) private var phase
    @GestureState private var drag: CGFloat = 0

    private var layout: ReflowLayout { viewport.layout }
    private var position: CGFloat { viewport.position }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let offset = layout.clamped(position - drag / width)
            let running = scrolling && playing && phase == .active && drag == 0 && position < layout.extent
            ZStack(alignment: .topLeading) {
                Color.white
                ForEach(layout.visible(at: offset)) { zone in
                    let aspect = renderer.pageAspect(of: zone.id.page)
                    let size = zone.size(viewportWidth: width, aspect: aspect)
                    ReflowTile(renderer: renderer, zone: zone, size: size, aspect: aspect)
                        .offset(x: (zone.start - offset) * width, y: (proxy.size.height - size.height) / 2)
                }
            }
            .frame(width: width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture().updating($drag) { value, state, _ in
                state = value.translation.width
            }.onEnded { value in
                viewport.move(to: position - value.translation.width / width)
            })
            .onTapGesture { tap(at: $0.x / width) }
            .task(id: running ? width : 0) {
                guard running else { return }
                var last = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    let delta = ReflowLayout.distance(speed: speed, seconds: min(0.1, now - last), width: width)
                    last = now
                    viewport.move(to: position + delta)
                    if position >= layout.extent {
                        playing = false
                        return
                    }
                }
            }
        }
    }

    private func tap(at fraction: CGFloat) {
        let zone = TapZone(fraction: fraction)
        if zone == .centre {
            if scrolling { playing.toggle() } else { controlsVisible.toggle() }
        } else if scrolling {
            speed = min(1, max(0, speed + (zone == .right ? 0.05 : -0.05)))
        } else {
            withAnimation(.easeOut(duration: Motion.pageTurnDuration)) {
                viewport.move(to: layout.stepped(from: position, forward: zone == .right))
            }
        }
    }
}

@MainActor
private struct ReflowTile: View {
    let renderer: PageRenderer
    let zone: ReflowLayout.Zone
    let size: CGSize
    let aspect: CGFloat

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false

    private struct Request: Equatable {
        let renderer: ObjectIdentifier
        let rect: CGRect
        let pixels: CGSize
    }

    var body: some View {
        let density = min(scale, 3072 / max(1, max(size.width, size.height)))
        let pixels = CGSize(width: max(1, (size.width * density).rounded()),
                            height: max(1, (size.height * density).rounded()))
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else if failed {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.gray)
                    .accessibilityLabel("Unable to render page")
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: Request(renderer: ObjectIdentifier(renderer), rect: zone.rect, pixels: pixels)) {
            guard (0..<renderer.physicalCount).contains(zone.id.page) else { failed = true; return }
            // Render just this part of the untrimmed page through the original-page preview lane.
            let frame = PageFrame(physical: zone.id.page, region: zone.rect, angle: 0, aspect: aspect, isSplit: false)
            let result = await renderer.cropPreview(frame: frame, size: pixels)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }
}
