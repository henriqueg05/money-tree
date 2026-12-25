import BankKit
import BankShared
import Foundation

// The XPC service starts here. `--selftest` runs the checks instead.

/// One for each connection. It holds nothing but the work running for that connection.
final class Helper: NSObject, BankHelperProtocol, @unchecked Sendable {
    private let service = BankService()
    private let lock = NSLock()
    private var running: [Task<Void, Never>] = []
    private var closed = false

    private func start(_ work: @escaping @Sendable () async -> Void) {
        lock.withLock {
            guard !closed else { return }
            running.append(Task { await work() })
        }
    }

    /// The app went away or locked: what runs for it stops.
    func cancel() {
        lock.withLock {
            closed = true
            for task in running { task.cancel() }
            running = []
        }
    }

    private func answer<T: Codable>(_ record: Data?, _ reply: @escaping (Data) -> Void,
                                    _ work: @escaping @Sendable (BankService, BankRecord?) async -> BankReply<T>) {
        nonisolated(unsafe) let reply = reply
        let service = service
        start {
            var given: BankRecord?
            if let record {
                guard let read = try? JSONDecoder().decode(BankRecord.self, from: record) else {
                    return reply(bankData(BankReply<T>(failure: BankFailure(
                        code: .keychain, message: "What is stored for the bank link cannot be read."))))
                }
                given = read
            }
            reply(bankData(await work(service, given)))
        }
    }

    func status(record: Data?, reply: @escaping (Data) -> Void) {
        answer(record, reply) { await $0.status(record: $1) }
    }

    func setUp(applicationID: String, pem: Data, record: Data?, reply: @escaping (Data) -> Void) {
        answer(record, reply) { await $0.setUp(applicationID: applicationID, pem: pem, record: $1) }
    }

    func beginAuthorization(record: Data?, reply: @escaping (Data) -> Void) {
        answer(record, reply) { await $0.beginAuthorization(record: $1) }
    }

    func finishAuthorization(pastedAddress: String, record: Data?, reply: @escaping (Data) -> Void) {
        answer(record, reply) { await $0.finishAuthorization(pastedAddress: pastedAddress, record: $1) }
    }

    func fetch(longest: Bool, attempt: Date, record: Data?, reply: @escaping (Data) -> Void) {
        answer(record, reply) { await $0.fetch(longest: longest, attempt: attempt, record: $1) }
    }

    func disconnect(record: Data?, reply: @escaping (Data) -> Void) {
        answer(record, reply) { await $0.disconnect(record: $1) }
    }

    func oldItem(reply: @escaping (Data) -> Void) {
        answer(nil, reply) { service, _ in await service.oldItem() }
    }

    func removeOldItem(reply: @escaping (Data) -> Void) {
        answer(nil, reply) { service, _ in await service.removeOldItem() }
    }

    func selfCheck(reply: @escaping (Data) -> Void) {
        answer(nil, reply) { _, _ in BankReply(value: await bankSelfCheck()) }
    }
}

final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let helper = Helper()
        connection.exportedInterface = NSXPCInterface(with: BankHelperProtocol.self)
        connection.exportedObject = helper
        connection.invalidationHandler = { helper.cancel() }
        connection.interruptionHandler = { helper.cancel() }
        connection.resume()
        return true
    }
}

if CommandLine.arguments.contains("--selftest") {
    Task {
        let lines = await bankSelfCheck()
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
