import BankShared
import Foundation

// The bank helper's logic. Nothing here writes a file or logs anything.

/// The JSON `BankReply` sent over XPC.
public func bankData<T: Codable>(_ reply: BankReply<T>) -> Data {
    (try? JSONEncoder().encode(reply)) ?? Data()
}
