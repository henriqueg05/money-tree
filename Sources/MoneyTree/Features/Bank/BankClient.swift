import BankShared
import Foundation

/// What the screens need from the bank link, so that snapshots can use a fake without XPC.
protocol BankLinking: Sendable {
    func status() async throws -> BankStatus
    func setUp(applicationID: String, pem: Data) async throws -> BankStatus
    func beginAuthorization() async throws -> BankAuthorization
    func finishAuthorization(pastedAddress: String) async throws -> BankStatus
    func fetch(longest: Bool) async throws -> BankFetch
    func disconnect() async throws -> BankDisconnection
}

/// Talks to the bank helper over XPC, with one connection for each call.
struct BankClient: BankLinking {
    /// How long to wait for a reply. An update follows many pages, so it gets longer.
    var patience: TimeInterval = 180
    var fetchPatience: TimeInterval = 900

    func status() async throws -> BankStatus {
        try await ask(patience) { $0.status(reply: $1) }
    }

    func setUp(applicationID: String, pem: Data) async throws -> BankStatus {
        try await ask(patience) { $0.setUp(applicationID: applicationID, pem: pem, reply: $1) }
    }

    func beginAuthorization() async throws -> BankAuthorization {
        try await ask(patience) { $0.beginAuthorization(reply: $1) }
    }

    func finishAuthorization(pastedAddress: String) async throws -> BankStatus {
        try await ask(patience) { $0.finishAuthorization(pastedAddress: pastedAddress, reply: $1) }
    }

    func fetch(longest: Bool) async throws -> BankFetch {
        try await ask(fetchPatience) { $0.fetch(longest: longest, reply: $1) }
    }

    func disconnect() async throws -> BankDisconnection {
        try await ask(patience) { $0.disconnect(reply: $1) }
    }

    func selfCheck() async throws -> [BankCheckLine] {
        try await ask(patience) { $0.selfCheck(reply: $1) }
    }

    private static func silent(_ why: String) -> BankFailure {
        BankFailure(code: .badResponse, message: "The bank helper did not answer (\(why)).")
    }

    private func ask<T: Codable & Sendable>(_ timeout: TimeInterval,
                                            _ send: (BankHelperProtocol, @escaping (Data) -> Void) -> Void) async throws -> T {
        let connection = NSXPCConnection(serviceName: BankNames.service)
        connection.remoteObjectInterface = NSXPCInterface(with: BankHelperProtocol.self)
        defer { connection.invalidate() }
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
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
        guard let reply = try? JSONDecoder().decode(BankReply<T>.self, from: data) else {
            throw Self.silent("unreadable reply")
        }
        if let failure = reply.failure { throw failure }
        guard let value = reply.value else { throw Self.silent("empty reply") }
        return value
    }
}

/// Resumes a continuation once, whichever of the reply, an error or the timeout comes first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?

    init(_ continuation: CheckedContinuation<Data, Error>) { self.continuation = continuation }

    func finish(_ result: Result<Data, Error>) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }
}
