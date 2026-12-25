# Security

24 December 2026. Measured against the OWASP MASVS groups. Each line: **what the app does** | how it was checked | what remains.
A quoted name is a line of `--selftest`; `./build.sh` ran them all today with none skipped, the chip ones with keys that do not ask for the owner.
"Code" means read in the code, not tried. "Snapshot" means seen in a drawn screen, not used.
Nobody has yet tried the real Touch ID prompts or the app's unlock, key move and lock steps by hand.

## Storage
- **One file sealed with AES-256-GCM, also its backup** | "nothing readable in the file", "edited file refused" | CSV export is plain text.
- **Files are written whole, then renamed, private to the user** | "key file is private and does not show the key"; code: `SafeFile` | A power cut was only imitated with half-written files.
- **A damaged file is kept and the backup offered** | "damaged file offers the backup", "restore keeps the damaged file" | Changes since the backup are lost.
- **"Save an encrypted copy": one dated file, opened only by the recovery key** | "copy round trip", "copy: wrong key refused", "copy name has the date" | Save and open panels not checked. Copies made before a key change open only with the old recovery key.
- **Restore shows what is inside first and keeps the old file** | "restore keeps the old file, listed with the files set aside"; snapshot | The app's restore steps not tried. With the app open it does not ask for the owner again.
- **A line on Overview when the last copy is over 30 days old** | "a copy is due after 30 days, or when there is none"; snapshot | Saving it is up to the owner.

## Crypto
- **The vault key is sealed (HPKE) to a Secure Enclave key, in `money.key`** | "the chip alone opens the vault afterwards" | Without an enclave the key stays in the Keychain.
- **The Keychain copy goes only after the last 8 characters of the recovery key are typed** | "wrong last 8 characters delete nothing", "moving alone keeps the Keychain key, so it can be postponed" | Until then the Keychain copy remains. Whether this build can delete an item an earlier build made is not checked.
- **A failed move leaves the old way working** | "failure at ... leaves the old way working" (each step) | The move sheet itself not tried.
- **"Change key" re-encrypts, checks, swaps, then removes the old key and old backup** | "change key, chip: the new key opens the vault and its backup, the old one nothing", and its crash and failure lines | Older copies, and set-aside files not deleted, can still be under the old key.
- **The recovery key rebuilds `money.key`** | "recovery key rebuilds the key file", "recovery key works" | It is the vault key itself: anyone with it and a copy can read the data.
- **No new key is made over old data** | "refuses a new key over old data" | A program that can write to the app's folder could plant a vault and key of its own.
- **A new file format, MTV2, authenticates a save counter** | "the counter grows with every save", "edited counter refused" | The previous app cannot read a file saved now.

## Authentication
- **Opening needs Touch ID or the Mac password, enforced by the chip** | code: `KeyFile.wrap` (`.userPresence`), `Store.unlock` | Prompts, cancel codes and whether the chip asks twice not checked. Other software can use `money.key` only with the owner's Touch ID or password, under its own prompt.
- **A refusal stays locked** | "a refused chip stays locked and changes nothing" (imitated) | The real error codes are not checked.
- **Asks again to show the key, change it, export or disconnect the bank** | code: `askAgain`, `beginKeyChange` | Not tried. Not asked to save or restore a copy, or to delete set-aside files.
- **Locks after 1, 5 or 15 minutes in the background** | "lock delay is 1, 5 or 15 minutes"; code: `Store.lockIfIdle` | Only the delay rule is tested.
- **Locks on lid close, sleep, screen sleep and user switch** | "locks when the lid closes, once"; code: `Store.init` | Lid detection in the sandbox and with an external display not checked.
- **Locking drops the data and key and closes sheets** | code: `Store.lock` | Sheets closing not checked. Memory is not wiped.

