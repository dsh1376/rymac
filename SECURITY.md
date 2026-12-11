# Security Policy

RyMac is a local macOS app. It opens files from other people, talks to a USB tester over HID, and can write firmware to a USB volume. We treat file parsing, the firmware update path, and release integrity as security-sensitive.

## Reporting a vulnerability

Report suspected security issues privately. Do not open a public issue for an unpatched vulnerability.

- Use GitHub private vulnerability reporting: **Security** tab > **Report a vulnerability**. This channel is available while the repository is public.
- While the repository is private, contact the maintainer directly through GitHub.

Include as much of the following as you can:

- RyMac version (About RyMac) and how you installed it
- macOS version and Mac model
- Tester model, hardware revision, and firmware version, if a device is involved
- The file, command, or steps that reproduce the issue, or a proof of concept
- The affected area from the list below

## Response

- We aim to acknowledge a report within 7 days.
- We aim to send a status update within 30 days if a fix is not yet available.
- We coordinate disclosure after a fix or clear user guidance is ready.

This is a maintainer-led project, so response times are best effort. Security reports take priority over other issues.

## Supported versions

Security fixes are made for the latest release and the `main` branch only.

## Threat model

| Area | Exposure | Current behavior |
| --- | --- | --- |
| File parsing | `.rdb`, `.rpd`, `.rud` (JSON XORed with `0x55`), raw `.bin` recordings, and CSV export | Files can come from anyone. The Quick Look extension parses `.rdb`, `.rpd` and `.rud` files as soon as Finder previews them. The extension runs in the App Sandbox; the main app does not. |
| Protocol decoding | PD and UFCS message bytes captured from a charger | A malformed or unknown message decodes to no result and is shown as "Cannot decode". |
| USB HID | Frames from the tester | The app opens only devices with the RK-X3 vendor and product IDs (`2E3C:AF03`) and checks each frame's command byte and length before it decodes the frame. |
| Firmware update | Writes `RKX3.bin` to a mounted volume | The updater picks any volume in `/Volumes` whose name contains `RKX3IAP` and deletes the `.bin` files in that volume's root before it writes. It does not check the volume's identity beyond its name. It runs only after the user selects a file, accepts the risk warning, and clicks **Start Update**. |
| Device lock | A lock file in the user's temporary directory | An exclusive `flock` keeps two processes, RyMac or other RYKEN builds, from using one tester. The file is created with mode `0644` and holds no data. |
| Network | None | The app makes no network connections and has no automatic update. |
| Distribution | DMG from GitHub Releases | Builds are ad hoc signed and not notarized. Each release publishes `SHA256SUMS.txt`; compare the DMG's checksum before you open it. |

The main app is not sandboxed by design: it needs the shared device lock and write access to the firmware volume (see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)).

## In scope

- Memory-safety or crash bugs that a crafted file, capture, or HID frame can trigger, especially through Quick Look
- Writes or deletions outside the firmware volume, or writes without the user's confirmation
- Ways to make the app flash firmware the user did not select
- Escapes from the Quick Look extension's sandbox
- Release artifacts whose contents differ from the tagged source, or checksum problems

## Usually out of scope

- Bricking a tester by flashing the wrong firmware after the warnings and confirmation
- Issues that need an attacker who already has code execution as the same user
- Gatekeeper warnings caused by the missing notarization
- Decoder output that is wrong but has no security impact (report it as a bug)

If you are unsure whether an issue is security-relevant, report it privately first.
