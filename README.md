# Leaf

A small Typora-style markdown app for macOS: a native window around the Milkdown editor.
About 5 MB, opens .md files on double-click, and works offline.

## Install (on the Mac)

    xcode-select --install   # once, if swiftc is missing
    ./build.sh

The script installs `~/Applications/Leaf.app` and sets it as the default app for `.md`.

## Keys

| Key | Action |
|-----|--------|
| cmd+/ | Toggle rendered / raw markdown |
| cmd+F, cmd+G, shift+cmd+G | Find, next, previous |
| cmd+click | Open a link (a .md link opens in Leaf) |
| cmd+= / cmd+- / cmd+0 | Zoom |
| / at line start | Block menu (headings, lists, tables, code) |

Files are only written on cmd+S. A file you open but do not edit is saved back byte for byte;
once you edit in the rendered view, the whole file is re-serialized (list markers, table padding
may change). Edits made in the raw view are kept exactly. If another program changes an open
file that has no unsaved edits, Leaf reloads it.

## Changing the editor

    cd web && npm ci && node build.mjs   # writes mac/web/, then rerun ../build.sh
