# RYKEN Native for macOS

[简体中文](README.zh-CN.md) · [User guide in Chinese](docs/USER-GUIDE.zh-CN.md)

RYKEN Native is a macOS app for the RK-X3 USB power tester. It shows live electrical readings, records measurements for charting and export, and captures USB Power Delivery (PD) and Universal Fast Charging Specification (UFCS) messages. Its SwiftUI interface includes a menu bar display and a window for each connected tester.

## Requirements and installation

- macOS 14 or later on Apple silicon or Intel.
- An RK-X3 and a USB data connection for live measurements. You can open saved files without a tester.
- A charger and a load that negotiate the selected protocol for a PD or UFCS capture. Connect both through the tester's measurement ports.

Download the DMG from the [Releases](../../releases) page, or build it with `./package.sh`. Open the DMG, drag **RYKEN Native** to Applications, then open the app. The app is ad hoc signed and is distributed without Apple notarization, so macOS blocks the first launch. To open it, Control-click the app and choose **Open**. Quit other RYKEN instances that are using the same tester before connecting.

## Languages

The interface is available in English and Simplified Chinese. RYKEN follows the macOS language order. To choose a language for RYKEN only, open System Settings > General > Language & Region > Applications.

File contents do not change with the language: CSV headers, file names, and decoded protocol fields in exported files stay the same in both languages.

## Start a recording

1. Connect the tester's PC data port to the Mac. RYKEN connects automatically by default. Use **Connect** in the device menu if automatic connection is off.
2. Open **Live**. Check the voltage, current, and power readouts. Open **Recording Settings** to change the sample rate, time axis, or auto-stop rule.
3. Press **⌘R** to start and **⌘.** to stop. The chart shows voltage, current, and power by default. Open **Channel** for data-line voltages, temperature, reported phone battery, and accumulated charge or energy.
4. Under **Last recording**, choose **Export…** and save an `.rdb` for reopening in RYKEN or a CSV for analysis.

The recording rates are 1, 10, 50, and 100 samples per second. The default is 10. Auto-stop can end the recording when current or power stays at or below a threshold for the specified time. Export finished recordings and captures before quitting.

The readout column has two styles: **Standard** and **Meter**, which imitates the tester's colored screen. Change it in Settings or from the readout's context menu.

## Charts, captures, and files

| Task | Controls |
| --- | --- |
| Explore the chart | Drag to pan. Scroll or pinch to zoom. Hover for values. Shift-drag for interval statistics. Double-click to fit the entire trace. |
| Follow a live recording | Use **Follow latest** to keep new data in view. |
| Switch pages | **⌘1** opens Live, **⌘2** opens PD, and **⌘3** opens UFCS. |
| Capture protocol messages | Open PD or UFCS and click **Start capture**. Stop to export a nonempty capture. Filter by message, note, or raw data. Select a row to inspect its fields. PD can hide GoodCRC messages. |
| Open a saved file | Press **⌘O** and select `.rdb`, `.rpd`, `.rud`, or a raw tester recording `.bin`. Open exported CSV files in a spreadsheet or analysis tool. |
| Preview in Finder | Select an `.rdb`, `.rpd`, or `.rud` and press **Space**. Preview requires macOS to have registered the bundled Quick Look extension. |
| Leave readings in the menu bar | Enable **Show live readings in the menu bar** in Settings. Close the main window to keep the session running. Use **⌘Q** to end the app and release the tester. |

PD and UFCS capture are mutually exclusive on a tester. The capture page shows the message list and the voltage and current associated with each message. RYKEN can record while it monitors a protocol.

## Firmware updates

The **Firmware Update…** window supports USB-disk update mode for the RK-X3 and RK-X3Pro. The app waits for the `RKX3IAP` volume and writes the selected firmware as `RKX3.bin`. Confirm that the firmware matches the exact tester model and hardware revision. Keep the tester powered and connected until it restarts.

> [!WARNING]
> The flash step has not been verified on hardware. A power loss or disconnection during the write can leave the tester unable to start. See the safety and recovery details in the [user guide](docs/USER-GUIDE.zh-CN.md#7-固件更新).

## Build and test

Use Xcode 27.2, the version used to build and test this project. Run these commands from the repository root.

```sh
# Run the package tests without a tester.
swift test --package-path RykenKit

# Build the app and its Quick Look extension for debugging.
xcodebuild build -project Ryken.xcodeproj -scheme Ryken \
  -configuration Debug -destination 'platform=macOS'

# Build the universal Release app and disk image under build/.
./package.sh

# Run the localization check, workflow lint, and package tests.
make check
```

User-facing strings live in String Catalogs (`Localizable.xcstrings`) in `Ryken/`, `RykenQuickLook/`, and each `RykenKit/Sources/*/Resources/` folder. The source language is Simplified Chinese. When you add or change a string, build the app in Xcode, add the English translation in the catalog, then run `make localization`.

## Continuous integration

GitHub Actions run these workflows. All actions are pinned to commit SHAs, and Dependabot keeps them current.

| Workflow | Trigger | What it does |
| --- | --- | --- |
| [CI](.github/workflows/ci.yml) | Push to `main`, pull requests, manual | On the `xcode-27` runner: runs the RykenKit tests, builds the universal app and DMG, verifies the signature, architectures, Quick Look extension, and English resources, and uploads the DMG as a workflow artifact. Skips changes that touch only documentation or repository settings. |
| [Lint](.github/workflows/lint.yml) | Push to `main`, pull requests, manual | Checks the String Catalogs with `scripts/check_localization.py` and the workflows with actionlint. |
| [Secrets](.github/workflows/secrets.yml) | Push to `main`, pull requests, manual | Scans the full history with gitleaks. |
| [Release](.github/workflows/release.yml) | Tag `v*` | Runs the checks, builds the DMG, checks that the tag matches the app version, and publishes a GitHub release with the DMG and `SHA256SUMS.txt`. In a public repository it also attests build provenance. |

To publish a release, set `MARKETING_VERSION` in the Xcode project, then push a matching tag, for example `git tag v1.0.0 && git push origin v1.0.0`.

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, checks, and the localization workflow. AI agents follow [AGENTS.md](AGENTS.md). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Repository layout

| Path | Contents |
| --- | --- |
| `Ryken/` | SwiftUI app |
| `RykenQuickLook/` | Finder Quick Look preview extension |
| `RykenKit/` | Swift package: device session, recording, charts, file formats, PD and UFCS decoding, firmware update |
| `RykenKit/Sources/rkprobe/` | Command-line probe for the tester |
| `scripts/` | Repository checks, such as the String Catalog check |
| `tools/` | App icon generator and the golden-file generator for the analyzer tests |
| `docs/` | [Architecture notes](docs/ARCHITECTURE.md) and the Chinese user guide |
