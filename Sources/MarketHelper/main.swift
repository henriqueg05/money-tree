import Foundation
import MarketKit
import MarketShared

// The XPC service starts here. `--selftest` runs the checks instead.

/// One for each connection. It holds nothing but the work running for that connection.
final class Helper: NSObject, MarketHelperProtocol, @unchecked Sendable {
    private let service = MarketService()
    private let lock = NSLock()
    private var running: [Task<Void, Never>] = []
    private var closed = false

    /// The app went away or locked: what runs for it stops.
    func cancel() {
        lock.withLock {
            closed = true
            for task in running { task.cancel() }
            running = []
        }
    }

    private func answer<T: Codable>(_ reply: @escaping (Data) -> Void,
                                    _ work: @escaping @Sendable (MarketService) async -> MarketReply<T>) {
        nonisolated(unsafe) let reply = reply
        let service = service
        lock.withLock {
            guard !closed else { return }
            running.append(Task { reply(marketData(await work(service))) })
        }
    }

    func search(key: String, text: String, reply: @escaping (Data) -> Void) {
        answer(reply) { await $0.search(key: key, text: text) }
    }

    func closes(key: String, symbol: String, reply: @escaping (Data) -> Void) {
        answer(reply) { await $0.closes(key: key, symbol: symbol) }
    }

    func selfCheck(reply: @escaping (Data) -> Void) {
        answer(reply) { _ in MarketReply(value: await marketSelfCheck()) }
    }
}

final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let helper = Helper()
        connection.exportedInterface = NSXPCInterface(with: MarketHelperProtocol.self)
        connection.exportedObject = helper
        connection.invalidationHandler = { helper.cancel() }
        connection.interruptionHandler = { helper.cancel() }
        connection.resume()
        return true
    }
}

if CommandLine.arguments.contains("--selftest") {
    Task {
        let lines = await marketSelfCheck()
        for line in lines { print("\(line.ok ? "ok  " : "FAIL")  \(line.name)") }
        let passed = !lines.isEmpty && lines.allSatisfy(\.ok)
        print(passed ? "ALL PASSED (\(lines.count))" : "FAILED")
        exit(passed ? 0 : 1)
    }
    dispatchMain()
} else {
    let delegate = Listener()
    let listener = NSXPCListener.service()
    listener.delegate = delegate
    listener.resume()
}
