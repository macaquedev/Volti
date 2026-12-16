import SwiftUI

struct ScanImage: View {
    var page: ScanPage
    var limit: CGFloat
    var cropHandles: Binding<ScanCorners>?
    @State private var image: CGImage?
    @State private var failed = false

    private struct Request: Equatable {
        var id: UUID
        var turns: Int
        var adjustments: ScanAdjustments
        var crop: ScanCorners?
    }

    private var request: Request {
        Request(id: page.id, turns: page.turns, adjustments: page.adjustments,
                crop: cropHandles == nil ? page.corners : nil)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if failed {
                    Image(systemName: "exclamationmark.triangle").accessibilityLabel("Unable to render page")
                } else if let image {
                    let size = proxy.size.fittingPage(aspect: CGFloat(image.width) / CGFloat(image.height))
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                        .overlay {
                            if let cropHandles {
                                ScanCropHandles(corners: cropHandles, size: size)
                            }
                        }
                } else {
                    ProgressView()
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .task(id: request) {
            do {
                if image != nil { try await Task.sleep(for: .milliseconds(65)) }
                let rendered = try await ScanRendering.shared.render(page, limit: limit, cropping: cropHandles != nil)
                try Task.checkCancellation()
                image = rendered
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct ScanCropHandles: View {
    @Binding var corners: ScanCorners
    let size: CGSize

    var body: some View {
        let points = corners.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        ZStack {
            Path { path in
                path.addLines(points)
                path.closeSubpath()
            }
            .stroke(.blue, lineWidth: 2)
            ForEach(points.indices, id: \.self) { i in
                Circle().fill(.blue).stroke(.white, lineWidth: 2)
                    .frame(width: 22, height: 22)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                    .position(points[i])
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("scanCrop")).onChanged { drag in
                        guard size.width > 0, size.height > 0 else { return }
                        corners.move(i, to: CGPoint(x: drag.location.x / size.width, y: drag.location.y / size.height))
                    })
            }
        }
        .coordinateSpace(name: "scanCrop")
    }
}

struct ScanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var page: ScanPage
    @State var allPages: Bool
    let commit: (ScanPage, Bool) -> Void
    @State private var cropping = false
    @State private var adjusting = false

    var body: some View {
        NavigationStack {
            VStack {
                ScanImage(page: page, limit: 1700, cropHandles: cropping ? $page.corners : nil)
                    .padding(28)
                if adjusting {
                    VStack {
                        adjustment("Saturation", $page.adjustments.saturation, 0...2)
                        adjustment("Contrast", $page.adjustments.contrast, 0.5...2)
                        adjustment("Brightness", $page.adjustments.brightness, -0.5...0.5)
                        Toggle("Apply color adjustments to all pages", isOn: $allPages)
                    }.padding(.horizontal, 30)
                }
                HStack(spacing: 28) {
                    Button("Enhance", systemImage: "wand.and.stars") { page.adjustments.enhanced.toggle() }
                        .tint(page.adjustments.enhanced ? .blue : .primary)
                    Button("Adjust", systemImage: "slider.horizontal.3") { adjusting.toggle(); cropping = false }
                    Button("Crop", systemImage: "crop") { cropping.toggle(); adjusting = false }
                        .tint(cropping ? .blue : .primary)
                    Button("Reset", systemImage: "arrow.counterclockwise") {
                        if cropping { page.corners = ScanCorners() } else { page.adjustments = ScanAdjustments() }
                    }
                }.padding()
            }
            .navigationTitle(allPages ? "Adjust All Pages" : "Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Rotate left", systemImage: "rotate.left") { page.rotate(clockwise: false) }.labelStyle(.iconOnly)
                    Button("Rotate right", systemImage: "rotate.right") { page.rotate(clockwise: true) }.labelStyle(.iconOnly)
                    Button("Done") { commit(page, allPages); dismiss() }
                }
            }
            .task(id: cropping) {
                guard cropping, page.corners == ScanCorners() else { return }
                let turns = page.turns
                if let detected = try? await ScanRendering.shared.detectCorners(page),
                   !Task.isCancelled, turns == page.turns, page.corners == ScanCorners() {
                    page.corners = detected
                }
            }
        }
        .onAppear { adjusting = allPages }
    }

    private func adjustment(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).frame(width: 100, alignment: .leading)
            Slider(value: value, in: range).accessibilityLabel(label)
        }
    }
}
