import CryptoKit
import MoneyCore
import MoneyUI
import SwiftUI

/// Moving and changing the key, the privacy switches, the encrypted copy and restoring one, with invented data.
@MainActor func securitySnapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
    store.openDemo()
    // Moving the key, with an invented one, and the warning about an older copy.
    let invented = Vault.text(for: SymmetricKey(data: Data((0..<32).map { UInt8($0 * 7 + 3) })))
    store.olderCopy = true
    for dark in [false, true] {
        let suffix = dark ? " dark" : ""
        shot(AnyView(KeyMoveSheet(recoveryKey: invented).environmentObject(store).foregroundStyle(Theme.ink).tint(Theme.leaf)),
             "Key move" + suffix, NSSize(width: 560, height: 470), dark)
        shot(AnyView(RootView(screen: "Overview").environmentObject(store)), "Older copy" + suffix, NSSize(width: 1180, height: 780), dark)
    }
    store.olderCopy = false
    // Changing the key: asked, done with a damaged copy left, and failed.
    let copy = DamagedCopy(url: URL(fileURLWithPath: "/invented/money.vault.damaged-20261201-101500"),
                           date: Date(timeIntervalSinceReferenceDate: 803_000_000))
    for dark in [false, true] {
        for (name, step, height) in [("Change key", KeyChangeStep.confirm(invented), 480.0),
                                     ("Change key done", .changed(clean: false), 400),
                                     ("Change key failed", .failed("The file could not be written to the disk."), 240)] {
            shot(AnyView(ChangeKeySheet(step: step, copies: [copy]).foregroundStyle(Theme.ink).tint(Theme.leaf)),
                 name + (dark ? " dark" : ""), NSSize(width: 560, height: height), dark)
        }
    }
    let date = Date(timeIntervalSinceReferenceDate: 803_000_000)
    for dark in [false, true] {
        let suffix = dark ? " dark" : ""
        shot(onPaper(RootView(screen: "Security"), store), "Security full" + suffix, NSSize(width: 1180, height: 1300), dark)
        shot(onPaper(RestoreSheet(), store), "Restore choose" + suffix, NSSize(width: 560, height: 300), dark)
        shot(onPaper(RestoreSheet(fileName: CopyFile.name(date), inside: Demo.make(now: date)), store),
             "Restore inside" + suffix, NSSize(width: 560, height: 340), dark)
        shot(onPaper(CopyDueLine(lastCopy: nil).padding(26), store), "Copy due" + suffix, NSSize(width: 620, height: 90), dark)
    }
}