## Network
- **The main app has no network permission** | "the app itself cannot reach the network"; build: `check-entitlements.sh` | The bank and price helpers do have it.
- **The bank helper reaches only `api.enablebanking.com` over https** | "helper: the helper refuses example.com", "helper: http is refused", "helper: other and look-alike hosts are refused" | Enforced by its own code, not by macOS. No certificate pinning.
- **No redirects, cache or cookies** | "helper: every redirect is refused", "helper: the session keeps no cache, cookies or passwords" | No connection to Enable Banking has been made.
- **A bank approval is tied to one `state`** | "helper: a wrong or missing state is refused", "helper: a state works only once" | The real login page has not been used.
- **The price helper reaches only `eodhd.com` over https, with no redirects, cache, cookies, files, Keychain item or logs** | self-test in `./check.sh Investments`; build: `check-app.sh`, `check-entitlements.sh` | Enforced by its own code, not by macOS. No live call has been made with a real key.
- **It gets the EODHD key and one symbol or search text per request, never amounts, units, purchase dates or account names** | code: the request sent to EODHD; self-test in `./check.sh Investments` | EODHD learns which investments are looked up, and the owner's internet address.
- **The EODHD key is kept only in the encrypted vault, and "Stop getting prices" deletes it from the vault and its backup** | self-test in `./check.sh Investments` | Older before-restore or damaged files may still hold it, encrypted.

## Platform
- **App and both helpers are sandboxed with exactly the listed permissions** | build: `check-entitlements.sh` | The app can read and write files the owner picks.
- **"Hide from screen capture", off by default** | "privacy switches start off and the lock at 5 minutes"; code: `Windows` | Not checked on this macOS version, which may ignore it.
- **"Cover amounts while in the background", off by default** | code: `Store.covered`, `Store.money` | Not checked.
- **A copied recovery key is marked secret, stays on this Mac and is cleared after 60 seconds** | "a copied key is marked as a secret and cleared", "something copied later is left alone"; code: `.currentHostOnly` | Timer and Universal Clipboard not checked. A clipboard tool may ignore the mark.
- **No window comes back after quitting** | code: `MoneyApp`, `Windows.shield` | Not checked.

## Code
- **Apple frameworks only** | build: `check-app.sh` (libraries, no packages) | Relies on Apple's updates.
- **The main program holds only the web addresses shown to the owner** | build: `check-app.sh` | The helper's addresses are not checked by it.
- **The bank helper is a separate program that does not link the vault code** | code: `Package.swift` | It accepts every connection made to it (`BankHelper/main.swift`); who can connect is not checked.
- **Exported text starting with `= + - @` cannot run as a formula** | code: `Store.exportCSV` | No test.

## Resilience
- **Hardened runtime on, no `get-task-allow` or unsafe-memory permissions** | build: `check-app.sh` | No developer account: the ad-hoc signature does not prove who built the app.
- **Says when the file is older than one seen before** | "an older copy is noticed, again and again"; snapshot | The counter lives in preferences and is not tamper proof.
- **An interrupted change of key is finished or undone at the next unlock** | "change key, chip: after a crash at swapped it is finished" and its siblings | Crashes were imitated, not real.
- **No checks for debuggers or a changed system** | code | Malware running as the owner can still watch the screen or trick him.

## Privacy
- **No analytics, crash reporting, accounts or server** | build: `check-app.sh`; "the app itself cannot reach the network" | With the bank link, Enable Banking handles the transactions. With prices, EODHD sees which investments you look up and your internet address.
- **Writes nothing to logs, Spotlight or notifications** | code: search of `Sources` | What a macOS crash report would hold is not checked.
- **Long account and card numbers are masked; an IBAN never leaves the helper** | "long numbers are hidden", "helper: account and card numbers are masked", "helper: no reply holds an IBAN or account number" | Names of other people stay in the transaction text.
- **The recovery key is typed into a secure field** | code: `LockView`, `RestoreSheet` | The last 8 characters, typed to confirm, go into a plain field.
