import ARKit
import Foundation

final class FaceSessionDelegate: NSObject, ARSessionDelegate, @unchecked Sendable {
    var onSample: (@Sendable (FaceSample, TimeInterval) -> Void)?
    var onFailure: (@Sendable (String) -> Void)?

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard let face = anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first else { return }
        let relativeToCamera = session.currentFrame.map { $0.camera.transform.inverse * face.transform } ?? face.transform
        let shapes = face.blendShapes
        let sample = FaceSample(
            yawDegrees: Double(atan2(relativeToCamera.columns.2.x, relativeToCamera.columns.2.z)) * 180 / .pi,
            blinkLeft: shapes[.eyeBlinkLeft]?.doubleValue ?? 0,
            blinkRight: shapes[.eyeBlinkRight]?.doubleValue ?? 0,
            mouthLeft: shapes[.mouthLeft]?.doubleValue ?? 0,
            mouthRight: shapes[.mouthRight]?.doubleValue ?? 0)
        onSample?(sample, ProcessInfo.processInfo.systemUptime)
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        onFailure?(error.localizedDescription)
    }
}
