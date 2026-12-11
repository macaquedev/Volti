import SwiftUI

struct FaceGestureSettingsView: View {
    @Environment(FaceGestureEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if !FaceGestureEngine.isSupported {
                Section { Text("This device has no TrueDepth camera.").foregroundStyle(.secondary) }
            }
            Section {
                Toggle("Turn pages with face gestures", isOn: binding(\.isEnabled))
                Picker("Gesture", selection: Binding(get: { engine.settings.mode }, set: engine.selectMode)) {
                    ForEach(FaceGestureMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Swap left and right", isOn: binding(\.swapDirections))
            }
            Section("Sensitivity") {
                Slider(value: sensitivityBinding, in: 0...1)
            }
            Section("Live level") {
                LevelMeter(level: engine.level)
                    .frame(height: 24)
                    .padding(.vertical, 4)
            }
            Section {
                Button(engine.calibrationProgress == nil ? "Calibrate neutral face" : "Hold still") {
                    engine.startCalibration()
                }
                .disabled(engine.calibrationProgress != nil)
                if let progress = engine.calibrationProgress {
                    ProgressView(value: progress)
                }
            } footer: {
                Text("Look at the screen with a relaxed face for two seconds. Gestures trigger when the bar passes the marks, then must return to centre before the next turn.")
            }
            if let error = engine.lastError {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Face gestures")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { engine.setPreviewing(true) }
        .onDisappear { engine.setPreviewing(false) }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<FaceGestureSettings, Bool>) -> Binding<Bool> {
        Binding(get: { engine.settings[keyPath: keyPath] }, set: { value in engine.update { $0[keyPath: keyPath] = value } })
    }

    private var sensitivityBinding: Binding<Double> {
        Binding(
            get: { engine.settings.sensitivity(for: engine.settings.mode) },
            set: { value in engine.update { $0.sensitivities[$0.mode] = value } })
    }
}

private struct LevelMeter: View {
    let level: Double

    var body: some View {
        GeometryReader { proxy in
            let center = proxy.size.width / 2
            let clamped = max(-1.5, min(1.5, level))
            let barWidth = abs(clamped) / 1.5 * center
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Rectangle()
                    .fill(abs(level) >= 1 ? Color.green : Color.accentColor)
                    .frame(width: barWidth)
                    .offset(x: clamped >= 0 ? center : center - barWidth)
                ForEach([-1.0, 1.0], id: \.self) { mark in
                    Rectangle().fill(.primary).frame(width: 2)
                        .offset(x: center + mark / 1.5 * center - 1)
                }
                Rectangle().fill(.secondary).frame(width: 1).offset(x: center)
            }
            .clipShape(Capsule())
        }
    }
}
