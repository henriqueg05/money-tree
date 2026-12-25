# Architecture

```mermaid
flowchart LR
  subgraph app["Money Tree (no network permission)"]
    UI["MoneyTree: one folder per feature"] --> Look["MoneyUI: shared pieces"]
    UI --> Core["MoneyCore: data and rules"]
  end
  Core --> File[("money.vault, AES-256-GCM")]
  Chip["Secure Enclave"] --> Core
  UI -- XPC --> Helper["BankHelper (network, one address)"]
  Helper --> API["Enable Banking"] --> Bank["Bank"]
  UI -- XPC --> Market["MarketHelper (network, one address)"]
  Market --> Prices["EODHD closing prices"]
```

## Choices

- **One encrypted file, not a database.** A few thousand rows a year fit in memory, and one file is easy to encrypt, back up and check.
- **Separate programs.** The app that holds the data cannot use the network. The two helpers that can, one for the bank and one for prices, cannot open the data and do not know each other. They exchange small messages with the app over XPC.
- **Money is whole cents.** Totals cannot drift, and the balance check can demand an exact match.
- **Features describe themselves.** Each folder in `Features` holds a screen, its state, its tests and its pictures. The menu, shortcuts and test run are built from that list. Features do not import each other.
- **Features keep their own data.** Each stores its values under its own key in the file. Unknown keys are written back untouched, so an older version loses nothing.
- **Shared pieces come on the third use.** Colours, spacing and type live only in `MoneyUI`, and a check fails when a feature names a raw colour.
- **No third-party packages.** Everything uses Apple's frameworks, so no outside code runs next to the data.

## Checks

| Command | Does |
| --- | --- |
| `./check.sh <Feature>` | debug build, that feature's tests and pictures |
| `./check.sh all` | debug build and every test |
| `./build.sh` | release build, everything, signing and install |

Tests use invented rows, temporary folders and random Keychain names.
