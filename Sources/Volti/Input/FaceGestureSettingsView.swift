import SwiftUI

/// Settings ▸ Face Gestures page; keeps the camera running while visible so the indicator is live.
struct FaceGestureSettingsView: View {
    @Environment(FaceGestureEngine.self) private var engine

    var body: some View {
        SettingsScroll {
            if !FaceGestureEngine.isSupported {
                SettingsGroup { SettingsTextRow(text: "This iPad has no TrueDepth camera.") }
            }
            SettingsGroup {
                SettingsPickerRow(
                    title: "Mode",
                    options: [FaceGestureMode.mouth, .headTurn, .wink].map { ($0, $0.title) },
                    selection: Binding(get: { engine.settings.mode }, set: engine.selectMode))
            }
            .padding(.top, 8)
            VStack(spacing: 10) {
                SettingsGroup(header: "Calibration") {
                    SettingsButtonRow(title: calibrationTitle) { engine.startCalibration() }
                        .disabled(engine.calibrationProgress != nil)
                    SettingsSliderRow(title: "Sensitivity (left)", value: sensitivity(.left))
                    SettingsSliderRow(title: "Sensitivity (right)", value: sensitivity(.right))
                    SettingsToggleRow(title: "Backward navigation", isOn: binding(\.backwardNavigation))
                    SettingsToggleRow(title: "Invert", isOn: binding(\.swapDirections))
                }
                DetectionIndicator(
                    leftLevel: isMirrored ? engine.rightLevel : engine.leftLevel,
                    rightLevel: isMirrored ? engine.leftLevel : engine.rightLevel,
                    trigger: isMirrored ? engine.lastTrigger?.opposite : engine.lastTrigger,
                    progress: engine.calibrationProgress)
                    .padding(.bottom, 6)
            }
            if let error = engine.lastError {
                SettingsGroup { SettingsTextRow(text: error) }
            }
            SettingsGroup(header: "About") {
                HStack(spacing: 10) {
                    Text("Tap these icons in the main view to toggle face gestures:")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.panel.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "circle.grid.3x3.circle").font(.system(size: 17))
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    Image(systemName: "face.smiling").font(.system(size: 22))
                }
                .foregroundStyle(Theme.settingsTint.general)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .onAppear { engine.setPreviewing(true) }
        .onDisappear { engine.setPreviewing(false) }
    }

    /// Like a selfie camera: the dot on the screen's right follows your left, the side that turns forward.
    private var isMirrored: Bool { !engine.settings.swapDirections }

    private var calibrationTitle: String {
        guard let progress = engine.calibrationProgress else { return "Calibrate\u{2026}" }
        return "Hold still\u{2026} \(Int(progress * 100))%"
    }

    private func binding(_ keyPath: WritableKeyPath<FaceGestureSettings, Bool>) -> Binding<Bool> {
        Binding(get: { engine.settings[keyPath: keyPath] }, set: { value in engine.update { $0[keyPath: keyPath] = value } })
    }

    private func sensitivity(_ side: FaceSide) -> Binding<Double> {
        Binding(
            get: { engine.settings.sensitivity(for: engine.settings.mode, side: side) },
            set: { value in
                engine.update { settings in
                    if side == .left {
                        settings.leftSensitivities[settings.mode] = value
                    } else {
                        settings.rightSensitivities[settings.mode] = value
                    }
                }
            })
    }
}

/// Outline circles at each end light when that side triggers; the centre pair follows the live signal.
private struct DetectionIndicator: View {
    let leftLevel: Double
    let rightLevel: Double
    let trigger: FaceSide?
    let progress: Double?

    private static let dotSize: CGFloat = 20
    private static let restOffset = dotSize / 2
    private var idleColor: Color { Theme.panel.ink.opacity(0.10) }

    var body: some View {
        GeometryReader { proxy in
            // At rest the dots touch. At full deflection each dot fills its end ring.
            let travel = max(0, proxy.size.width / 2 - Self.dotSize)
            ZStack {
                HStack {
                    endCircle(lit: trigger == .left)
                    Spacer()
                    endCircle(lit: trigger == .right)
                }
                dot(offset: -outward(leftLevel, travel: travel) - Self.restOffset)
                dot(offset: outward(rightLevel, travel: travel) + Self.restOffset)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .opacity(progress == nil ? 1 : 0.4)
        }
        .frame(height: Self.dotSize)
        .accessibilityElement()
        .accessibilityLabel(trigger.map { $0 == .left ? "Left gesture detected" : "Right gesture detected" } ?? "Face gesture level")
        .accessibilityIdentifier("settings.faceIndicator")
    }

    private func outward(_ level: Double, travel: CGFloat) -> CGFloat {
        CGFloat(min(1, max(0, level))) * travel
    }

    private func dot(offset: CGFloat) -> some View {
        Circle()
            .fill(idleColor)
            .frame(width: Self.dotSize, height: Self.dotSize)
            .offset(x: offset)
            .animation(Motion.faceTracking, value: offset)
    }

    private func endCircle(lit: Bool) -> some View {
        Circle()
            .strokeBorder(idleColor, lineWidth: 2)
            .background(Circle().fill(lit ? Theme.settingsTint.general : Color.clear))
            .frame(width: Self.dotSize, height: Self.dotSize)
            .animation(Motion.faceIndicator, value: lit)
    }
}
