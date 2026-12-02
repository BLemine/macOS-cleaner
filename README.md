# MacCleaner

A macOS 14+ SwiftUI cleaner with asynchronous scanning and confirmed, Trash-only cleanup.

## Install

Download `MacCleaner-<version>.zip` from the [Releases](https://github.com/BLemine/macOS-cleaner/releases) page, unzip it, and move `MacCleaner.app` to `/Applications`. Requires macOS 14 or later on Apple silicon or Intel.

MacCleaner is free and is not signed with an Apple Developer ID or notarized, so macOS blocks it the first time:

1. Open MacCleaner. When macOS says it "could not verify" MacCleaner, click **Done**, not Move to Trash.
2. Open System Settings → Privacy & Security and scroll all the way down to the **Security** section. Next to *"MacCleaner" was blocked to protect your Mac*, click **Open Anyway**. This button appears for about an hour after the blocked launch; if it is missing, open MacCleaner again first.
3. Enter your password or use Touch ID, then click **Open Anyway** in the final dialog. MacCleaner launches, and later launches open normally. You do not need to return to System Settings.

Alternatively, remove the download quarantine in Terminal: `xattr -dr com.apple.quarantine /Applications/MacCleaner.app`.

To check the download, compare `shasum -a 256 MacCleaner-<version>.zip` with the `.sha256` file published with the release. Because the app is signed ad hoc, macOS may ask again for permission to control Finder after you install a new version.

## Categories

- **Junk Files:** individual files in common cache, log, and crash-report locations.
- **Large Apps:** application bundles in `/Applications` and `~/Applications`, sorted by size, with no minimum-size cutoff. Removal uses current filesystem permissions rather than blocking all of `/Applications`. It moves the app bundle only; it does not find or remove associated support files.
- **Unused Apps:** application bundles whose Spotlight last-used date is more than 90 days ago. Apps without a last-used date are reported as skipped, never assumed unused. Spotlight metadata can be incomplete or stale; review results before cleanup.
- **Large Caches:** `~/Library/Caches` grouped by top-level folder or file, sorted by size. Folder names are shown as stored on disk; bundle identifiers are not resolved to app display names. Quit the owning app before clearing its cache.

All categories support name/path search, Select Visible, Deselect All, progress, cancellation, and expandable skipped-location details. Junk Files uses a native table with reusable, fixed-height rows for large scans. Long paths are truncated in the list, available in a tooltip and as selectable text, and shown in full in cleanup confirmation.

## Cleanup and permissions

Scanning never modifies files. Cleanup requires confirmation showing paths and sizes, and uses `FileManager.trashItem`, never permanent deletion. Cleaning disables repeat submissions and rescanning in that category. Successfully moved items disappear immediately; failed items stay selected with per-path errors for retry. The completion message reports how many items moved. Moving items to Trash does not immediately reclaim their disk space.

Reported read-denied locations include guidance for System Settings → Privacy & Security → Full Disk Access. Restart the app after changing access. Full Disk Access does not grant administrator privileges.

In Large Apps, Unused Apps, and Large Caches, items your account cannot move (for example root-owned apps installed by a `.pkg`) are marked **Admin Password Required**. For those, MacCleaner asks Finder to move the item to Trash with an Apple Event; Finder shows its own administrator password prompt, and MacCleaner never sees the password. A direct move that fails for permission reasons is retried once the same way. The first time, macOS asks whether MacCleaner may control Finder (System Settings → Privacy & Security → Automation). If that is denied or the password prompt is cancelled, the item stays selected with the error, and **Show in Finder** reveals the failed items so you can move them manually. Junk Files does not use Finder and never asks for a password. This version does not contain a privileged helper.

## Running

Use macOS 14 or later. SwiftPM builds and tests require a Swift 6.2 or later toolchain. Open `mac-cleaner.xcodeproj`, select the MacCleaner scheme and My Mac, and Run. The Xcode project produces the recommended `.app` bundle. `Package.swift` also supports local builds and tests:

```sh
swift test
```

## Releasing

```sh
scripts/release.sh
```

The script runs the tests, builds a universal (Apple silicon and Intel) Release with Xcode, signs it ad hoc, and writes `dist/MacCleaner-<version>.zip` with a SHA-256 checksum file. Set `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) in the Xcode target before building a new version. Upload both files to a GitHub Release with the install steps above. `dist/` and `.derived-release/` are ignored by Git.

## App icon

The supplied logo is preserved in `Resources/AppIconSource.png`. The transparent version is `Resources/AppIconTransparent.png`, with the exterior white background removed and about 9% padding on each side. Regenerate it and all icon sizes with `python3 scripts/generate_app_icon.py` (requires Pillow). The macOS icon sizes live in `Resources/Assets.xcassets/AppIcon.appiconset`; the Xcode target compiles them as `AppIcon` for the application bundle. At launch, the app also explicitly sets its running application icon from the compiled `AppIcon.icns` so the Dock does not rely on an older development build's cached icon. The standalone SwiftPM executable does not have a macOS app-bundle icon.

## Architecture and tests

SwiftUI with MVVM, a shared `Scanner` protocol and incremental `AsyncStream` events. Scanner workers cancel when their consuming streams terminate, and recursive sizing checks cancellation. Scan generations prevent a stopped scan from overwriting a newer scan's state.

Tests cover scanner results, permissions, cache grouping, unused-date filtering, background cancellation, selection, partial cleanup failure and duplicate cleanup requests. Cleanup tests use fake Trash services and do not trash personal files.

The current verification includes 30 passing unit tests, a successful Xcode Debug build, a 100,000-item table virtualization check, and manual checks of scanning, scrolling, search, selection, and confirmation. Real Trash operations and privileged removal have not been validated end to end.

## Remaining limitations

- No privileged helper, Developer ID signing/notarization, or automatic updates. Releases are signed ad hoc, so Gatekeeper requires approval on first launch. If Developer ID signing and Hardened Runtime are enabled later, the `com.apple.security.automation.apple-events` entitlement is required, or Finder-mediated removal will fail.
- Finder asks for a password separately for each item that needs administrator access.
- The Finder path is covered by unit tests with fake services and was checked manually once, by moving a root-owned app to Trash after Finder's password prompt. The Automation-denied and cancelled-prompt paths have not been checked manually.
- Cache grouping uses folder names, with no ownership database.
- No persisted cleanup history, in-app restore, or configurable age/size filters.
- Sizes are logical file sizes, not guaranteed reclaimable physical disk space.
- Scans are best-effort: some nested enumeration errors are not reported, and directory sizes can be incomplete when contents are inaccessible.
- The unused-app cutoff is calculated when its scanner is created. Restart the app to refresh it after leaving the app open for an extended period.

## License

MacCleaner is released under the [MIT License](LICENSE).
