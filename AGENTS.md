# Repository instructions for coding agents

## Scope and source of truth

These instructions apply throughout this repository. Follow the user's current task and preserve unrelated changes. Read this file and `README.md` before implementation; inspect the relevant source and tests before editing.

The source code defines current behavior. The files under `docs/superpowers/` describe the original April 2026 design and implementation plan; their statements that categories are placeholders are historical. Do not remove working features to match those older documents.

## Product and current scope

MacCleaner is a native macOS 14+ SwiftUI application for reviewing cleanup candidates and explicitly moving selected items to Trash. Releases are ad hoc signed downloads built by `scripts/release.sh`; they are not Developer ID signed or notarized.

Four categories are connected in `AppView`:

| Category | Behavior |
| --- | --- |
| Junk Files | Enumerates individual files in configured cache, log, and crash-report roots. |
| Large Apps | Finds app bundles in `/Applications` and `~/Applications`, ordered by size; no minimum-size threshold. |
| Unused Apps | Uses Spotlight last-used dates and a 90-day cutoff. Missing metadata is reported as skipped, not interpreted as unused. |
| Large Caches | Groups user caches by top-level folder or file. Names are filesystem names, not resolved app ownership. |

All categories offer search by name/path, Select Visible, Deselect All, scan progress, cancellation, skipped-location details, and confirmation before cleanup.

## Build and test

Work from the repository root on macOS. SwiftPM requires Swift 6.2 or later, as declared by `Package.swift`. The native app targets macOS 14 or later.

```sh
# Unit tests, including compilation of the executable target
swift test

# Native application bundle
xcodebuild -project mac-cleaner.xcodeproj -scheme MacCleaner \
  -configuration Debug -derivedDataPath .derived build CODE_SIGNING_ALLOWED=NO

# Whitespace and patch checks
git diff --check

# Ad hoc signed, universal release zip and checksum in dist/
scripts/release.sh
```

For interactive use, open `mac-cleaner.xcodeproj`, choose the shared `MacCleaner` scheme and My Mac, then Run. The build command above creates `.derived/Build/Products/Debug/MacCleaner.app`.

SwiftPM and Xcode may need compiler-cache access outside the workspace in restricted environments. Follow the tool's permission mechanism when blocked; do not change repository settings merely to conceal an environment failure.

There are no third-party package dependencies currently. Do not introduce a dependency for functionality already reasonably covered by Foundation or SwiftUI.

## Architecture and file map

- `App/`: application entry point, window constraints, category routing, and lifetime of category view models.
- `Models/`: category identifiers, cleanable items, progress, summaries, and skipped paths.
- `Protocols/Scanner.swift`: generic `Sendable` scanner protocol returning `AsyncStream<ScanEvent<Item>>`.
- `Scanners/JunkFilesScanner.swift`: per-file junk enumeration and overlapping-root path deduplication.
- `Scanners/LargeAppsScanner.swift`: shared scanner implementation for large apps, unused apps, and grouped caches, configured by category and scan roots.
- `Services/DirectorySizer.swift`: synchronous recursive sizing with cooperative cancellation.
- `Services/PermissionCoordinator.swift`: injectable best-effort read-access checks.
- `Services/TrashService.swift`: injectable asynchronous wrapper around `FileManager.trashItem`, `FinderTrashService` (Finder Apple Event for items needing administrator authorization), and the `TrashAccessChecking` preflight.
- `ViewModels/JunkFilesViewModel.swift`: junk scan batching, merging sorted results, selection, and cleanup state.
- `ViewModels/LargeAppsViewModel.swift`: shared view model used by all three other categories.
- `Views/JunkFiles/` and `Views/LargeApps/`: category presentation, selection controls, and confirmation sheets. `LargeAppsView` accepts category-specific title and detail text.
- `Views/JunkFiles/JunkFilesTable.swift`: native reusable AppKit rows with fixed heights; filters only on result or query changes and refreshes selection only for visible rows.
- `Tests/MacCleanerTests/`: XCTest suites with temporary filesystem fixtures and fake cleanup services.

Placeholder view and view-model files remain in the repository but are not used for the four routed categories. Do not assume their existence means a feature is unimplemented.

The Xcode project uses explicit file references and source build entries. When adding or moving production Swift files, update `mac-cleaner.xcodeproj/project.pbxproj` as needed and verify the native build as well as SwiftPM. SwiftPM discovers files under its target directories automatically. Tests currently run through SwiftPM.

## Cleanup safety invariants

