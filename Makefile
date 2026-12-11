# Wrappers around the project's build and check commands. CI runs the same
# commands; see .github/workflows/.

.PHONY: all test build package localization lint-actions check hooks

PYTHON ?= python3
DERIVED_DATA ?= build/DerivedData-debug

all: check

test:
	swift test --package-path RykenKit

build:
	xcodebuild build -project Ryken.xcodeproj -scheme Ryken -configuration Debug \
		-destination 'platform=macOS' -derivedDataPath $(DERIVED_DATA)

package:
	./package.sh

localization:
	$(PYTHON) scripts/check_localization.py

# actionlint is optional locally (brew install actionlint); CI always runs it.
lint-actions:
	@if command -v actionlint >/dev/null 2>&1; then actionlint; \
	else echo "actionlint not installed; skipped (CI runs it)"; fi

check: localization lint-actions test

# Opt-in pre-commit hook; see CONTRIBUTING.md.
hooks:
	git config core.hooksPath .githooks
