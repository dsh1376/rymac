#!/usr/bin/env python3
"""Checks the String Catalogs. Standard library only.

Usage: scripts/check_localization.py [repo-root]

Fails when:
- a key that is in use has no translated English value (each plural form
  counts separately);
- an English value uses other format placeholders than its key;
- a catalog keeps a stale key;
- the Han string literals in RykenKit/Sources/RykenAnalyzer differ from the
  keys of that target's catalog. Those keys are added by hand, because the
  analyzer output stays Chinese and is translated only at display time
  (UFCS.localized), so the compiler cannot extract them.
"""

import json
import re
import sys
from pathlib import Path

HAN = re.compile(r"[一-鿿]")
# printf-style placeholders used by String Catalogs: %@, %lld, %u, %d, %f,
# %.2f, and positional forms such as %1$lld.
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(?:ll|l|h|hh|q|z|t|j)?([@dDuUxXoOfFeEgGcCsSaAp])")
STRING_LITERAL = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
ANALYZER_DIR = Path("RykenKit/Sources/RykenAnalyzer")


def argument_kinds(text):
    """Returns the conversion of each argument in argument order, so %lld and
    %1$lld compare equal."""
    implicit = 0
    args = {}
    for match in PLACEHOLDER.finditer(text.replace("%%", "")):
        position = match.group(1)
        if position is None:
            implicit += 1
            index = implicit
        else:
            index = int(position)
        spec = re.sub(r"^%\d+\$", "%", match.group(0))
        spec = re.sub(r"[-+ #0]*\d*(?:\.\d+)?", "", spec[1:], count=1)
        args[index] = spec
    return [args[i] for i in sorted(args)]


def english_values(entry):
    """Yields (label, unit) for every English string unit of a key."""
    en = entry.get("localizations", {}).get("en")
    if en is None:
        return
    if "stringUnit" in en:
        yield "", en["stringUnit"]
    for kind, cases in en.get("variations", {}).items():
        for case, value in cases.items():
            if "stringUnit" in value:
                yield f" [{kind}.{case}]", value["stringUnit"]


def check_catalog(path, errors, root):
    catalog = json.loads((root / path).read_text(encoding="utf-8"))
    for key, entry in catalog.get("strings", {}).items():
        where = f"{path}: {key!r}"
        if entry.get("extractionState") == "stale":
            errors.append(f"{where}: stale key; remove it or use it again")
            continue
        if entry.get("shouldTranslate") is False:
            continue
        units = list(english_values(entry))
        if not units:
            if HAN.search(key):
                errors.append(f"{where}: no English translation")
            continue
        expected = argument_kinds(key)
        for label, unit in units:
            if unit.get("state") != "translated":
                errors.append(f"{where}{label}: English state is {unit.get('state')!r}")
            value = unit.get("value", "")
            if HAN.search(value):
                errors.append(f"{where}{label}: English value contains Chinese: {value!r}")
            if argument_kinds(value) != expected:
                errors.append(f"{where}{label}: placeholders {argument_kinds(value)} differ from key {expected}")
    return catalog


def check_analyzer(root, errors):
    catalog_path = ANALYZER_DIR / "Resources/Localizable.xcstrings"
    keys = set(json.loads((root / catalog_path).read_text(encoding="utf-8"))["strings"])
    literals = set()
    for source in sorted((root / ANALYZER_DIR).glob("*.swift")):
        for match in STRING_LITERAL.finditer(source.read_text(encoding="utf-8")):
            if HAN.search(match.group(1)):
                literals.add(match.group(1))
    for text in sorted(literals - keys):
        errors.append(f"{catalog_path}: analyzer string {text!r} has no catalog entry")
    for text in sorted(keys - literals):
        errors.append(f"{catalog_path}: key {text!r} is not an analyzer string literal")


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent)
    catalogs = sorted(p for p in root.rglob("Localizable.xcstrings") if ".build" not in p.parts and "build" not in p.parts)
    if not catalogs:
        print("no String Catalogs found", file=sys.stderr)
        return 1
    errors = []
    keys = 0
    for path in catalogs:
        keys += len(check_catalog(path.relative_to(root), errors, root).get("strings", {}))
    check_analyzer(root, errors)
    for error in errors:
        print(error, file=sys.stderr)
    if errors:
        print(f"{len(errors)} localization error(s)", file=sys.stderr)
        return 1
    print(f"{len(catalogs)} catalogs, {keys} keys: English complete")
    return 0


if __name__ == "__main__":
    sys.exit(main())
