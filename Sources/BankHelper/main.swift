import BankKit
import BankShared
import Foundation

// The XPC service starts here. `--selftest` runs the checks instead.

final class Helper: NSObject, BankHelperProtocol, @unchecked Sendable {
    private let service = BankService()

    private func answer<T: Codable>(_ reply: @escaping (Data) -> Void,
                                    _ work: @escaping @Sendable (BankService) async throws -> T) {
        nonisolated(unsafe) let reply = reply
        let service = service
        Task { reply(await bankReply { try await work(service) }) }
    }

    func status(reply: @escaping (Data) -> Void) {
        answer(reply) { try await $0.status() }
    }

    func setUp(applicationID: String, pem: Data, reply: @escaping (Data) -> Void) {
        answer(reply) { try await $0.setUp(applicationID: applicationID, pem: pem) }
    }

    func beginAuthorization(reply: @escaping (Data) -> Void) {
        answer(reply) { try await $0.beginAuthorization() }
    }

    func finishAuthorization(pastedAddress: String, reply: @escaping (Data) -> Void) {
        answer(reply) { try await $0.finishAuthorization(pastedAddress: pastedAddress) }
    }

    func fetch(longest: Bool, reply: @escaping (Data) -> Void) {
        answer(reply) { try await $0.fetch(longest: longest) }
    }

    func disconnect(reply: @escaping (Data) -> Void) {
        answer(reply) { try await $0.disconnect() }
    }

    func selfCheck(reply: @escaping (Data) -> Void) {
        answer(reply) { _ in await bankSelfCheck() }
    }
}

final class Listener: NSObject, NSXPCListenerDelegate {
    // One object for every connection, so all work waits its turn in one place.
    private let helper = Helper()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: BankHelperProtocol.self)
        connection.exportedObject = helper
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
