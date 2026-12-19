#!/usr/bin/env bash
# UI self-check: render main surfaces at phone size with fake data,
# assert settled UI rules, and write screenshots + contact sheet to
# build/ui-self-check/. See test/ui_self_check_test.dart.
#
#   tool/ui_self_check.sh            run the self-check
#   tool/ui_self_check.sh --prepare  only extract CJK fonts (CI)
#
# Chinese bold text needs a single-face TC font: the raw
# NotoSansCJK .ttc collection only renders regular in the test
# renderer. When python3-fonttools and the .ttc are available we
# extract the TC faces; without them assertions still run and only
# screenshot glyphs degrade.
set -euo pipefail
cd "$(dirname "$0")/.."

FONT_DIR="build/ui-self-check/fonts"
mkdir -p "$FONT_DIR"

extract_fonts() {
  if [ -f "$FONT_DIR/NotoSansTC-Bold.otf" ]; then
    return 0
  fi
  python3 - "$FONT_DIR" <<'PY' || return 1
import os, sys
try:
    from fontTools.ttLib import TTCollection
except ImportError:
    sys.exit(1)
out = sys.argv[1]
for name in ("Regular", "Bold"):
    src = f"/usr/share/fonts/opentype/noto/NotoSansCJK-{name}.ttc"
    if not os.path.exists(src):
        sys.exit(1)
    for face in TTCollection(src).fonts:
        if face["name"].getDebugName(1) == "Noto Sans CJK TC":
            face.save(os.path.join(out, f"NotoSansTC-{name}.otf"))
            break
PY
}

if extract_fonts; then
  export WMP_CJK_FONT_DIR="$PWD/$FONT_DIR"
  echo "CJK fonts: $WMP_CJK_FONT_DIR"
  if [ -n "${GITHUB_ENV:-}" ]; then
    echo "WMP_CJK_FONT_DIR=$WMP_CJK_FONT_DIR" >> "$GITHUB_ENV"
  fi
else
  echo "CJK font extraction unavailable; screenshots may show tofu" >&2
fi

if [ "${1:-}" = "--prepare" ]; then
  exit 0
fi

FLUTTER="${FLUTTER:-}"
if [ -z "$FLUTTER" ]; then
  if command -v flutter >/dev/null 2>&1; then
    FLUTTER=flutter
  elif [ -x "$HOME/workspace/tools/flutter/bin/flutter" ]; then
    FLUTTER="$HOME/workspace/tools/flutter/bin/flutter"
  else
    echo "flutter not found (set FLUTTER=/path/to/flutter)" >&2
    exit 1
  fi
fi

"$FLUTTER" test test/ui_self_check_test.dart
echo "Contact sheet: $PWD/build/ui-self-check/contact-sheet.png"
