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
        // Nothing moves in a picture.
        let host = NSHostingView(rootView: v.environment(\.forceReduceMotion, true))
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
    for f in features where !f.isHidden || f.settingsSection != nil {
        write(RootView(screen: f.name).environmentObject(store), f.title, NSSize(width: 1180, height: 780))
        write(RootView(screen: f.name).environmentObject(store), "\(f.title) dark", NSSize(width: 1180, height: 780), dark: true)
    }
    for f in features { f.snapshots(store, shot) }
    if only == nil || only?.name == "Overview" {
        write(onPaper(ActionBar(shrunk: true).padding(), store), "Action bar small", NSSize(width: 300, height: 90))
        let sizes = HStack(spacing: 24) { ForEach([16, 28, 32, 64, 92, 412], id: \.self) { Mark(size: $0) } }.padding(24)
        write(onPaper(sizes, store), "Mark sizes", NSSize(width: 900, height: 470))    }
    if only == nil || only?.name == "Overview" {
        // Overview as the accessibility settings show it. macOS may not enlarge text for dynamic type.
        for dark in [false, true] {
            func picture(_ title: String, _ v: some View) {
                write(v.environmentObject(store), title + (dark ? " dark" : ""), NSSize(width: 1180, height: 780), dark: dark)
            }
            let overview = RootView(screen: "Overview")
            picture("Overview reduce transparency", overview.environment(\.forceReduceTransparency, true))
            picture("Overview increase contrast", overview.environment(\.forceIncreaseContrast, true))
            picture("Overview reduce motion", overview.environment(\.forceReduceMotion, true))
            picture("Overview larger text", overview.environment(\.dynamicTypeSize, .accessibility2))
        }
    }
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
    AnyView(v.showsMoney(store).environmentObject(store).environmentObject(Shell()).foregroundStyle(Theme.ink).tint(Theme.leaf)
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
