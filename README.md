<p align="center">
  <img src="assets/branding/icon.png" alt="Evenly app icon" width="120" />
</p>

<h1 align="center">Evenly</h1>

<p align="center">
  <a href="https://github.com/OTAKUWeBer/evenly/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/OTAKUWeBer/evenly"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-green"></a>
  <img alt="Built with Flutter" src="https://img.shields.io/badge/built%20with-Flutter-02569B">
</p>

<p align="center">
  <b>Split expenses with friends. No servers, no accounts, no limits.</b><br/>
  A free, open-source alternative to Splitwise for Android, Windows, Linux, macOS and iOS.
</p>

---

Splitwise now limits how many expenses free users can add each day. The open-source
alternatives need a server someone has to host, or only run in a browser.
**Evenly is a real app that keeps your groups on your own devices and still syncs with
your friends, without any server at all.**

## Features

- **Groups for anything:** trips, flatmates, dinners, events.
- **Four ways to split:** equally, exact amounts, percentages or shares, with every cent
  accounted for.
- **Who owes whom:** live balances and the fewest payments needed to settle everyone.
- **Add people from your contacts** on phones, with the name and photo you saved for them.
  Evenly only sees the one contact you tap (no contacts permission), never reads phone
  numbers, and keeps photos on your device: they are never sent to anyone.
- **One-tap friends:** people from your other groups are suggested when you make a new one.
- **Type bills as you read them:** the amount field adds up `45+12.5+8`, or splits `120/4`.
- **Several payers** for one expense ("I paid the hotel, you paid the car").
- **Record payments** when someone pays back.
- **Undo and Recently deleted:** anything deleted can be restored, and every change shows
  who made it.
- **Export to CSV** for Excel, Numbers or Google Sheets.
- **45 currencies**, with correct decimals (no cents for JPY, three decimals for KWD).
- **Works offline.** Everything is stored on your device.
- **Light and dark mode**, phone and desktop layouts.
- **Unlimited and free forever.** No ads, no tracking, no sign-up.

## How sync works without a server

Every change (an expense, an edit, a payment, a delete) is saved as a small, immutable
*operation* with a unique ID and a [Lamport clock](https://en.wikipedia.org/wiki/Lamport_timestamp).
A group is simply the set of its operations.

```mermaid
flowchart LR
    A["Ana's phone<br/>(offline edits)"] -- "share message<br/>WhatsApp · file · QR" --> B["Ben's laptop"]
    B -- "share message back" --> A
    A --> M["merge = union of operations"]
    B --> M
    M --> S["replay in one fixed order<br/>(clock, device, id)"]
    S --> R["identical balances<br/>on every device"]
```

- **Sharing** packs a group's operations into a compressed code (`EVENLY1:…`) that travels
  through any chat app, a file or a QR code. Your chat app is the network.
- **Importing** merges the operations you don't have yet. Duplicates are ignored, so
  sharing again is always safe.
- **Conflicts resolve themselves.** Every device replays operations in the same total
  order, so devices holding the same operations always show the same state, whatever order
  they received them in. The newest change to an expense wins, whether it's an edit, a
  delete or a restore. This is an operation-based [CRDT](https://crdt.tech/).
- **History stays small.** Because every field is "last write wins", older versions can never
  affect the result, so each device forgets them. A group with 1,000 expenses still fits in
  one chat message; bigger groups are sent as a file automatically.
- **Money is integer cents**, split with the largest-remainder method, so every device
  computes exactly the same numbers and splits always add up.

The tests replay the same offline edits in 200 random orders, with duplicates, and check
that every device ends up identical ([`test/core_test.dart`](test/core_test.dart)). A second
test runs two full app instances that sync by exchanging share messages
([`test/widget_test.dart`](test/widget_test.dart)).

## Security and privacy

Evenly has no servers, accounts, analytics or ads, and makes no network requests at all.

| Protection | How |
|---|---|
| Your data stays with you | Stored only in the app's private folder on your device |
| The app can't go online | The Android app has no internet permission at all, so Android itself blocks it from sending data |
| Contacts stay private | The system contact picker shares only the contact you tap; Evenly never asks for access to your address book |
| A broken or hostile share code can't harm the app | Every incoming change is checked (types, lengths, amounts, totals); bad ones are dropped, the rest still apply |
| No "zip bombs" | Share codes are capped at 8 MB and unpacking stops at 32 MB |
| No lost data on crashes | Files are written to a temp file and then swapped in, one write at a time |
| A damaged file can't stop the app | Unreadable entries are skipped; damaged settings are backed up and reset |
| Safe spreadsheets | CSV export blocks formula injection (a title like `=HYPERLINK(…)` stays text) |
| Memory safety | Written in Dart, a memory-safe language; numbers are capped far below overflow |

**What Evenly does not protect against** (the same trust model as Splitwise or a shared
spreadsheet):

- **Anyone who has a share code can read that group.** Send it only to the people in it.
  Chat apps like WhatsApp and Signal encrypt it in transit.
- **Anyone in a group can edit or delete its expenses.** Deletes can always be undone from
  *Recently deleted*, and each change shows who made it, but names are self-reported:
  someone could pretend to be someone else.
- **Data on the device is not encrypted by Evenly.** It relies on your phone's or computer's
  own disk encryption and lock screen.

Found a security problem? Please open an issue or a private advisory on GitHub.

## Install

Download the latest build from [**Releases**](https://github.com/OTAKUWeBer/evenly/releases/latest):

| Platform | File |
|---|---|
| Android (most phones) | `Evenly-<version>-android-arm64.apk` |
| Android (older phones) | `Evenly-<version>-android-armv7.apk` |
| Android (emulators, Chromebooks) | `Evenly-<version>-android-x86_64.apk` |
| Windows 10/11 | `Evenly-<version>-windows-x64.zip` (unzip, run `evenly.exe`) |

Linux, macOS and iOS build from the same code but aren't published yet; you can build
them yourself from source (iOS needs an Apple developer account to install).

> **Early release.** The Windows app and the core sync logic are tested (25 automated
> tests). The Android build hasn't been tried on many phones yet, so please
> [report anything odd](https://github.com/OTAKUWeBer/evenly/issues).

## Build from source

Requires [Flutter](https://flutter.dev) 3.38 or newer.

```bash
git clone https://github.com/OTAKUWeBer/evenly.git
cd evenly
flutter pub get
flutter test                 # core logic + two-device sync test
flutter run -d windows       # or: -d android, -d linux, -d macos
flutter build apk --release  # Android
flutter build windows --release
```

## Project layout

| Path | What it holds |
|---|---|
| `lib/core/ops.dart` | The operation format and its total order |
| `lib/core/group.dart` | Replays operations into members, expenses and payments |
| `lib/core/split.dart` | Exact, cent-perfect splitting |
| `lib/core/balances.dart` | Net balances and simplified debts |
| `lib/core/sync_codec.dart` | Compressed share codes, with size limits |
| `lib/core/csv.dart` | Spreadsheet export |
| `lib/data/app_state.dart` | Local storage (atomic JSON files) and app actions |
| `lib/ui/` | Screens |

## Roadmap

- [ ] Nearby sync: phones sync directly over Wi-Fi/Bluetooth when together
- [ ] "Share to Evenly" from WhatsApp on Android, and opening `.evenly.txt` files directly
- [ ] Signed changes, so nobody can pretend to be someone else
- [ ] Optional encryption of the data on the device
- [ ] Mixed currencies inside one group
- [ ] Receipt photos
- [ ] Optional sync through a folder you already own (Google Drive, Syncthing)

## License

MIT. See [LICENSE](LICENSE).
