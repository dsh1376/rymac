<div align="center">
  <img src="Ryken/Assets.xcassets/AppIcon.appiconset/icon_256@2x.png" alt="RyMac icon" width="128" />
  <h1>RyMac</h1>
  <p><b>A native macOS app for the RYKEN RK-X3 USB-C power meter: live voltage, current, and power readings, recording, and USB PD (PPS, AVS, EPR) and UFCS protocol capture.</b></p>
  <p>English · <a href="README.zh-CN.md">简体中文</a></p>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/SwiftUI-native-0A84FF?style=flat-square" alt="SwiftUI" />
  <img src="https://img.shields.io/badge/Apple_silicon_%2B_Intel-universal-555555?style=flat-square" alt="Universal binary" />
  <img src="https://img.shields.io/badge/i18n-English_%C2%B7_%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-2EA44F?style=flat-square" alt="English and Simplified Chinese" />
  <p>
    <a href="../../releases"><b>Download</b></a> ·
    <a href="docs/USER-GUIDE.zh-CN.md"><b>User guide</b></a> ·
    <a href="CONTRIBUTING.md"><b>Contributing</b></a> ·
    <a href="SECURITY.md"><b>Security</b></a>
  </p>
</div>

<p align="center">
  <img src="docs/images/live.png" alt="RyMac recording a 20 V USB-C PD charging session" width="900" />
</p>

## Features

- **Live readings**: instantaneous and average voltage, current, and power, plus D+, D−, CC1, CC2, temperature, and reported phone battery
- **Recording and charts**: 1 to 100 samples per second, pan and zoom, interval statistics, RK-X3 chart presets, auto-stop on low current or power, and a battery capacity estimate from the measured energy
- **Protocol capture**: decode USB Power Delivery (PD) and UFCS messages, filter them, and inspect every field. A side panel lists the charger's power levels (PDOs), the protocols they show (PD 3.0, PPS, AVS, EPR), and the current request with its requested watts
- **Files**: open and save `.rdb`, `.rpd`, and `.rud` files that work with the original Windows program, import raw `.bin` recordings, and export CSV
- **Mac-native**: a menu bar readout, a window for each connected tester, and Quick Look previews in Finder
- **Two readout styles**: Standard and Meter with large colored tiles. Both show a compact MAX, AVG, and NOW summary
- **Tester tools**: device identity and USB link health, download of the tester's offline records over USB, and Simulated eMarker profile backup and editing (RK-X3 firmware V2.01)
- **Tester appearance**: edit the tester's 8 screen colors, boot image, and protocol page background on its RKX3 resource disk, with a backup of each original
- **Firmware update** in USB-disk mode for the RK-X3 and RK-X3Pro
- **Languages**: English and Simplified Chinese

<table>
  <tr>
    <td align="center" width="50%"><img src="docs/images/readout-standard.png" alt="Standard readout style" width="284" /><br /><sub>Standard</sub></td>
    <td align="center" width="50%"><img src="docs/images/readout-meter.png" alt="Meter readout style" width="284" /><br /><sub>Meter</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/images/pd-capture.png" alt="PD capture with the capabilities panel" width="900" /><br /><sub>PD capture with the capabilities panel: protocols, PDOs, and the requested level</sub></td>
  </tr>
</table>

## Install

| Requirement | Details |
| --- | --- |
| Mac | macOS 14 or later, Apple silicon or Intel |
| Tester | An RK-X3 on a USB data connection for live measurements. Saved files open without a tester. |
| Protocol capture | A charger and a load that negotiate PD or UFCS, both connected through the tester's measurement ports |

1. Download the DMG from the [Releases](../../releases) page, or build it with `./package.sh`.
2. Open the DMG and drag **RyMac** to Applications.
3. The app is ad hoc signed and not notarized by Apple, so macOS blocks the first launch. Control-click the app and choose **Open**.

Quit other RyMac or RYKEN apps that are using the same tester before you connect.

## Quick start

1. Connect the tester's PC data port to the Mac. RyMac connects automatically by default. If automatic connection is off, use **Connect** in the device menu.
2. Open **Live**. The chart and averages update as soon as the tester sends readings. The default channels are voltage, current, and power. Open **Channel** for data-line voltages, temperature, reported phone battery, and accumulated charge or energy.
3. Press **⌘R** to start an exportable recording and **⌘.** to stop it. Open **Recording Settings** to change the sample rate, time axis, or auto-stop rule.
4. Under **Last recording**, choose **Export…**. Save an `.rdb` to reopen it in RyMac, or a CSV for analysis.

The recording rates are 1, 10, 50, and 100 samples per second; the default is 10. Auto-stop ends a recording when current or power stays at or below a threshold for the time you set. Export finished recordings and captures before you quit.

Choose **Standard** or **Meter** in Settings or from the readout's context menu.

## Usage