1. Scans must remain read-only. Never perform cleanup as a side effect of scanning, navigation, search, or selection.
2. The app must require explicit confirmation with full paths and sizes before moving files.
3. Production cleanup must use Trash through `TrashServicing`. Never substitute `removeItem`, `rm`, or a permanent-deletion fallback.
4. Do not silently broaden scan roots or cleanup scope. App removal currently moves the bundle only; it is not an app-support-file uninstaller.
5. Do not classify missing Spotlight metadata as evidence that an app is unused.
6. Keep permission failures visible. Full Disk Access and administrator access are distinct, and the app currently has no privileged helper. For app and cache items that need administrator access, `LargeAppsViewModel` routes cleanup through `FinderTrashService`, which asks Finder to move the item to Trash so Finder handles authorization. Never collect passwords in the app or substitute `rm`/`sudo`.
7. Never promise physical disk space reclaimed from logical byte totals or from merely moving items to Trash.
8. Preserve partial-success handling: remove successful rows, keep failures selected, and show per-path errors. Do not restore already-trashed rows after a later item fails.
9. Keep cleanup non-reentrant and prevent rescanning in that category while its cleanup is running.

During development, do not trash the user's real applications, caches, logs, or other files to prove a feature works. Use fake `TrashServicing` implementations for unit tests. Test teardown may delete only temporary fixtures the test itself created. If a real Trash integration test is needed, use clearly identified disposable fixtures and the authorization required by the active tools. Never empty the user's Trash.

## Concurrency and state

- Keep observable UI state on `@MainActor`.
- Keep blocking filesystem work off the main actor. Existing scanner and Trash workers use detached tasks.
- Retain worker cancellation wiring through `AsyncStream.Continuation.onTermination`.
- Check cancellation inside long enumeration/sizing loops, not only between roots.
- Preserve scan-generation guards so cancelled or replaced scans cannot overwrite a newer scan's state.
- Keep results ordered by descending size. Junk scanning throttles result publication and merges sorted batches to reduce repeated UI updates. Preserve table virtualization and avoid full-list reloads for selection/progress changes.
- Snapshot the selected items before awaiting cleanup; selection changes must not change the in-flight operation.
- Use injected scanners, permission coordinators, directory sizers, last-used providers, and Trash services for deterministic tests.
- Avoid adding `@unchecked Sendable` to production code to silence concurrency errors; establish actual safe ownership or synchronization instead.

## Testing expectations

For behavior changes, add focused regression tests and run `swift test`. For production source or Xcode project changes, also build the native app. Documentation-only edits normally need content verification and `git diff --check`, not a full build.

Existing regression coverage includes grouping hidden file sizes within a cache folder, unknown/recent/old metadata dates, consumer-to-worker cancellation, immediate stop, partial cleanup failure, and repeated cleanup requests. Preserve these cases when refactoring.

Prefer bounded, deterministic async tests with expectations or controlled collaborators. Avoid arbitrary long sleeps and unbounded polling. Temporary fixtures should have unique directories and explicit teardown.

For UI changes, verify the affected flow in the running app when tools are available: navigation, scan, search, selection, confirmation, and cancellation. Dismiss the confirmation instead of moving personal files. A passing unit suite with mock Trash services does not prove real filesystem Trash operations work end to end; say exactly what was validated.

## Known limitations to keep explicit

- No privileged helper, public-release signing/notarization, or automatic updater.
- No persisted cleanup history, in-app restore, or configurable size/age filters.
- Cache owners are not resolved to friendly application identities.
- Some nested enumeration failures are not reported; sizes may be incomplete for inaccessible trees.
- Sizes represent logical bytes, not guaranteed reclaimable disk allocation.
- The unused-app cutoff is initialized with the scanner, rather than recomputed for every scan.
- Cleanup locks are per category, not a global cross-category transaction.
- No license has been selected; do not choose one on the user's behalf.

Do not describe these as implemented without changing and verifying the relevant behavior.

## Change discipline and handoff

Keep changes focused and use existing Swift naming and formatting. Prefer small, testable services over filesystem logic in views. Preserve native semantic colors, text selection for paths, and accessible control labels.

Keep `README.md` synchronized with user-visible behavior and verified limitations. Keep this file and `CLAUDE.md` aligned when architecture or commands change. Do not commit `.build`, `.derived`, `.derived-release`, `dist`, personal filesystem reports, credentials, or editor state.

Before handing off, review `git diff`, run the appropriate checks, and report changes, verification, and remaining limitations. Commit or push only when requested. Do not claim an app is ready for public distribution based solely on a Debug build.
