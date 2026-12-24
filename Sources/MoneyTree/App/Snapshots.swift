import AppKit
import BankShared
import MoneyCore
import MoneyUI
import SwiftUI

/// MoneyTree --snapshot DIR [Feature] : draws every screen with demo data into PNG files.
/// With a feature, only its screen and its own pictures.
@MainActor func snapshot(_ dir: String, only: (any Feature)? = nil) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    func write(_ v: some View, _ name: String, _ size: NSSize, dark: Bool = false) {
        let host = NSHostingView(rootView: v)
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = host
        w.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        guard let rep = settled(host) else { return }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
    let shot: (AnyView, String, NSSize, Bool) -> Void = { write($0, $1, $2, dark: $3) }
    // A folder that does not exist and Keychain and settings names of this run: the lock screen asks whether data is there.
    let nowhere = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("t.vault")
    defer { TestRun.removeSettings("snapshot") }
    let store = Store(bank: NoBank(), defaults: UserDefaults(suiteName: TestRun.name("snapshot"))!,
                      vault: Vault(url: nowhere, service: TestRun.name("snapshot"), chip: .enclave(userPresence: false)))
    if only == nil {
        write(LockView().environmentObject(store).foregroundStyle(Theme.ink).tint(Theme.leaf), "lock", NSSize(width: 1180, height: 780))
        store.previewDamaged(backup: Date(timeIntervalSinceReferenceDate: 803_000_000))
        for dark in [false, true] {
            write(LockView().environmentObject(store).foregroundStyle(Theme.ink).tint(Theme.leaf), dark ? "Damaged dark" : "Damaged", NSSize(width: 1180, height: 780), dark: dark)
        }
    }
    let features = only.map { [$0] } ?? Features.all
    store.openDemo()
    for f in features where !f.isHidden { write(RootView(screen: f.name).environmentObject(store), f.title, NSSize(width: 1180, height: 780)) }
    for s in ["Overview", "Transactions", "Accounts", "Categories", "Security"] where only == nil || only?.name == s {
        write(RootView(screen: s).environmentObject(store), "\(s) dark", NSSize(width: 1180, height: 780), dark: true)
    }
    for f in features { f.snapshots(store, shot) }
    if only == nil {
        for dark in [false, true] {
            write(Gallery().foregroundStyle(Theme.ink).tint(Theme.leaf), dark ? "Gallery dark" : "Gallery", NSSize(width: 900, height: 1180), dark: dark)
        }
        let icon = ImageRenderer(content: Mark(size: 824).padding(100))
        if let cg = icon.cgImage {
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("icon.png"))
        }
    }
}

/// Draws the view again and again until two pictures in a row are the same, for at most 0.3 s.
@MainActor private func settled(_ host: NSView) -> NSBitmapImageRep? {
    let end = Date.now.addingTimeInterval(0.3)
    var last: NSBitmapImageRep?
    var lastPixels: Data?
    repeat {
        RunLoop.main.run(until: Date.now.addingTimeInterval(0.05))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        let pixels = rep.tiffRepresentation
        if pixels == lastPixels { return rep }
        (last, lastPixels) = (rep, pixels)
    } while Date.now < end
    return last
}

/// A sheet or a piece by itself, on the app's paper.
@MainActor func onPaper(_ v: some View, _ store: Store) -> AnyView {
    AnyView(v.showsMoney(store).environmentObject(store).foregroundStyle(Theme.ink).tint(Theme.leaf)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Theme.paper))
}

/// Stands in for the helper while drawing. The demo never calls it.
private struct NoBank: BankLinking {
    private var no: BankFailure { BankFailure(code: .notSetUp, message: "No bank while drawing.") }
    func status() async throws -> BankStatus { throw no }
    func setUp(applicationID: String, pem: Data) async throws -> BankStatus { throw no }
    func beginAuthorization() async throws -> BankAuthorization { throw no }
    func finishAuthorization(pastedAddress: String) async throws -> BankStatus { throw no }
    func fetch(longest: Bool) async throws -> BankFetch { throw no }
    func disconnect() async throws -> BankDisconnection { throw no }
}
