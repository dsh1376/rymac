#!/bin/sh
# Extracts the original frontend's PD/UFCS decoders next to golden.js, then
# regenerates the golden file used by RykenAnalyzerTests.
# Line ranges refer to work/js/app.pretty.js (RYKEN 0.5.5 frontend).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
js="$here/../../../work/js/app.pretty.js"
out="${1:-$(mktemp -d)}"
sed -n 55639,55971p "$js" | sed '1s/^const Lde/var Lde/' > "$out/pd.js"
{ echo "var notes = {"; sed -n 111291,111465p "$js"; echo "};"; } > "$out/notes.js"
{ printf 'var '; sed -n 112165,112586p "$js"; } > "$out/ufcs.js"
cp "$here/golden.js" "$out/"
bun "$out/golden.js" > "$here/../../RykenKit/Tests/Fixtures/analyzer-golden.json"
echo "wrote RykenKit/Tests/Fixtures/analyzer-golden.json (work dir $out)"
