import BankShared
import Foundation

/// What the app asks of the bank helper.
enum BankRequest: Sendable, HiddenWhenPrinted {
    case status
    case setUp(applicationID: String, pem: Data)
    case beginAuthorization
    case finishAuthorization(pastedAddress: String)
    /// `attempt` is the time already counted in the record.
    case fetch(longest: Bool, attempt: Date)
    case disconnect
    case oldItem
    case removeOldItem
}

/// The bank link, so that snapshots and checks can use a fake without XPC.
protocol BankLinking: Sendable {
    func send<T: Codable & Sendable>(_ request: BankRequest, record: BankRecord?) async throws -> BankReply<T>
}

extension BankLinking {
    /// For stand-ins that link no bank.
    func send<T: Codable & Sendable>(_ request: BankRequest, record: BankRecord?) async throws -> BankReply<T> {
        throw BankFailure(code: .badResponse, message: "There is no bank link here.")
    }
}

/// Talks to the bank helper over XPC, with one connection for each call.
struct BankClient: BankLinking {
    /// How long to wait for a reply. An update follows many pages, so it gets longer.
    var patience: TimeInterval = 180
    var fetchPatience: TimeInterval = 900

    func send<T: Codable & Sendable>(_ request: BankRequest, record: BankRecord?) async throws -> BankReply<T> {
        let record = try record.map { try JSONEncoder().encode($0) }
        var timeout = patience
        if case .fetch = request { timeout = fetchPatience }
        return try await ask(timeout) { helper, reply in
            switch request {
            case .status: helper.status(record: record, reply: reply)
            case .setUp(let id, let pem): helper.setUp(applicationID: id, pem: pem, record: record, reply: reply)
            case .beginAuthorization: helper.beginAuthorization(record: record, reply: reply)
            case .finishAuthorization(let address):
                helper.finishAuthorization(pastedAddress: address, record: record, reply: reply)
            case .fetch(let longest, let attempt):
                helper.fetch(longest: longest, attempt: attempt, record: record, reply: reply)
            case .disconnect: helper.disconnect(record: record, reply: reply)
            case .oldItem: helper.oldItem(reply: reply)
            case .removeOldItem: helper.removeOldItem(reply: reply)
            }
        }
    }

    func selfCheck() async throws -> [BankCheckLine] {
        let reply: BankReply<[BankCheckLine]> = try await ask(patience) { $0.selfCheck(reply: $1) }
        if let failure = reply.failure { throw failure }
        return reply.value ?? []
    }

    private static func silent(_ why: String) -> BankFailure {
        BankFailure(code: .badResponse, message: "The bank helper did not answer (\(why)).")
    }

    /// Cancelling the task closes the connection, which stops the helper's work for it.
    private func ask<T: Codable & Sendable>(_ timeout: TimeInterval,
                                            _ send: (BankHelperProtocol, @escaping (Data) -> Void) -> Void) async throws -> BankReply<T> {
        let connection = NSXPCConnection(serviceName: BankNames.service)
        connection.remoteObjectInterface = NSXPCInterface(with: BankHelperProtocol.self)
        defer { connection.invalidate() }
        nonisolated(unsafe) let line = connection
        let once = Once()
        let data: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard once.wait(continuation) else { return }
                connection.interruptionHandler = { once.finish(.failure(Self.silent("interrupted"))) }
                connection.invalidationHandler = { once.finish(.failure(Self.silent("connection closed"))) }
                connection.resume()
                let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                    once.finish(.failure(Self.silent("XPC error \((error as NSError).code)")))
                }
                guard let helper = proxy as? BankHelperProtocol else {
                    return once.finish(.failure(Self.silent("no connection")))
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    once.finish(.failure(Self.silent("timed out")))
                }
                send(helper) { once.finish(.success($0)) }
            }
        } onCancel: {
            once.finish(.failure(CancellationError()))
            line.invalidate()
        }
        guard let reply = try? JSONDecoder().decode(BankReply<T>.self, from: data) else {
            throw Self.silent("unreadable reply")
        }
        return reply
    }
}

/// Resumes a continuation once, whichever of the reply, an error, the timeout or a cancel comes first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?
    private var finished = false

    /// False when it was over before it began: the continuation is resumed and nothing should be sent.
    func wait(_ waiting: CheckedContinuation<Data, Error>) -> Bool {
        let late = lock.withLock {
            if !finished { continuation = waiting }
            return finished
        }
        if late { waiting.resume(throwing: CancellationError()) }
        return !late
    }

    func finish(_ result: Result<Data, Error>) {
        let waiting = lock.withLock {
            finished = true
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }
}