| Task | How |
| --- | --- |
| Explore the chart | The default view shows the entire trace for the current connection. Drag to pan. Scroll or pinch to zoom. Hover for values. Shift-drag for interval statistics. Double-click to return to the entire trace. |
| Follow live measurements | Use **Follow latest** to keep new data in view. |
| Choose chart channels | Click a legend item to hide its channel. In the **Channel** menu, toggle channels or choose a combination under **Chart Presets**. |
| Estimate battery capacity | Click the info button beside the energy value, in the live readings or a saved recording, and enter the battery voltage and conversion efficiency. |
| Switch pages | **⌘1** opens Live, **⌘2** opens PD, and **⌘3** opens UFCS. |
| Capture protocol messages | Open PD or UFCS and click **Start capture**. Stop to export a nonempty capture. Filter by message, note, or raw data. Select a row to inspect its fields. PD can hide GoodCRC messages. The capabilities panel on the right shows the charger's PDOs or UFCS modes and marks the requested one; hide it with the panel button. |
| Open a saved file | Press **⌘O** and select `.rdb`, `.rpd`, `.rud`, or a raw tester recording `.bin`. Open exported CSV files in a spreadsheet or analysis tool. |
| Preview in Finder | Select an `.rdb`, `.rpd`, or `.rud` and press **Space**. macOS must have registered the bundled Quick Look extension. |
| Inspect the tester | Choose **Tester Tools…** in the device menu. **Info** shows the identity and link counts, **Offline Records** downloads the tester's own records, and **eMarker Profiles** backs up and edits the Simulated eMarker profiles. |
| Change the tester's colors or boot image | Choose **Tester Appearance…**, then put the tester in USB-disk mode: hold Back while you plug in the data cable. Write the changes, eject the RKX3 disk, and restart the tester. |
| Keep readings in the menu bar | Enable **Show live readings in the menu bar** in Settings. Close the main window to keep the session running. Use **⌘Q** to quit the app and release the tester. |

A tester captures PD or UFCS, not both at once. The capture page lists the messages with the voltage and current at each message. RyMac can record while it monitors a protocol.

## Languages

The interface is available in English and Simplified Chinese, and follows the macOS language order by default. To choose a language for RyMac only, open RyMac Settings and set **Language**, then click **Relaunch Now**. The setting is the same as the one in System Settings > General > Language & Region > Applications. Finder Quick Look previews always follow macOS.

File contents do not change with the language: CSV headers, file names, and decoded protocol fields in exported files are the same in both languages.

## Firmware updates

The **Firmware Update…** window supports USB-disk update mode for the RK-X3 and RK-X3Pro. Automatic update waits for a new `RKX3IAP` volume on the selected tester's USB port. Manual mode requires exactly one upgrade disk. The app checks for `Ready.TXT`, deletes the `.bin` files in the root of the upgrade disk, and then writes `RKX3.bin`. Make sure the firmware matches the exact tester model and hardware revision, and keep the tester powered and connected until it restarts.

> [!WARNING]
> The flash step has not been verified on hardware. A power loss or disconnection during the write can leave the tester unable to start. See the safety and recovery details in the [user guide](docs/USER-GUIDE.zh-CN.md#7-固件更新).

## Build from source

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

<details>
<summary><b>Repository layout</b></summary>

| Path | Contents |
| --- | --- |
| `Ryken/` | SwiftUI app |
| `RykenQuickLook/` | Finder Quick Look preview extension |
| `RykenKit/` | Swift package: device session, recording, charts, file formats, PD and UFCS decoding, firmware update |
| `RykenKit/Sources/rkprobe/` | Command-line probe for the tester |
| `scripts/` | Repository checks, such as the String Catalog check |
| `tools/` | App icon generator and the golden-file generator for the analyzer tests |
| `docs/` | [Architecture notes](docs/ARCHITECTURE.md), the Chinese user guide, and README images |

</details>

<details>
<summary><b>Continuous integration and releases</b></summary>

GitHub Actions run these workflows. All actions are pinned to commit SHAs, and Dependabot keeps them current.

| Workflow | Trigger | What it does |
| --- | --- | --- |
| [CI](.github/workflows/ci.yml) | Push to `main`, pull requests, manual | On the `xcode-27` runner: runs the RykenKit tests, builds the universal app and DMG, verifies the signature, architectures, Quick Look extension, and English resources, and uploads the DMG as a workflow artifact. Skips changes that touch only documentation or repository settings. |
| [Lint](.github/workflows/lint.yml) | Push to `main`, pull requests, manual | Checks the String Catalogs with `scripts/check_localization.py` and the workflows with actionlint. |
| [Secrets](.github/workflows/secrets.yml) | Push to `main`, pull requests, manual | Scans the full history with gitleaks. |
| [Release](.github/workflows/release.yml) | Tag `v*` | Runs the checks, builds the DMG, checks that the tag matches the app version, and publishes a GitHub release with the DMG and `SHA256SUMS.txt`. The release notes are the version's section of `CHANGELOG.md`. In a public repository it also attests build provenance. |

To publish a release, set `MARKETING_VERSION` in the Xcode project, add a `## <version>` section to `CHANGELOG.md`, then push a matching tag, for example `git tag v1.0.0 && git push origin v1.0.0`.

</details>

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, checks, and the localization workflow. AI agents follow [AGENTS.md](AGENTS.md). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).
