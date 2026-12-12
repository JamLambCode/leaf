# Leaf

A small, fast markdown reader and editor for macOS, in the style of Typora. Double-click a
`.md` file and it opens rendered, ready to read or edit in place. About 5 MB, works offline,
no account, no telemetry.

Built for reading the markdown that tools and AI agents write all day:

- **It never rewrites a file you only read.** Opening and saving without edits writes the
  same bytes back. Many rich-text markdown editors reformat the whole file on save.
- **See what changed.** If another program (an agent, `git pull`) changes an open file that
  has no unsaved edits, Leaf reloads it and highlights what changed: added text in green, removed
  text struck through, a bar beside each changed block. Changes pile up across reloads until you
  clear them, so you can step away while an agent works and review everything at once.
- **Raw view a keystroke away.** cmd+/ flips between rendered and raw markdown; edits in the
  raw view are saved exactly as typed.

## Install

The stable Homebrew release (v0.1.0) includes reading and editing. Change highlighting
and the cmd+J shortcuts below are available on the main branch.

For the stable release:

    brew tap JamLambCode/leaf https://github.com/JamLambCode/leaf
    brew install JamLambCode/leaf/leaf
    leaf --install    # copies Leaf.app to ~/Applications and makes it the default for .md

For a fresh Homebrew install with change tracking, use the same tap and replace the
install command above with the following command. Run `leaf --install` afterward.

    brew install --HEAD JamLambCode/leaf/leaf

From source (needs the Xcode Command Line Tools: `xcode-select --install`):

    git clone https://github.com/JamLambCode/leaf && cd leaf && ./build.sh

Leaf is built on your Mac, not downloaded as a binary, so Gatekeeper does not block it and
no Apple developer signing is needed.

## Use

    leaf notes.md       # open (creates the file if missing)
    leaf *.md           # open several, as tabs or windows per your macOS setting

| Key | Action |
|-----|--------|
| cmd+/ | Toggle rendered / raw markdown |
| cmd+F, cmd+G, shift+cmd+G | Find, next, previous |
| cmd+J, shift+cmd+J | Next, previous change since you last looked |
| option+cmd+J | Clear change marks (saving clears them too) |
| cmd+click | Open a link (a `.md` link opens in Leaf) |
| cmd+= / cmd+- / cmd+0 | Zoom |
| `/` at the start of a line | Block menu (headings, lists, tables, code, math) |

Files are written only on cmd+S. Once you edit in the rendered view, the whole file is
re-serialized on save, so list markers or table padding may change; the raw view keeps
your text exactly.

## How it works

A native AppKit document app (`mac/main.swift`, one file) hosts a WKWebView running the
[Milkdown](https://milkdown.dev) editor. The editor bundle in `mac/web/` is prebuilt and
checked in, so building the app needs only `swiftc`. To change the editor:

    cd web && npm ci && node build.mjs    # rewrites mac/web/, then ./build.sh

Third-party licenses for the bundled editor are in `mac/web/THIRD_PARTY_LICENSES.txt`.

## License

MIT
