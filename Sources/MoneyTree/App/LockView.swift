import MoneyCore
import MoneyUI
import SwiftUI

struct LockView: View {
    @EnvironmentObject var store: Store
    @State private var recovery = ""
    @State private var restoring = false
    var body: some View {
        VStack(spacing: 18) {
            Mark(size: 92)
            Text("Money Tree").font(.system(size: 30, weight: .semibold, design: .serif))
            if store.phase == .needsRecovery {
                Text("Your data is here, but this Mac cannot open its key.").quiet()
                SecureField("Recovery key", text: $recovery).textFieldStyle(.roundedBorder).frame(width: 420)
                Button("Open with recovery key") { store.recover(recovery) }.buttonStyle(.borderedProminent)
                // A prompt that failed for a passing reason must not leave the recovery key as the only way on.
                Button("Try again without it") { store.unlock() }.buttonStyle(.link)
                Button("Restore from a copy") { restoring = true }.buttonStyle(.link)
            } else if store.phase == .damaged {
                if let date = store.backupDate {
                    Text("The data file cannot be opened.").foregroundStyle(Theme.clay)
                    Text("A backup saved on \(date.formatted(date: .long, time: .shortened)) can be opened.").quiet()
                    Button("Restore backup") { store.restore() }.buttonStyle(.borderedProminent).controlSize(.large)
                    Text("Changes made after that are not in it. The damaged file is kept.").quiet()
                } else {
                    Text("Neither the data file nor its backup can be opened.").foregroundStyle(Theme.clay)
                    Text("Nothing was changed.").quiet()
                }
                Button("Restore from a copy") { restoring = true }.buttonStyle(.link)
            } else {
                Text("Your numbers stay on this Mac.").quiet()
                Button { store.unlock() } label: {
                    Text("Unlock").font(.headline).foregroundStyle(Theme.leaf)
                        .padding(.horizontal, 28).padding(.vertical, 8).contentShape(Capsule())
                }
                .buttonStyle(.plain).floating(in: Capsule()).keyboardShortcut(.defaultAction)
                Button("Look around with demo data") { store.openDemo() }.buttonStyle(.link)
                if store.canRestoreOnEmpty { Button("Restore from a copy") { restoring = true }.buttonStyle(.link) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { CanopyLight().ignoresSafeArea() }
        .onChange(of: store.phase) { recovery = "" }
        .onChange(of: store.lockCount) { recovery = ""; restoring = false }
        .sheet(isPresented: $restoring) { RestoreSheet() }
    }
}
