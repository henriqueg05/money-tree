import BankShared
import Foundation

// The bank helper's logic. Nothing here writes a file or logs anything.

/// Runs one piece of work and turns the result into the JSON `BankReply` sent over XPC.
public func bankReply<T: Codable>(_ work: () async throws -> T) async -> Data {
    let reply: BankReply<T>
    do {
        reply = BankReply(value: try await work())
    } catch let failure as BankFailure {
        reply = BankReply(failure: failure)
    } catch {
        // Never pass on a system error: it can carry an address.
        reply = BankReply(failure: BankFailure(code: .badResponse, message: "The bank helper could not finish."))
    }
    return (try? JSONEncoder().encode(reply)) ?? Data()
}
