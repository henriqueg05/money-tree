import Foundation
import MoneyCore

/// Names for one run of the checks or the pictures, so that two runs at once cannot disturb
/// each other. Only what carries this run's random part is ever removed.
enum TestRun {
    private static let id = UUID().uuidString

    /// A Keychain or settings name.
    static func name(_ what: String) -> String { "pt.henrique.moneytree.\(what).selftest.\(id)" }

    /// Empties settings made under `name(what)` and removes their file.
    static func removeSettings(_ what: String) {
        let suite = name(what)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        CFPreferencesAppSynchronize(suite as CFString)
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: library.appendingPathComponent("Preferences/\(suite).plist"))
    }
}

func categoryID(_ name: String, _ d: VaultData) -> UUID? { d.categories.first { $0.name == name }?.id }

/// MoneyTree --selftest [Feature] : checks the parts where a mistake costs money or data.
/// With a feature, only its own checks.
@MainActor func selfTest(only: (any Feature)? = nil) -> Int32 {
    var failed = 0
    func check(_ name: String, _ ok: Bool) { print(ok ? "ok    \(name)" : "FAIL  \(name)"); if !ok { failed += 1 } }

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    if let only {
        only.checks(in: dir.appendingPathComponent(only.name), check)
    } else {
        vaultChecks(in: dir.appendingPathComponent("vault"), check)
        saveChecks(in: dir.appendingPathComponent("save"), check)
        upgradeChecks(check)
        byIDChecks(check)
        sectionChecks(in: dir.appendingPathComponent("sections"), check)
        for f in Features.all { f.checks(in: dir.appendingPathComponent(f.name), check) }
        networkCheck(check)
    }
    print(failed == 0 ? "ALL PASSED" : "\(failed) FAILED")
    return failed == 0 ? 0 : 1
}

/// Saving a form changes the one thing edited and nothing beside it.
private func byIDChecks(_ check: (String, Bool) -> Void) {
    var list = [Account(name: "A", kind: .current), Account(name: "B", kind: .cash)]
    var changed = list[0]; changed.name = "C"
    list.upsert(changed)
    list.upsert(Account(name: "D", kind: .savings))
    list.remove(id: list[1].id)
    check("saving by id replaces or adds, and removing takes only that one", list.map(\.name) == ["C", "D"])
}

/// With the sandbox on and no network permission, this must fail.
/// A bare `swift build` binary has no sandbox, so there it is only reported.
private func networkCheck(_ check: (String, Bool) -> Void) {
    let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = UInt16(443).bigEndian; inet_pton(AF_INET, "1.1.1.1", &a.sin_addr)
    let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    print("network \(r == 0 ? "OPEN" : "blocked, errno \(errno)")"); close(fd)
    if sandboxed { check("the app itself cannot reach the network", r != 0) }
}
