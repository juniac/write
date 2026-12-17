# Write

A macOS port of [Omawrite](https://github.com/omacom/omawrite), the dead-simple
Markdown writing app built with Qt Quick and C++ for Omarchy Linux. Write keeps
Omawrite's editing and rewrites it in Swift, so it runs as a native Mac app:
the menu bar, sheets and find bar are the Mac's own, and it follows the
system's light and dark appearance.

Omawrite itself is Linux-only and doesn't take macOS support, so report anything
about Write here rather than upstream.

## Download

Download `Write-VERSION.dmg` from
[Releases](https://github.com/mukhortov/write/releases), open it, and drag
Write to Applications. It needs macOS 14.4 or later and runs natively on Intel
and Apple silicon Macs. It is signed with a Developer ID and notarized by
Apple, so it opens like any other downloaded app.

Or install it with [Homebrew](https://brew.sh):

```sh
brew install --cask mukhortov/tap/write
```

Use the full name, as Homebrew's own `write` cask is a different app.

## Build and install

Write is a Swift app: SwiftUI for its menus, Settings window, find bar and
status line, and an AppKit text view for the editor. It needs Xcode 26 or
later to build and macOS 15 or later to run. Xcode fetches its one dependency,
[Sparkle](https://sparkle-project.org), which installs updates.

```sh
xcodebuild -project Write.xcodeproj -scheme Write -configuration Release \
  -derivedDataPath build-xcode build
cp -R build-xcode/Build/Products/Release/Write.app /Applications/
```

Or open `Write.xcodeproj` in Xcode and run the Write scheme. The tests run
with `xcodebuild -project Write.xcodeproj -scheme Write test`.

The app is signed ad hoc, so macOS blocks a copy that was downloaded the
first time it opens. Allow it with Open Anyway in System Settings › Privacy &
Security.

### Releasing an update

Write updates itself through Sparkle. The app reads
`https://oeoe.io/release/write-appcast.xml` and installs only what is signed with
the private key that matches its public key. A build without a public key has no
updater: no menu item, no update settings, and no checks.

The private key is in the login keychain of the Mac that makes the releases,
under the account `io.oeoe.macos.write`. The public key is the
`SPARKLE_PUBLIC_ED_KEY` build setting of the Write target. Back the private key
up, and keep the file out of the repository.

```sh
build-release/xcode/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys \
  --account io.oeoe.macos.write -x FILE
```

For each release, raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the
Write target. Sparkle compares the second one, so it must always increase. Then
run:

```sh
bin/release
```

It signs with the Developer ID of the team through the account in Xcode, waits
for Apple to notarize the app, and makes `Write-VERSION.dmg` and
`write-appcast.xml` in `build-release/upload`.

Upload both to `release/` in the Vercel Blob store of `oeoe-io`, with its
read-write token in `BLOB_READ_WRITE_TOKEN`. The appcast goes last, so it never
names a file that is not there yet. Upload new `.delta` files before it too.

```sh
vercel blob put build-release/upload/Write-VERSION.dmg --access public \
  --pathname release/Write-VERSION.dmg --rw-token "$BLOB_READ_WRITE_TOKEN"
vercel blob put build-release/upload/write-appcast.xml --access public \
  --pathname release/write-appcast.xml --allow-overwrite true \
  --cache-control-max-age 60 --content-type application/xml \
  --rw-token "$BLOB_READ_WRITE_TOKEN"
```

### The Qt version

The earlier Qt Widgets version is still in `src`, with its tests in `tests`.
`bin/build`, `bin/install`, `bin/test` and `bin/dmg` build that version and
need `brew install qt`.

## Opening files

Open Markdown files from Finder with Open With → Write, or from Terminal with
`open -a Write notes.md`. An untouched blank window takes the file, a file
that is already open comes forward in its window, and any other file gets a
window of its own. Every window runs in the one app, behind one Dock icon.

Closing the last window leaves Write running, as Mac apps do; click its Dock
icon for a new window.

A new window opens a step down and to the right of the front window. The last
window to close sets where the first window opens at the next launch.

`Write.app/Contents/MacOS/Write FILE` opens a file too, even one that does
not exist yet, which the first save creates. `--help` and `--version` answer in
the terminal without opening a window.

## Shortcuts

Every command is also in the menu bar, under File, Edit, View, and Window.
Settings (`⌘,`) changes the key of any of them.

- `⌘S` saves. Untitled documents ask where to save.
- `⇧⌘S` saves as.
- `⌘O` opens a Markdown file.
- `⌘P` opens the print dialog.
- `⌘N` opens a new window and `⌘W` closes it.
- `⌘Z`, `⇧⌘Z`, and `⌘Y` handle undo and redo.
- `⌃⌘F` toggles fullscreen, and `⌘M` minimizes the window.
- `⌘F` searches the document, where a plain letter also finds its accented
  forms. Use `Return` or `⌘G` for the next match and `⇧Return` for the previous
  match; `Esc` closes the find bar.
- `⌥⌘F` opens find and replace.
- `⌘B`, `⌘I`, and `⇧⌘X` toggle bold, italic, and strikethrough Markdown. `⌘K` inserts a link.
- `Tab` and `⇧Tab` nest list items under the item above and lift them back out.
- `⇧⌘↑` and `⇧⌘↓` select the whole line, then add the line above or below with
  each press.
- `⌥↑` and `⌥↓` move the line up and down, and `⇧⌥↑` and `⇧⌥↓` copy it. With a
  selection, they take every line it touches. `⌘Delete` deletes the line.
- `Return` breaks the line, `⌘Return` ends the paragraph with a blank line,
  and `⇧Return` draws a `---` rule.
- `⌘-click` follows a link.
- `⌘=` and `⌘-` change the text size, `⌘0` returns to the default.
  `⌘-scroll` does the same.
- `⇧⌘C` copies the rendered document as HTML, with plain text as a fallback.
- In the unsaved-changes sheet, `⌘.` or `Esc` cancels, `⌘D` discards, and
  `Return` saves. In the sheet about a file changed outside Write, `Esc` keeps
  your text.

`⌘Q` asks about unsaved changes in every window before quitting, the front
window first. Cancelling any of those questions cancels the quit, and no window
closes until every question is answered.

Once a document has been saved to a file, edits are auto-saved to that file a
moment after you stop typing, so `⌘S` is rarely needed. Untitled drafts are
never auto-saved — they wait for an explicit save so the app never picks a file
name for you. Unsaved drafts are recovered after an abnormal exit, each in a
window of its own. Write also
watches open files and warns before an external change can replace local work;
auto-save pauses until you reload, keep your version, or save. A recovered draft
is never auto-saved over its file — save it to keep it.

## Writing

Write hides the Markdown markers around bold, italic, strikethrough and links,
and shows them again wherever the caret is, so you can see and change them.
A link's destination shows while the caret is in the link.

`⌘-click` on a link follows it. A link to `#a-heading` goes to that heading in
the document, whether the anchor is written GitHub's way or keeps the heading's
punctuation. A web link opens in your browser, and a relative link opens the
file it names, starting from the folder the document is saved in. Hold `⌘` over
a link and the pointer turns into a hand; the link's tooltip shows where it goes.

View › Font picks the writing font from IBM Plex Mono, the default, which comes
with Write, and Menlo, Monaco, PT Mono and SF Mono, which come with macOS.
Write remembers the choice.

The text size runs from 50% to 300% in browser-sized steps. Like the font, it is
one setting for every window, and is remembered for the next launch.

## License

MIT, like Omawrite, which is copyright David Heinemeier Hansson; see `LICENSE`.

The IBM Plex Mono font is bundled under the SIL Open Font License 1.1; see
`fonts/OFL.txt`. The font is copyright IBM Corp.
