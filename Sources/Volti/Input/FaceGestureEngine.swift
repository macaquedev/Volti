import ARKit
import Observation

@MainActor
@Observable
final class FaceGestureEngine {
    static let calibrationDuration: TimeInterval = 2
    private static let defaultsKey = "faceGestureSettings"

    nonisolated static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    private(set) var settings: FaceGestureSettings
    private(set) var leftLevel = 0.0
    private(set) var rightLevel = 0.0
    private(set) var calibrationProgress: Double?
    private(set) var lastError: String?
    private(set) var lastTrigger: FaceSide?

    @ObservationIgnored var onTurn: (TurnDirection) -> Void = { _ in }
    @ObservationIgnored private var detector = GestureDetector()
    @ObservationIgnored private let session = ARSession()
    @ObservationIgnored private let sessionDelegate = FaceSessionDelegate()
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "volti.face-session")
    @ObservationIgnored private var isReaderVisible = false
    @ObservationIgnored private var isPreviewing = false
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var calibrationStart: TimeInterval?
    @ObservationIgnored private var calibrationSums: [FaceGestureMode: (sum: Double, count: Int)] = [:]

    init() {
        settings = UserDefaults.standard.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode(FaceGestureSettings.self, from: $0) } ?? FaceGestureSettings()
        detector.settings = settings
        session.delegateQueue = sessionQueue
        session.delegate = sessionDelegate
        sessionDelegate.onSample = { [weak self] sample, time in
            Task { @MainActor in self?.handle(sample, at: time) }
        }
        sessionDelegate.onFailure = { [weak self] message in
            Task { @MainActor in self?.lastError = message }
        }
    }

    // MARK: Settings

    func update(_ change: (inout FaceGestureSettings) -> Void) {
        change(&settings)
        detector.settings = settings
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        refreshSession()
    }

    func selectMode(_ mode: FaceGestureMode) {
        update { $0.mode = mode }
        detector.reset()
    }

    // MARK: Lifecycle

    func setReaderVisible(_ visible: Bool) {
        isReaderVisible = visible
        refreshSession()
    }

    func setPreviewing(_ previewing: Bool) {
        isPreviewing = previewing
        refreshSession()
    }

    private func refreshSession() {
        let shouldRun = Self.isSupported && (isPreviewing || (isReaderVisible && settings.isEnabled))
        guard shouldRun != isRunning else { return }
        isRunning = shouldRun
        if shouldRun {
            lastError = nil
            detector.reset()
            session.run(ARFaceTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
        } else {
            session.pause()
            leftLevel = 0
            rightLevel = 0
            calibrationStart = nil
            calibrationProgress = nil
        }
    }

    // MARK: Calibration

    func startCalibration() {
        calibrationSums = [:]
        calibrationStart = ProcessInfo.processInfo.systemUptime
        calibrationProgress = 0
    }

    private func accumulateCalibration(_ sample: FaceSample, start: TimeInterval, at time: TimeInterval) {
        for mode in FaceGestureMode.allCases {
            let entry = calibrationSums[mode] ?? (0, 0)
            calibrationSums[mode] = (entry.sum + sample.signal(for: mode), entry.count + 1)
        }
        let progress = (time - start) / Self.calibrationDuration
        guard progress >= 1 else {
            calibrationProgress = progress
            return
        }
        let averages = calibrationSums.compactMapValues { $0.count > 0 ? $0.sum / Double($0.count) : nil }
        update { $0.baselines = averages }
        calibrationStart = nil
        calibrationProgress = nil
        detector.reset()
    }

    // MARK: Samples

    private func handle(_ sample: FaceSample, at time: TimeInterval) {
        guard isRunning else { return }
        if let start = calibrationStart {
            accumulateCalibration(sample, start: start, at: time)
            return
        }
        let direction = detector.process(sample, at: time)
        leftLevel = detector.leftLevel
        rightLevel = detector.rightLevel
        guard let direction else { return }
        flashTrigger(detector.level >= 0 ? .right : .left)
        guard direction == .next || settings.backwardNavigation else { return }
        if isReaderVisible, settings.isEnabled, !isPreviewing {
            onTurn(direction)
        }
    }

    private func flashTrigger(_ side: FaceSide) {
        lastTrigger = side
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            if self?.lastTrigger == side { self?.lastTrigger = nil }
        }
    }
}
