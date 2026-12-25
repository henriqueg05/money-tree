import Foundation
import SafeWeb

/// Sends one request. The real one talks to Enable Banking, the self-check uses a fake.
typealias BankTransport = SafeTransport
typealias RefusedAddress = SafeWeb.RefusedAddress
typealias SessionTransport = SafeSessionTransport

/// The only address the helper may reach.
enum BankGuard {
    static let host = "api.enablebanking.com"

    static func allows(_ url: URL?) -> Bool { SafeAddress.allows(url, host: host) }
}

extension SafeSessionTransport {
    convenience init() { self.init(host: BankGuard.host) }
}
