# Contributing to RyMac

## Setup

- macOS with Xcode 27.2. The package has no third-party dependencies.
- An RK-X3 tester for device work. Saved files and the package tests need no tester.
- Optional tools: `brew install actionlint gitleaks`. Enable the pre-commit hook with `make hooks`.

AI agents: read [AGENTS.md](AGENTS.md) first. It also holds the hardware safety rules, which apply to people too.

## Build and check

```sh
make check      # localization check, workflow lint, package tests
make build      # Debug build of the app
make package    # universal Release app and DMG in build/
```

| Change | Checks to run |
| --- | --- |
| `RykenKit/` | `make test` |
| UI in `Ryken/` | `make build`, then check the screens you changed in both English and Chinese |
| Device session, capture, firmware | `make test`, then a run on a tester, following the safety rules in AGENTS.md |
| Strings | `make localization` |
| `.github/` | `make lint-actions` |

To start the app in one language without changing the system language:

```sh
open -n "build/RyMac.app" --args -AppleLanguages '(en)'
```

Xcode registers local app builds with Launch Services. `make package` unregisters its build copies and removes the intermediate bundles.

## Code style

- Swift 6 language mode with strict concurrency; 4-space indentation (see `.editorconfig`).
- Keep views small and move logic that can be tested into `RykenKit`.
- Comments explain why, not what. Remove debug prints before you commit.
- Name a value's unit when the type does not (`elapsedMs`, `voltage` in volts).

## Localization

The source language is Simplified Chinese and English is the second language. See the Localization section in [AGENTS.md](AGENTS.md) for the rules. The usual flow:

1. Write the Chinese string in code. Use `String(localized:)` when the text is a `String` value, with `bundle: .module` inside RykenKit.
2. Build in Xcode. The compiler adds the new key to the target's `Localizable.xcstrings`.
3. Add the English value in the catalog. Use plural variations for counts.
4. Run `make localization`.

## Pull requests

1. Branch from `main` and keep the change focused on one topic.
2. Run the checks for the areas you changed.
3. Fill in the pull request template, including what you tested on hardware.
4. CI must pass before merge.

Commit messages: an imperative subject line of 72 characters or fewer, then a body that says why.
