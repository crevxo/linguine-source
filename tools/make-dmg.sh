#!/bin/bash
# Packs dist/Linguine.app into dist/Linguine.dmg: the app, an Applications shortcut, and the
# designed background, laid out without driving Finder.
set -e
cd "$(dirname "$0")/.."
# Always pack a fresh build of the checked-out branch, never whatever an earlier build left in dist.
echo "==> building $(git branch --show-current)"
./build.sh
TOOLS=.build/dmgtools
[ -x "$TOOLS/bin/dmgbuild" ] || { python3 -m venv "$TOOLS" && "$TOOLS/bin/pip" install -q dmgbuild; }
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
swift tools/makedmgbackground.swift "$WORK/bg.png" 1
swift tools/makedmgbackground.swift "$WORK/bg@2x.png" 2
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$WORK/bg.tiff" >/dev/null
cat > "$WORK/settings.py" <<PY
files = ["dist/Linguine.app", "tools/Opening Help.txt"]
symlinks = {"Applications": "/Applications"}
background = "$WORK/bg.tiff"
window_rect = ((200, 200), (640, 472))
icon_size = 112
text_size = 13
icon_locations = {"Linguine.app": (170, 146), "Applications": (470, 146), "Opening Help.txt": (518, 341)}
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
format = "UDZO"
PY
"$TOOLS/bin/dmgbuild" -s "$WORK/settings.py" "Linguine" "$WORK/Linguine.dmg"
hdiutil verify "$WORK/Linguine.dmg" >/dev/null
mv -f "$WORK/Linguine.dmg" dist/Linguine.dmg
echo "==> done: dist/Linguine.dmg"
