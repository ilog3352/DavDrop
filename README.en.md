<div align="center">

<img src="docs/images/icon.png" width="112" alt="DavDrop icon">

# DavDrop

**A native macOS WebDAV client for shipping front-end builds**

Drop your build folder on the window to upload it. Turn on Safe Replace to update live files only after everything has arrived.

[![Download](https://img.shields.io/github/v/release/ilog3352/DavDrop?label=download&color=0a7aff)](https://github.com/ilog3352/DavDrop/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-555)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
[![MIT](https://img.shields.io/badge/license-MIT-555)](./LICENSE)

[简体中文](./README.md) · English

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/main-dark.png">
  <img src="docs/images/main-light.png" width="800" alt="DavDrop uploading a dist folder to production">
</picture>

</div>

> The app's interface is currently in Chinese only.

## Why DavDrop

- **No half-finished deploys.** With Safe Replace on, files go to a temporary folder on the server first and replace the live ones only after every upload succeeds. If the switch fails, the originals are restored.
- **No wrong-server mistakes.** Mark each connection as test, staging or production. Production shows a red tag next to the title, and delete confirmations name the environment.
- **Pages never go live before their assets.** `index.html` is always uploaded last.
- **Small.** Built with Swift, SwiftUI and AppKit, with no third-party dependencies. The download is about 2 MB.

## Drop to upload

<img src="docs/images/upload.gif" width="720" alt="Dropping a dist folder on the window and uploading it">

- Drag files or folders from Finder, or paste them with `⌘V`. While you drag, DavDrop shows which folder they will go to.
- Uploads 8 files at a time by default (2, 4, 8 or 12), and retries after network errors.
- Shows live progress and speed. Cancel at any time, see why a file failed, and retry the failed ones in one click.
- Skips files such as `.DS_Store` and `.git`. You can edit the ignore list.

## Bookmarks

<img src="docs/images/bookmarks.png" width="720" alt="Bookmarks with environment tags">

- Paste a URL and press Return to connect, or save it as a bookmark and drag to reorder.
- Hold `⌘` or `⇧` to select several, then copy their addresses or delete them. Press `⌘Z` to undo a deletion.
- Passwords are stored in the macOS Keychain.
- Open more windows with `⌘N` to work on several servers at once.

## Remote files, the Finder way

- Folders expand in place, and also open when you hover over them while dragging.
- Drag within the list to move files, or hold `⌥` to copy. Press `Return` to rename.
- Create folders, download, delete, filter, and sort by name, size or date.
- Follows the system's light and dark appearance.

## Install

1. Download the latest zip from [Releases](https://github.com/ilog3352/DavDrop/releases/latest), unzip it, and drag `DavDrop.app` to Applications.
2. DavDrop is not notarized by Apple yet, so macOS may block the first launch. Open System Settings › Privacy & Security and click **Open Anyway** near the bottom, or run:

   ```bash
   xattr -dr com.apple.quarantine /Applications/DavDrop.app
   ```

Requires macOS 14 or later on a Mac with Apple silicon.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘O` | Open a connection |
| `⌘N` | New window |
| `⌘B` | Switch between bookmarks and remote files |
| `⇧⌘B` | Bookmark the current connection |
| `⌘U` | Choose files or folders to upload |
| `⌘V` / `⇧⌘V` | Upload files copied in Finder |
| `⇧⌘D` | Download the selection |
| `⇧⌘N` | New folder |
| `⌘R` | Refresh |
| `⌘↑` / `⌘↓` | Go up / open the selected folder |
| `→` / `←` | Expand / collapse a folder |
| `⌥⌘E` | Collapse all folders |
| `Return` | Connect (bookmarks) / rename (files) |
| `⌘⌫` | Delete the selection |
| `⌘F` | Search bookmarks / filter files |
| `⌘,` | Settings |

## Build from source

Requires Xcode with Swift 6.

```bash
git clone https://github.com/ilog3352/DavDrop.git
cd DavDrop
bash scripts/build-app.sh
```

The app is created at `dist/DavDrop.app`.

No server at hand? This starts a test server that only your Mac can reach. Then connect DavDrop to `http://127.0.0.1:8090/`:

```bash
python3 scripts/test-webdav.py
```

## Feedback

Found a problem or have an idea? [Open an issue](https://github.com/ilog3352/DavDrop/issues). If DavDrop helps you, a star helps others find it.

## License

[MIT](./LICENSE)
