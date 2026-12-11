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
            VStack(spacing: 14) {
                SettingsGroup(header: "Calibration") {
                    SettingsButtonRow(title: calibrationTitle) { engine.startCalibration() }
                        .disabled(engine.calibrationProgress != nil)
                    SettingsSliderRow(title: "Sensitivity (left)", value: sensitivity(.left))
                    SettingsSliderRow(title: "Sensitivity (right)", value: sensitivity(.right))
                    SettingsToggleRow(title: "Backward navigation", isOn: binding(\.backwardNavigation))
                    SettingsToggleRow(title: "Invert", isOn: binding(\.swapDirections))
                }
                DetectionIndicator(level: engine.level, trigger: engine.lastTrigger, progress: engine.calibrationProgress)
                    .padding(.horizontal, 2)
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
                    Image(systemName: "circle.grid.3x3.circle").font(.system(size: 19))
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    Image(systemName: "face.smiling").font(.system(size: 19))
                }
                .foregroundStyle(Theme.panel.quietIcon)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        }
        .onAppear { engine.setPreviewing(true) }
        .onDisappear { engine.setPreviewing(false) }
    }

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
    let level: Double
    let trigger: FaceSide?
    let progress: Double?

    var body: some View {
        GeometryReader { proxy in
            let travel = max(0, proxy.size.width / 2 - 60)
            let offset = CGFloat(max(-1.2, min(1.2, level))) * travel / 1.2
            ZStack {
                HStack {
                    endCircle(lit: trigger == .left)
                    Spacer()
                    endCircle(lit: trigger == .right)
                }
                HStack(spacing: -6) {
                    Circle().fill(Theme.panel.inactiveGlyph).frame(width: 22, height: 22)
                    Circle().fill(Theme.panel.inactiveGlyph).frame(width: 22, height: 22)
                }
                .offset(x: offset)
                .animation(.linear(duration: 0.08), value: offset)
                .opacity(progress == nil ? 1 : 0.4)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: 26)
        .accessibilityElement()
        .accessibilityLabel(trigger.map { $0 == .left ? "Left gesture detected" : "Right gesture detected" } ?? "Face gesture level")
        .accessibilityIdentifier("settings.faceIndicator")
    }

    private func endCircle(lit: Bool) -> some View {
        Circle()
            .strokeBorder(Theme.panel.indicatorOutline, lineWidth: 1.5)
            .background(Circle().fill(lit ? Theme.settingsTint.general : Color.clear))
            .frame(width: 22, height: 22)
            .animation(.easeOut(duration: 0.15), value: lit)
    }
}
