# Money Tree

A private money tracker for the Mac, made for Portuguese banks. No account, no server and no analytics: your data is one encrypted file on your own computer, and macOS blocks the app from the internet.

> **Work in progress.** The app runs and is being built in the open. See [Status](#status) for what is finished.

![Overview](docs/overview.png)

Every figure in these pictures is invented.

## What it does

- **Accounts and transactions**, with CSV import that recognises the columns, skips duplicates and shows every row it could not read
- **A balance check** that compares the app with a bank statement and points to the exact row that differs, to the cent
- **Labels that learn**: choose one for a merchant once and later rows follow, or review suggestions for every merchant at once
- **Subscriptions and regular costs**, monthly and annual, with price rises flagged, a list of cancelled ones and a warning when one still charges
- **A monthly plan**: type an income and see what to spend, save and set aside, with the formulas and their sources on screen
- **Investments**: purchases, sales and dividends, with daily closing prices if you add your own free EODHD key
- **A forecast** of the balance, a map of where money goes, a monthly review and quick add from the menu bar
- **Budgets and pending payments**
- **Spending by e-Fatura sector**, to compare with the Portuguese tax portal
- **A tree that is a chart**: each branch is a goal, each filled leaf a sixteenth of it saved, and a coin appears when it is reached

| Goals | Dark mode |
| --- | --- |
| ![Goals](docs/goals.png) | ![Dark mode](docs/overview-dark.png) |

## How it protects data

- The data file is sealed with AES-256-GCM, so a changed file is refused instead of half read
- The key is wrapped by the Mac's Secure Enclave and needs Touch ID or the Mac password
- The app is sandboxed **without** network permission, and every build tests that it is really blocked
- The optional bank link runs in a separate helper that contacts one address, cannot make payments and never sees the data file
- Optional prices use a second helper, also limited to one address. It sends a symbol or a search text and your key, never amounts, units or purchase dates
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
| `MarketKit`, `MarketHelper` | the separate price helper |
| `SafeWeb` | the strict connection both helpers use |

[ARCHITECTURE.md](ARCHITECTURE.md) explains the choices.

## Status

| Part | State |
| --- | --- |
| Tracking, import, balance check, labels, goals, budgets | Working |
| Encryption, Touch ID, encrypted copies | Working, not audited by anyone outside |
| Subscriptions, regular costs, plan, forecast, quick add | Built and tested, new |
| Investment prices through EODHD | Built, not yet used with a real key |
| Bank link through Enable Banking | Built, not yet used with a real account |
| iPhone app | Planned |

This is a personal project. The plan applies general rules and is not financial advice. The project is not affiliated with any bank, Enable Banking or EODHD.
