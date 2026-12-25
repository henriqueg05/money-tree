import Foundation
import MarketShared

/// The price service, so that the checks can use a fake without XPC. A request holds the key and
/// one symbol or search text, and nothing else.
protocol PriceLinking: Sendable {
    func search(key: String, text: String) async -> MarketReply<[MarketMatch]>
    func closes(key: String, symbol: String) async -> MarketReply<[MarketClose]>
}

/// Talks to the market helper over XPC, with one connection for each call.
struct PriceClient: PriceLinking {
    var patience: TimeInterval = 60

    func search(key: String, text: String) async -> MarketReply<[MarketMatch]> {
        await ask { $0.search(key: key, text: text, reply: $1) }
    }

    func closes(key: String, symbol: String) async -> MarketReply<[MarketClose]> {
        await ask { $0.closes(key: key, symbol: symbol, reply: $1) }
    }

    /// The checks and the pictures never reach the service.
    private static var isDeveloperRun: Bool {
        CommandLine.arguments.contains("--selftest") || CommandLine.arguments.contains("--snapshot")
    }

    private static var silent: MarketFailure {
        var failure = MarketFailure(.offline)
        failure.message = "The price helper did not answer."
        return failure
    }

    /// Cancelling the task closes the connection.
    private func ask<T: Codable & Sendable>(_ send: (MarketHelperProtocol, @escaping (Data) -> Void) -> Void) async -> MarketReply<T> {
        if Self.isDeveloperRun { return MarketReply(failure: Self.silent) }
        let connection = NSXPCConnection(serviceName: MarketNames.service)
        connection.remoteObjectInterface = NSXPCInterface(with: MarketHelperProtocol.self)
        defer { connection.invalidate() }
        nonisolated(unsafe) let line = connection
        let once = PriceOnce()
        let data: Data? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard once.wait(continuation) else { return }
                connection.interruptionHandler = { once.finish(nil) }
                connection.invalidationHandler = { once.finish(nil) }
                connection.resume()
                let proxy = connection.remoteObjectProxyWithErrorHandler { _ in once.finish(nil) }
                guard let helper = proxy as? MarketHelperProtocol else { return once.finish(nil) }
                DispatchQueue.global().asyncAfter(deadline: .now() + patience) { once.finish(nil) }
                send(helper) { once.finish($0) }
            }
        } onCancel: {
            once.finish(nil)
            line.invalidate()
        }
        guard let data else { return MarketReply(failure: Self.silent) }
        return (try? JSONDecoder().decode(MarketReply<T>.self, from: data)) ?? MarketReply(failure: MarketFailure(.unreadable))
    }
}

/// Resumes a continuation once, whichever of the reply, an error, the timeout or a cancel comes first.
private final class PriceOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data?, Never>?
    private var finished = false

    /// False when it was over before it began: the continuation is resumed and nothing should be sent.
    func wait(_ waiting: CheckedContinuation<Data?, Never>) -> Bool {
        let late = lock.withLock {
            if !finished { continuation = waiting }
            return finished
        }
        if late { waiting.resume(returning: nil) }
        return !late
    }

    func finish(_ data: Data?) {
        let waiting = lock.withLock {
            finished = true
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: data)
    }
}
