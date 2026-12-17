#if VOLTI_REMOTE
import UIKit

/// Executes remote commands on the main actor and encodes the JSON reply.
@MainActor
final class RemoteRouter {
    typealias Reply = [String: Any]

    private struct CommandError: Error { let message: String }

    private static let settleDelay: Duration = .milliseconds(350)

    private let app: AppModel

    init(app: AppModel) { self.app = app }

    func respond(to line: Data) async -> Data {
        let reply: Reply
        do {
            guard let request = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let command = request["cmd"] as? String
            else { throw CommandError(message: "request must be a JSON object with a \"cmd\" string") }
            DebugLog.write("remote \(command)")
            reply = try await run(command, request)
        } catch let error as CommandError {
            reply = ["ok": false, "error": error.message]
        } catch {
            reply = ["ok": false, "error": "invalid request: \(error.localizedDescription)"]
        }
        let data = try? JSONSerialization.data(withJSONObject: reply)
        return data ?? Data(#"{"ok":false,"error":"unencodable reply"}"#.utf8)
    }

    // MARK: Dispatch

    private func run(_ command: String, _ request: [String: Any]) async throws -> Reply {
        switch command {
        case "screenshot": return try screenshot(scale: request.double("scale") ?? 1)
        case "zoom", "pan": return try await moveViewport(command, request)
        case "tree": return try tree()
        case "tap": return try await tap(request)
        case "doubletap": return try await doubleTap(request)
        case "swipe": return try await swipe(request)
        case "key": return try await key(request)
        case "action": return try await action(request)
        case "state": return try state()
        case "log": return ["ok": true, "lines": DebugLog.recent(request.int("n") ?? 50)]
        default: throw CommandError(message: "unknown command \"\(command)\"")
        }
    }

    private func settle() async { try? await Task.sleep(for: Self.settleDelay) }

    private func keyWindow() throws -> UIWindow {
        guard let window = app.window?.windowScene?.keyWindow ?? app.window else {
            throw CommandError(message: "no window")
        }
        return window
    }

    private func reader() throws -> ReaderModel {
        guard let model = app.tabs.active else { throw CommandError(message: "no score is open") }
        return model
    }

    // MARK: Observation

    private func screenshot(scale: Double) throws -> Reply {
        let window = try keyWindow()
        let format = UIGraphicsImageRendererFormat()
        format.scale = CGFloat(scale)
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let png = image.pngData() else { throw CommandError(message: "PNG encoding failed") }
        return [
            "ok": true, "png": png.base64EncodedString(),
            "size": ["w": window.bounds.width, "h": window.bounds.height], "scale": scale,
            "screenScale": window.screen.scale,
        ]
    }

    private func tree() throws -> Reply {
        let window = try keyWindow()
        let nodes = RemoteAccessibility.nodes(in: window)
        return ["ok": true, "count": nodes.count, "nodes": nodes.map(\.json)]
    }

    private func state() throws -> Reply {
        let window = try keyWindow()
        let orientation = window.windowScene?.interfaceOrientation
        var top = window.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        var reply: Reply = [
            "ok": true,
            "tabCount": app.tabs.tabs.count,
            "supportsMultipleScenes": UIApplication.shared.supportsMultipleScenes,
            "secondaryWindow": app.isSecondaryWindow,
            "windowCount": app.services.windows.all.count,
            "menu": app.shell.menu.map(Self.name(of:)) ?? NSNull(),
            "displayOptions": app.shell.showsDisplayOptions,
            "sheet": app.shell.sheet?.id ?? NSNull(),
            "panel": app.shell.panels.sharing?.id ?? app.shell.panels.panel?.id ?? NSNull(),
            "controlsVisible": app.shell.controlsVisible,
            "idleTimerDisabled": UIApplication.shared.isIdleTimerDisabled,
            "scoreOptions": app.shell.showsScoreOptions,
            "dockedWidth": app.shell.dockedWidth,
            "interface": app.settings.interfaceStyle.rawValue,
            "statusBarHidden": window.windowScene?.statusBarManager?.isStatusBarHidden ?? false,
            "appearance": [
                "screen": window.screen.traitCollection.userInterfaceStyle.rawValue,
                "scene": window.windowScene?.traitCollection.userInterfaceStyle.rawValue ?? 0,
                "window": window.traitCollection.userInterfaceStyle.rawValue,
                "controller": top?.traitCollection.userInterfaceStyle.rawValue ?? 0,
                "preferredStatus": top?.preferredStatusBarStyle.rawValue ?? -1,
                "status": window.windowScene?.statusBarManager?.statusBarStyle.rawValue ?? -1,
            ],
            "orientation": orientation.map(Self.name(of:)) ?? "unknown",
            "window": ["w": window.bounds.width, "h": window.bounds.height],
            "libraryCount": app.library.scores.count,
        ]
        if let model = app.tabs.active {
            reply["score"] = model.title
            reply["page"] = model.currentPage + 1
            reply["pageCount"] = model.pageCount
            reply["halfStep"] = model.isHalfStep
            if let canvas = model.remoteCanvas() {
                reply["viewport"] = [
                    "scale": canvas.zoomScale, "maxScale": canvas.maximumZoomScale,
                    "x": canvas.contentOffset.x, "y": canvas.contentOffset.y,
                    "maxX": canvas.maxOffsetX, "maxY": canvas.maxOffsetY,
                    "pinchEnabled": canvas.pinchGestureRecognizer?.isEnabled == true,
                    "panEnabled": canvas.panGestureRecognizer.isEnabled
                ] as Reply
            }
        } else {
            reply["score"] = NSNull()
        }
        return reply
    }

    // MARK: Interaction

    private func moveViewport(_ command: String, _ request: Reply) async throws -> Reply {
        guard let canvas = try reader().remoteCanvas(), !canvas.isEditingAnnotations else {
            throw CommandError(message: "reader canvas unavailable or editing")
        }
        if command == "zoom" {
            guard let scale = request.double("scale"),
                  (canvas.minimumZoomScale...canvas.maximumZoomScale).contains(scale) else {
                throw CommandError(message: "scale must be within the reader zoom range")
            }
            canvas.setZoomScale(scale, animated: false)
        } else {
            guard let x = request.double("x"), let y = request.double("y") else {
                throw CommandError(message: "pan needs x and y offsets")
            }
            canvas.panTo(CGPoint(x: x, y: y))
            canvas.onScrollSettled?(canvas)
        }
        await settle()
        return try state()
    }

    private func tap(_ request: [String: Any]) async throws -> Reply {
        let window = try keyWindow()
        let label = request["label"] as? String
        let identifier = request["identifier"] as? String
        defer { DebugLog.write("remote tap handled") }
        if label != nil || identifier != nil {
            let matches = RemoteAccessibility.nodes(in: window, label: label, identifier: identifier)
            guard let node = matches.first(where: \.isInteractive) ?? matches.first else {
                throw CommandError(message: "no element with label=\(label ?? "-") identifier=\(identifier ?? "-")")
            }
            let how = try activate(node, in: window)
            await settle()
            return ["ok": true, "via": how, "matches": matches.count, "element": node.json]
        }
        guard let x = request.double("x"), let y = request.double("y") else {
            throw CommandError(message: "tap needs label, identifier, or x and y")
        }
        let point = CGPoint(x: x, y: y)
        if let node = RemoteAccessibility.node(at: point, in: window) {
            let how = try activate(node, in: window)
            await settle()
            return ["ok": true, "via": how, "element": node.json]
        }
        let model = try reader()
        model.tap(point.x / max(1, window.bounds.width))
        await settle()
        return ["ok": true, "via": "reader-zone"]
    }

    /// Returns the mechanism that handled the tap.
    private func activate(_ node: AccessibilityNode, in window: UIWindow) throws -> String {
        if node.object.accessibilityActivate() { return "accessibilityActivate" }
        if let control = node.object as? UIControl {
            control.sendActions(for: .touchUpInside)
            return "touchUpInside"
        }
        let center = CGPoint(x: node.frame.midX, y: node.frame.midY)
        if let target = window.hitTest(center, with: nil) as? UIControl {
            target.sendActions(for: .touchUpInside)
            return "hitTest-touchUpInside"
        }
        throw CommandError(message: "element did not respond to activation")
    }

    private func doubleTap(_ request: [String: Any]) async throws -> Reply {
        let window = try keyWindow()
        let x = request.double("x") ?? window.bounds.midX
        try reader().doubleTap(x / max(1, window.bounds.width))
        await settle()
        return ["ok": true]
    }

    private func swipe(_ request: [String: Any]) async throws -> Reply {
        let direction: TurnDirection
        switch request["direction"] as? String {
        case "left": direction = .next
        case "right": direction = .previous
        default: throw CommandError(message: "swipe direction must be left or right")
        }
        try reader().swipe(direction)
        await settle()
        return ["ok": true]
    }

    private func key(_ request: [String: Any]) async throws -> Reply {
        switch request["name"] as? String {
        case "next": try reader().turn(.next)
        case "prev", "previous": try reader().turn(.previous)
        default: throw CommandError(message: "key name must be next or prev")
        }
        await settle()
        return ["ok": true]
    }

    // MARK: Actions

    private func action(_ request: [String: Any]) async throws -> Reply {
        guard let name = request["name"] as? String else { throw CommandError(message: "action needs a name") }
        let args = request["args"] as? [Any] ?? []
        var detail: Reply = [:]
        switch name {
        case "openMenu": try openMenu(args.first as? String)
        case "dismissMenu": dismissOverlays()
        case "resetUI":
            dismissOverlays()
            app.shell.controlsVisible = true
        case "openScore": detail = try openScore(args.first as? String)
        case "goToPage": try goToPage(args.first)
        case "deleteButton": try deleteButton(titled: args.first as? String)
        case "importForScore": detail = try await importForScore(args.first as? String)
        case "listScores": detail = ["scores": app.library.scoresByTitle.map(\.title)]
        case "setAngle": try setAngle(args.first)
        case "skewSelfTest": detail = try await skewSelfTest(args.first as? NSNumber)
        case "addTestImageLayer": detail = try addTestImageLayer()
        case "exportPDF", "exportPlainPDF":
            let title = args.map { "\($0)" }.joined(separator: " ")
            let score = try score(matching: title)
            let copy = try await app.store.exportPDF([score], named: score.title, annotated: name == "exportPDF")
            detail = ["path": copy.url.path, "annotationCount": copy.annotationCount]
        default: throw CommandError(message: "unknown action \"\(name)\"")
        }
        await settle()
        return ["ok": true].merging(detail) { $1 }
    }

    /// Imports a `.4sb` already in Documents; accepts `path=<filename>` or a bare filename.
    private func importForScore(_ argument: String?) async throws -> Reply {
        guard var name = argument else { throw CommandError(message: "importForScore needs path=<filename in Documents>") }
        if name.hasPrefix("path=") { name.removeFirst("path=".count) }
        let file = app.store.documentsURL.appendingPathComponent((name as NSString).lastPathComponent)
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw CommandError(message: "no file \"\(name)\" in Documents")
        }
        guard app.services.libraryAccess.beginImport() else { throw CocoaError(.fileWriteFileExists) }
        defer { app.services.libraryAccess.endImport() }
        let importer = ForScoreImporter(store: app.store, collections: app.collections)
        let summary = try await importer.importBackup(at: file) { done, total in
            if done % 25 == 0 || done == total { DebugLog.write("importForScore \(done)/\(total)") }
        }
        let encoded = try JSONEncoder().encode(summary)
        let json = try JSONSerialization.jsonObject(with: encoded)
        return ["summary": json, "text": summary.text]
    }

