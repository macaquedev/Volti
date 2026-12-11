#if VOLTI_REMOTE
import Foundation
import Network

/// Newline-delimited JSON over loopback TCP. One request line yields one response line.
final class RemoteServer: @unchecked Sendable {
    typealias Handler = @Sendable (Data) async -> Data

    static let port: NWEndpoint.Port = 7878

    private let queue = DispatchQueue(label: "volti.remote")
    private let handler: Handler
    private var listener: NWListener?

    init(handler: @escaping Handler) { self.handler = handler }

    func start() {
        guard listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters, on: Self.port)
            listener.stateUpdateHandler = { state in DebugLog.write("remote listener \(state)") }
            listener.newConnectionHandler = { [handler, queue] connection in
                RemoteConnection(connection: connection, handler: handler).start(on: queue)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            DebugLog.write("remote listener failed: \(error)")
        }
    }
}

private final class RemoteConnection: @unchecked Sendable {
    private static let maximumRequestBytes = 1 << 20

    private let connection: NWConnection
    private let handler: RemoteServer.Handler
    private var buffer = Data()

    init(connection: NWConnection, handler: @escaping RemoteServer.Handler) {
        self.connection = connection
        self.handler = handler
    }

    func start(on queue: DispatchQueue) {
        connection.start(queue: queue)
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [self] data, _, isComplete, error in
            if let data { buffer.append(data) }
            guard error == nil, !isComplete, buffer.count <= Self.maximumRequestBytes else {
                connection.cancel()
                return
            }
            let requests = drainCompleteLines()
            Task {
                for request in requests {
                    let response = await handler(request)
                    await send(response + Data("\n".utf8))
                }
                receive()
            }
        }
    }

    private func drainCompleteLines() -> [Data] {
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if !line.isEmpty { lines.append(Data(line)) }
        }
        return lines
    }

    private func send(_ data: Data) async {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { _ in continuation.resume() })
        }
    }
}
#endif
