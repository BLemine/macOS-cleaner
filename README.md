# MacCleaner

A macOS 14+ SwiftUI cleaner with asynchronous scanning and confirmed, Trash-only cleanup.

## Categories

- **Junk Files:** individual files in common cache, log, and crash-report locations.
- **Large Apps:** application bundles in `/Applications` and `~/Applications`, sorted by size. Removal uses current filesystem permissions rather than blocking all of `/Applications`.
- **Unused Apps:** application bundles whose Spotlight last-used date is more than 90 days ago. Apps without a last-used date are reported as skipped, never assumed unused. Spotlight metadata can be incomplete or stale; review results before cleanup.
- **Large Caches:** `~/Library/Caches` grouped by top-level folder or file, sorted by size. Folder names are shown as stored on disk; bundle identifiers are not resolved to app display names. Quit the owning app before clearing its cache.

All categories support name/path search, Select Visible, Deselect All, progress, cancellation, and expandable skipped-location details.

## Cleanup and permissions

Scanning never modifies files. Cleanup requires confirmation showing paths and sizes, and uses `FileManager.trashItem`, never permanent deletion. Cleaning disables repeat submissions and rescanning. Successfully moved items disappear immediately; failed items stay selected with per-path errors for retry. The completion message reports how many items moved. Moving items to Trash does not immediately reclaim their disk space.

Read-denied locations include guidance for System Settings → Privacy & Security → Full Disk Access. Restart the app after changing access. Full Disk Access does not grant administrator privileges. Protected items remain unavailable for cleanup: this version does not contain a privileged helper.

## Running

Open `mac-cleaner.xcodeproj`, select the MacCleaner scheme and My Mac, and Run. The Xcode project produces the recommended `.app` bundle. `Package.swift` also supports local builds and tests:

```sh
swift test
```

## Architecture and tests

SwiftUI with MVVM, a shared `Scanner` protocol and incremental `AsyncStream` events. Scanner workers cancel when their consuming streams terminate, and recursive sizing checks cancellation. Scan generations prevent a stopped scan from overwriting a newer scan's state.

Tests cover scanner results, permissions, cache grouping, unused-date filtering, background cancellation, selection, partial cleanup failure and duplicate cleanup requests. Cleanup tests use fake Trash services and do not trash personal files.

## Remaining limitations

- No privileged helper, release signing/notarization, or automatic updates.
- Cache grouping uses folder names, with no ownership database.
- No persisted cleanup history, in-app restore, or configurable age/size filters.
- Sizes are logical file sizes, not guaranteed reclaimable physical disk space.
- No license has been selected.
