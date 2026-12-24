# Money Tree

A private money tracker for the Mac, made for Portuguese banks. No account, no server and no analytics: your data is one encrypted file on your own computer, and macOS blocks the app from the internet.

> **Work in progress.** The app runs and is being built in the open. See [Status](#status) for what is finished.

![Overview](docs/overview.png)

Every figure in these pictures is invented.

## What it does

- **Accounts and transactions**, with CSV import that recognises the columns, skips duplicates and shows every row it could not read
- **A balance check** that compares the app with a bank statement and points to the exact row that differs, to the cent
- **Labels that learn**: choose one for a merchant once and later rows follow
- **Subscriptions and bills** found on their own, with price rises flagged
- **Budgets, investments and pending payments**
- **Spending by e-Fatura sector**, to compare with the Portuguese tax portal
- **A tree that is a chart**: each branch is a goal, each filled leaf a sixteenth of it saved, and a coin appears when it is reached

| Goals | Dark mode |
| --- | --- |
| ![Goals](docs/goals.png) | ![Dark mode](docs/overview-dark.png) |

## How it protects data

- The data file is sealed with AES-256-GCM, so a changed file is refused instead of half read
- The key is wrapped by the Mac's Secure Enclave and needs Touch ID or the Mac password
- The app is sandboxed **without** network permission, and every build tests that it is really blocked
- The optional bank link runs in a separate helper that may contact one address, cannot make payments and never sees the data file
- Long numbers such as IBANs are cut to their last three digits before anything is saved

[SECURITY.md](SECURITY.md) lists each control, how it was checked and what has not been. Nobody outside the project has audited it.

## Run it

You need a Mac with Apple silicon and Apple's Command Line Tools (`xcode-select --install`). The full Xcode is not needed.

```bash
git clone https://github.com/henriqueg05/money-tree.git
cd money-tree
./build.sh
```

This builds, runs all tests and installs to `~/Applications`. Choose **Look around with demo data** on the first screen to try it without entering anything. To build without installing, run `NO_INSTALL=1 ./build.sh`.

## How it is built

Swift and SwiftUI, with no third-party packages. Money is always whole cents, never decimals.

| Folder | Holds |
| --- | --- |
| `MoneyCore` | data, encryption, import and rules, without any interface |
| `MoneyUI` | shared interface pieces and the look |
| `MoneyTree` | the app, one folder for each feature |
| `BankKit`, `BankHelper` | the separate bank helper |

[ARCHITECTURE.md](ARCHITECTURE.md) explains the choices.

## Status

| Part | State |
| --- | --- |
| Tracking, import, balance check, goals, budgets | Working |
| Encryption, Touch ID, encrypted copies | Built and tested, not yet in daily use |
| Bank link through Enable Banking | Built, not yet used with a real account |
| Faster labelling, new menu, new look | In progress |
| Forecast, money map, quick add | Planned |
| iPhone app | Planned |

This is a personal project, not financial advice, and it is not connected to any bank or to Enable Banking.
