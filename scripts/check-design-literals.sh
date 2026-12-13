#!/usr/bin/env bash
# Phase 5 Substep 5.1 gate: no literal color or font size outside ios/ErNoteDesign.
# Screens use the design package's named tokens (Palette, Tone, TypeRole, Metrics), so the
# look can change in one place. Runs anywhere; needs no Xcode.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

targets=(ios/ErNote ios/ErNoteWatch ios/ErNoteWidget)
named='red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gray|black|white'

patterns=(
    # Colors built from numbers, or UIKit colors.
    'Color\((red|hue|white|\.sRGB|\.displayP3|uiColor|cgColor)'
    '#colorLiteral'
    '\bUIColor[.(]'
    # Named system colors, as a value or as a style argument.
    "\\bColor\\.(${named})\\b"
    "\\.(foregroundStyle|foregroundColor|background|tint|fill|stroke|strokeBorder|border|shadow)\\([^)]*\\.(${named})\\b"
    # Font sizes in points, and fonts by name.
    '\.system\(size:'
    'Font\.custom\('
    '\bUIFont\.(systemFont|boldSystemFont|monospacedSystemFont|monospacedDigitSystemFont)\('
    '\bUIFont\(name:'
)

status=0
for pattern in "${patterns[@]}"; do
    if matches="$(grep -rnE --include='*.swift' -- "$pattern" "${targets[@]}")"; then
        printf '%s\n' "$matches" >&2
        status=1
    fi
done

if [[ "$status" -ne 0 ]]; then
    echo "Literal colors or font sizes found outside ios/ErNoteDesign (listed above)." >&2
    echo "Use Palette, Tone and TypeRole from ErNoteDesign instead." >&2
    exit 1
fi
echo "No literal colors or font sizes outside ios/ErNoteDesign."
