import MetalKit
import SwiftUI
import UIKit

final class PageCurlPipeline: @unchecked Sendable {
    static let shared = PageCurlPipeline()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let state: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "curlVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "curlFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let state = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.state = state
    }

    static func warmUp() {
        DispatchQueue.global(qos: .utility).async { _ = shared }
    }

    // A cylinder of `radius` lies along the fold line. Material on the corner side of the fold wraps over it
    // and lies flipped beyond it, showing its paler, mirrored back.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms { float2 size; float2 fold; float2 dir; float radius; float scale; };
    struct Varyings { float4 position [[position]]; };

    vertex Varyings curlVertex(uint id [[vertex_id]]) {
        float2 p = float2(float((id << 1) & 2), float(id & 2));
        Varyings out;
        out.position = float4(p * 2 - 1, 0, 1);
        return out;
    }

    static float coverage(float2 m, float2 size, float scale) {
        float2 edge = min(m, size - m) * scale + 0.5;
        return saturate(min(edge.x, edge.y));
    }

    static float4 face(texture2d<float> page, float2 m, float2 size, float shade, bool back) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float3 c = page.sample(s, m / size).rgb;
        if (back) { c = c * 0.2 + float3(0.96 * 0.8); }
        return float4(c * shade, 1);
    }

    static float4 layer(float4 below, texture2d<float> page, constant Uniforms &u, float2 m, float shade, bool back) {
        float4 above = face(page, m, u.size, shade, back);
        return below + (above - below) * coverage(m, u.size, u.scale);
    }

    fragment float4 curlFragment(Varyings in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                 texture2d<float> page [[texture(0)]]) {
        float2 p = in.position.xy / u.scale;
        float r = u.radius;
        float d = dot(p - u.fold, u.dir);
        float4 color = float4(0);
        if (d <= 0) {
            float shadow = 1 - 0.18 * saturate(1 + d / (2 * r));
            color = layer(color, page, u, p, shadow, false);
            color = layer(color, page, u, p + (M_PI_F * r - 2 * d) * u.dir, 1, true);
        } else {
            float cast = 1 - saturate((d - r) / (1.5 * r));
            color = float4(0, 0, 0, 0.35 * cast * cast);
            if (d <= r) {
                float a = asin(d / r);
                color = layer(color, page, u, p + (r * a - d) * u.dir, 0.72 + 0.28 * cos(a), false);
                color = layer(color, page, u, p + (r * (M_PI_F - a) - d) * u.dir, 0.8 + 0.2 * cos(a), true);
            }
        }
        return color;
    }
    """
}

/// Renders a page peeling from one of its corners. The pose is the corner's travel from its
/// resting place: a distance and an angle above the page edge; the fold is the perpendicular bisector.
@MainActor
final class PageCurlView: MTKView {
    struct Origin {
        let top: Bool
        let left: Bool
    }

    struct Pose {
        var distance: CGFloat
        var angle: CGFloat
    }

    private struct Uniforms {
        var size: SIMD2<Float>
        var fold: SIMD2<Float>
        var dir: SIMD2<Float>
        var radius: Float
        var scale: Float
    }

    private static let radius: CGFloat = 48
    private static let restingAngle: CGFloat = .pi * 40 / 180
    private static let liftedAngle: CGFloat = .pi * 58 / 180
    private static let angleRange: ClosedRange<CGFloat> = (.pi * 8 / 180)...(.pi * 82 / 180)

    private let pipeline: PageCurlPipeline
    private let texture: MTLTexture
    private let origin: Origin
    private(set) var pose: Pose
    private var displayLink: CADisplayLink?
    private var animation: (from: Pose, to: Pose, start: CFTimeInterval, duration: TimeInterval, completion: () -> Void)?

    /// Safe off the main thread, so a flap's texture can be made before the turn.
    nonisolated static func texture(for page: CGImage) -> MTLTexture? {
        guard let pipeline = PageCurlPipeline.shared else { return nil }
        return try? MTKTextureLoader(device: pipeline.device).newTexture(cgImage: page, options: [.SRGB: false])
    }

    convenience init?(frame: CGRect, page: CGImage, scale: CGFloat, origin: Origin, lifted: Bool) {
        guard let texture = Self.texture(for: page) else { return nil }
        self.init(frame: frame, texture: texture, scale: scale, origin: origin, lifted: lifted)
    }

    init?(frame: CGRect, texture: MTLTexture, scale: CGFloat, origin: Origin, lifted: Bool) {
        guard let pipeline = PageCurlPipeline.shared else { return nil }
        self.pipeline = pipeline
        self.texture = texture
        self.origin = origin
        pose = Pose(distance: 0, angle: Self.restingAngle)
        super.init(frame: frame, device: pipeline.device)
        pose = scriptedPose(progress: lifted ? 1 : 0)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isPaused = true
        enableSetNeedsDisplay = false
        presentsWithTransaction = true
        contentScaleFactor = scale
        drawableSize = CGSize(width: frame.width * scale, height: frame.height * scale)
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var corner: CGPoint {
        CGPoint(x: origin.left ? bounds.minX : bounds.maxX, y: origin.top ? bounds.minY : bounds.maxY)
    }

    private func travel(_ angle: CGFloat) -> CGVector {
        CGVector(dx: origin.left ? cos(angle) : -cos(angle), dy: origin.top ? sin(angle) : -sin(angle))
    }

    private func reach(_ angle: CGFloat) -> CGFloat {
        let direction = travel(angle)
        let corners = [CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.minX, y: bounds.maxY),
                       CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.maxY)]
        let far = corners.map { ($0.x - corner.x) * direction.dx + ($0.y - corner.y) * direction.dy }.max() ?? 0
        return 2 * (far + Self.radius + 2)
    }

    private func scriptedPose(progress: CGFloat) -> Pose {
        let angle = Self.restingAngle + (Self.liftedAngle - Self.restingAngle) * progress
        return Pose(distance: reach(angle) * progress, angle: angle)
    }

    var progress: CGFloat { min(1, max(0, pose.distance / reach(pose.angle))) }

    func setProgress(_ progress: CGFloat) {
        stopAnimating()
        pose = scriptedPose(progress: min(1, max(0, progress)))
        render()
    }

    func track(translation: CGPoint) {
        stopAnimating()
        let dx = min(0, translation.x)
        let dy = origin.top ? max(0, translation.y) : min(0, translation.y)
        let distance = hypot(dx, dy)
        let angle = distance < 1 ? Self.restingAngle : atan2(abs(dy), -dx)
        pose = Pose(distance: distance, angle: min(Self.angleRange.upperBound, max(Self.angleRange.lowerBound, angle)))
        render()
    }

    func animate(toProgress target: CGFloat, duration: TimeInterval, completion: @escaping () -> Void) {
        stopAnimating()
        animation = (pose, scriptedPose(progress: target), CACurrentMediaTime(), max(0.01, duration), completion)
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stopAnimating() {
        displayLink?.invalidate()
        displayLink = nil
        animation = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let animation else { return stopAnimating() }
        let linear = min(1, (CACurrentMediaTime() - animation.start) / animation.duration)
        let t = CGFloat(Motion.pageCurlEasing.value(at: linear))
        pose = Pose(
            distance: animation.from.distance + (animation.to.distance - animation.from.distance) * t,
            angle: animation.from.angle + (animation.to.angle - animation.from.angle) * t)
        render()
        if linear >= 1 {
            stopAnimating()
            animation.completion()
        }
    }

    func render() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        draw()
    }

    override func draw(_ rect: CGRect) {
        guard let drawable = currentDrawable, let pass = currentRenderPassDescriptor,
              let buffer = pipeline.queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let direction = travel(pose.angle)
        let fold = CGPoint(x: corner.x + direction.dx * pose.distance / 2, y: corner.y + direction.dy * pose.distance / 2)
        var uniforms = Uniforms(
            size: SIMD2(Float(bounds.width), Float(bounds.height)),
            fold: SIMD2(Float(fold.x), Float(fold.y)),
            dir: SIMD2(Float(-direction.dx), Float(-direction.dy)),
            radius: Float(Self.radius),
            scale: Float(contentScaleFactor))
        encoder.setRenderPipelineState(pipeline.state)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
    }
}