    private func score(matching title: String) throws -> Score {
        let scores = app.library.scoresByTitle
        guard let match = scores.first(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame })
            ?? scores.first(where: { $0.title.localizedCaseInsensitiveContains(title) })
        else { throw CommandError(message: "no score matching \"\(title)\"") }
        return match
    }

    private func openMenu(_ name: String?) throws {
        let shell = app.shell
        switch name {
        case "scores": shell.present(.scores)
        case "bookmarks": shell.present(.bookmarks)
        case "setlists": shell.present(.setlists)
        case "services": shell.dismissMenu(); shell.panels.panel = .services
        case "search": shell.present(.search)
        case "metronome": shell.present(.audio)
        case "pitch": app.showUtility(.pitch)
        case "tools": shell.present(.tools)
        case "displayOptions": shell.showsDisplayOptions = true
        default:
            throw CommandError(
                message: "openMenu needs one of scores|bookmarks|setlists|services|search|metronome|pitch|tools|displayOptions")
        }
    }

    private func dismissOverlays() {
        app.shell.dismissForReading(keepingDock: false)
        app.shell.showsDisplayOptions = false
        app.shell.sheet = nil
        app.shell.panels.sharing = nil
        app.shell.panels.panel = nil
    }

    private func openScore(_ title: String?) throws -> Reply {
        guard let title else { throw CommandError(message: "openScore needs a title") }
        let match = try score(matching: title)
        app.open(match)
        return ["opened": match.title]
    }

    /// Pages are 1-based, matching the "p. N of M" shown in the title bar.
    /// Deletes the first page button whose action title matches, for removing a test button the pointer cannot reach.
    private func deleteButton(titled title: String?) throws {
        let reader = try reader()
        guard let button = reader.buttons.first(where: { $0.action.title == title }) else { throw CommandError(message: "no such button") }
        reader.deleteButton(button)
    }

    private func goToPage(_ argument: Any?) throws {
        guard let page = (argument as? NSNumber)?.intValue else { throw CommandError(message: "goToPage needs a number") }
        try reader().jump(page - 1)
    }

    /// A page layer holding a page-sized PNG of diagonal lines, as a forScore import would create.
    private func setAngle(_ argument: Any?) throws {
        let reader = try reader()
        let degrees = Double("\(argument ?? 0)") ?? 0
        var adjustments = reader.adjustments
        adjustments.angles[reader.physicalPage] = degrees == 0 ? nil : degrees
        guard reader.commit(.crop(from: reader.adjustments, to: adjustments)) else {
            throw CommandError(message: "Crop save failed")
        }
    }

    /// Turns the current page by the given degrees and reports the correction the detector finds.
    private func skewSelfTest(_ degrees: NSNumber?) async throws -> Reply {
        let reader = try reader()
        guard let renderer = reader.renderer, let image = await renderer.image(index: reader.currentPage, pixelSize: CGSize(width: 1500, height: 1500 / renderer.aspect(of: reader.currentPage))) else {
            throw CommandError(message: "no page image")
        }
        let applied = degrees?.doubleValue ?? 2
        return ["applied": applied, "correction": SkewDetector.correction(for: image.turned(degrees: applied)) ?? 0]
    }

    private func addTestImageLayer() throws -> Reply {
        let reader = try reader()
        guard let annotations = reader.annotations, let renderer = reader.renderer else {
            throw CommandError(message: "the score has not finished loading")
        }
        let page = annotations.isEditing ? annotations.editingPage : reader.physicalPage
        let size = CGSize(width: 2700, height: (2700 / renderer.pageAspect(of: page)).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            let cg = context.cgContext
            cg.setLineCap(.round)
            for (colour, spacing, slope) in [(UIColor.systemRed, 300.0, 1.0), (UIColor.systemBlue, 450.0, -1.0)] {
                cg.setStrokeColor(colour.cgColor)
                cg.setLineWidth(16)
                var x = -size.height
                while x < size.width + size.height {
                    cg.move(to: CGPoint(x: x, y: slope > 0 ? 0 : size.height))
                    cg.addLine(to: CGPoint(x: x + size.height, y: slope > 0 ? size.height : 0))
                    x += spacing
                }
                cg.strokePath()
            }
        }
        guard let layer = annotations.addImageLayer(page: page, png: png) else {
            throw CommandError(message: "could not create the layer")
        }
        if annotations.isEditing { annotations.select(layer) }
        return ["layer": layer.name, "page": page + 1, "pixels": [Int(size.width), Int(size.height)]]
    }

    // MARK: Naming

    private static func name(of menu: ToolbarMenu) -> String {
        switch menu {
        case .scores: "scores"
        case .bookmarks: "bookmarks"
        case .setlists: "setlists"
        case .search: "search"
        case .audio: "metronome"
        case .tools: "tools"
        }
    }

    private static func name(of orientation: UIInterfaceOrientation) -> String {
        switch orientation {
        case .portrait: "portrait"
        case .portraitUpsideDown: "portraitUpsideDown"
        case .landscapeLeft: "landscapeLeft"
        case .landscapeRight: "landscapeRight"
        default: "unknown"
        }
    }
}

private extension Dictionary where Key == String, Value == Any {
    func double(_ key: String) -> Double? { (self[key] as? NSNumber)?.doubleValue }
    func int(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
}

@MainActor
enum RemoteControl {
    private static var server: RemoteServer?

    static func start(windows: WindowSessions<AppModel>) {
        guard server == nil else { return }
        let server = RemoteServer { line in
            guard let app = await windows.focused else {
                return Data(#"{"ok":false,"error":"No focused window"}"#.utf8)
            }
            return await RemoteRouter(app: app).respond(to: line)
        }
        server.start()
        self.server = server
        DebugLog.write("remote control listening on 7878")
    }
}
#endif
