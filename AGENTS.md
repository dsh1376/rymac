# Agent Guide for RyMac

This file is the shared instruction set for AI agents (Claude Code, Codex and others) that work on this repository. `CLAUDE.md` imports it. Put machine-specific or personal overrides in `AGENTS.local.md` or `CLAUDE.local.md`; both are gitignored.

## Project

RyMac is a SwiftUI macOS app for the RK-X3 USB power tester: live readings, recording, charts, PD and UFCS protocol capture, file import and export, and firmware update. It talks to real hardware over USB HID, so safety rules for the device matter more than speed.

| Path | Contents |
| --- | --- |
| `Ryken/` | App target: views, models, charts, protocol inspector, documents |
| `RykenQuickLook/` | Finder preview extension (sandboxed) |
| `RykenKit/Sources/RykenProtocol` | Frame and packet encoding, handshake |
| `RykenKit/Sources/RykenDevice` | IOKit HID transport, device session, device lock, tester monitor |
| `RykenKit/Sources/RykenCapture` | Capture engine that feeds recordings and protocol logs |
| `RykenKit/Sources/RykenData` | Recording, recorder, protocol log, min/max pyramid |
| `RykenKit/Sources/RykenChart` | Lanes, ticks, viewport, range statistics |
| `RykenKit/Sources/RykenFiles` | `.rdb`, `.rpd`, `.rud`, `.bin` and CSV formats |
| `RykenKit/Sources/RykenAnalyzer` | PD and UFCS decoders, and the capability and contract summaries for the side panel |
| `RykenKit/Sources/RykenFirmware` | USB-disk firmware updater |
| `RykenKit/Sources/rkprobe` | Command-line probe for the transport |
| `docs/ARCHITECTURE.md` | Architecture and constraints (Chinese) |

## Commands

```sh
swift test --package-path RykenKit                  # package tests, no tester needed
scripts/check_localization.py                       # String Catalog check
xcodebuild build -project Ryken.xcodeproj -scheme Ryken \
  -configuration Debug -destination 'platform=macOS' # app + Quick Look
./package.sh                                        # universal Release app and DMG in build/
make check                                          # tests, localization, and workflow lint
```

Use Xcode 27.2. Build into a scratch `-derivedDataPath` when another build may be running.

## Hardware safety (mandatory)

- Only one process can hold a tester. Before you launch any build that connects, run `pgrep -lx 'RyMac|RYKEN'`. If RyMac or another RYKEN build is running, ask the user to quit it; do not kill it.
- End every session cleanly so the app sends `AA 05 01` (`DeviceSession.close()`): quit the app normally or use **Disconnect**. Never leave a test build connected, and never kill it with a signal while it holds the device.
- Never flash firmware or send `AA 04 01` (enter update mode) without the user's explicit approval for that run. The flash path in `RykenFirmware` has not been verified on hardware.
- Ask before any step that needs the user to plug, unplug, or power-cycle the tester.
- Give test builds their own bundle identifier so that their preferences do not touch the user's installed app.

## Design invariants

- **File formats stay compatible with the original Windows program**: `.rdb`, `.rpd` and `.rud` are JSON XORed with `0x55`; CSV headers and JSON field names are fixed. Do not rename them or localize them.
- **No App Sandbox for the app.** The device lock in `NSTemporaryDirectory()` must be shared with other RYKEN builds, and the firmware updater writes to `/Volumes/RKX3IAP`. The Quick Look extension stays sandboxed.
- **`package.sh` does not re-sign.** `codesign --deep` would drop the extension's sandbox entitlement.
- **Window minimum size**: `DeviceView.body` is a fixed `Color.clear.frame(minWidth:minHeight:)` with the page content in an overlay. That keeps live updates out of the window's minimum-size measurement; paired traces on an RK-X3 showed switch hitches drop from 15-18 of 18 switches to 7. Keep that structure.
- **The page-switch slide stays** (240 ms ease-in-out, honors Reduce Motion).

## Localization

- The source language is Simplified Chinese (`zh-Hans`); English (`en`) is the second language. Strings live in String Catalogs: `Ryken/`, `RykenQuickLook/`, and `RykenKit/Sources/<Target>/Resources/`.
- A string literal passed to `Text`, `Label`, `Button` and similar views is localized automatically. A `String` variable is shown as is: wrap it with `String(localized:)`. In RykenKit, add `bundle: .module`.
- Analyzer output (`RykenAnalyzer`) stays canonical Chinese, because the differential tests compare it with the original decoders. Translate it only for display through `UFCS.localized(_:)` and `UFCS.localizedSummary(for:)`. Its catalog keys are added by hand and must match the Han literals in the sources exactly.
- Do not put keys without Chinese text in the analyzer catalog: `D-OVP` and `D+OVP` generate the same Swift symbol and break the build.
- Never localize data: CSV headers, JSON keys, file names, recording titles, decoded field values in exported files.
- After you add or change a string: build in Xcode so the compiler extracts the key, add the English value, then run `scripts/check_localization.py`.

## Tests

- `RykenAnalyzerTests` compare the decoders with golden output from the original frontend (`RykenKit/Tests/Fixtures/analyzer-golden.json`). `tools/analyzer-golden/extract.sh` regenerates it and needs the original frontend's JavaScript, which is not in this repository.
- A test must fail when observable behavior breaks. Mock only the HID and volume boundaries. Never loosen an assertion to make a test pass.
- UI changes need a visual check in the running app; hardware behavior needs a run on a tester (with the rules above). Say which checks you could not run.

## Working rules

- Keep changes small and in the owning module. Do not refactor unrelated code in the same change.
- Update or delete each comment and doc that a change makes false, including `README.md`, `README.zh-CN.md` and `docs/`.
- Never commit build output, traces, `.DS_Store`, signing material, or secrets. `build/` is ignored.
- Before you finish, reread the full diff and remove debug prints and temporary code.
- Releases: set `MARKETING_VERSION`, add a `## <version>` section to `CHANGELOG.md` (it becomes the release notes), then push a matching `v*` tag. Never move or delete a published tag.
