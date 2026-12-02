# Claude contributor guide for MacCleaner

## Shared repository instructions

Read and follow the root `AGENTS.md` as the canonical repository guide. Claude Code can import it directly:

@AGENTS.md

This file adds a practical task workflow. It does not replace the cleanup invariants, concurrency requirements, or test expectations in `AGENTS.md`. When changing shared guidance, update the canonical file first and keep the details here consistent.

## Start a task

1. Read the user's requested scope and `README.md`.
2. Check `git status --short` and inspect existing changes. Preserve work that is unrelated to your task.
3. Locate relevant code with `rg` or `rg --files` and read the corresponding tests.
4. Check both `Package.swift` and the Xcode project when adding source files or changing build configuration.
5. Treat `docs/superpowers/` as historical planning context. The current app already routes all four categories to working implementations.

Do not create speculative features or treat a list of known limitations as authorization to implement them all. For an implementation request, carry the requested change through appropriate validation rather than stopping at a proposed plan.

## Commands and outputs

From the repository root:

```sh
swift test
xcodebuild -project mac-cleaner.xcodeproj -scheme MacCleaner \
  -configuration Debug -derivedDataPath .derived build CODE_SIGNING_ALLOWED=NO
git diff --check
git status --short
scripts/release.sh   # ad hoc signed release zip in dist/
```

SwiftPM needs Swift 6.2 or later. The deployment target is macOS 14+. The shared native scheme is `MacCleaner`; the Debug bundle is `.derived/Build/Products/Debug/MacCleaner.app`.

Use the Xcode bundle for manual app checks. A SwiftPM test build and a native Xcode build exercise different source-file discovery paths, so run both when production files or project membership change. Do not edit generated build outputs.

## Choose the right implementation layer

| Change | Primary location | Validation focus |
| --- | --- | --- |
| Junk locations or file discovery | `JunkFilesScanner` | Temporary roots, overlap deduplication, skipped paths |
| App discovery, unused dates, cache grouping | `LargeAppsScanner` | Category-specific results, injected dates, size calculation |
| Filesystem sizing | `DirectorySizer` | Nested contents, errors, cooperative cancellation |
| Access checks | `PermissionCoordinator` and relevant view model | Denied access and accurate user explanation |
| Cleanup | `TrashService` and category view models | Fake services, partial success, repeated requests |
| Search, selection, confirmation | Category views and view models; `JunkFilesTable` for the native junk list | Visible selection, totals, disabled states, full paths, row reuse with large result sets |
| Category navigation | `AppView` | Correct scanner configuration and cancellation on leaving |

`LargeAppsScanner`, `LargeAppsViewModel`, and `LargeAppsView` are also used for Unused Apps and Large Caches. Audit all three modes before changing shared behavior or app-specific wording. A cache folder should not be described as an application bundle.

## Working safely on filesystem code

Use unique temporary fixtures under the system temporary directory. Cleanup tests should inject a fake `TrashServicing`; they must not call production cleanup on the user's actual paths.

When manually checking the app, scanning is read-only. It is appropriate to inspect search and selection and open the confirmation sheet, then cancel it. Opening the sheet is not evidence that real Trash operations work. Do not click Move to Trash on personal files for testing, and never empty Trash.

Keep the distinction between read access, filesystem deletability, and elevated privileges clear. A preflight permission check is not a guarantee that the eventual move succeeds. Preserve runtime error handling even if the preflight passes.

Do not introduce shell-based deletion, privilege escalation workarounds, automatic app-support cleanup, or assumptions that all cache contents are disposable. The approved route for items needing administrator access is `FinderTrashService`, where Finder performs its own authorization; tests must inject a fake for it. A privileged helper is a separate architectural feature and is absent today.

## Async regression checklist

When changing scans or cleanup, verify the relevant cases:

- Stop immediately after starting a scan.
- Stop while recursive sizing is running.
- Start a replacement scan without stale results changing its state.
- Switch away from a scanning category.
- Keep missing last-used dates out of unused-app candidates.
- Group cache children into one top-level result rather than duplicate rows.
- Handle success followed by failure, and failure followed by success, during cleanup.
- Ignore a repeated cleanup call while the first is awaiting work.
- Retain failed selections for retry and remove only successful items.

Add targeted tests when the changed behavior affects a case; do not manufacture tests that merely repeat implementation statements. Use controlled collaborators to establish state before assertions.

## Documentation and completion

Update `README.md` when behavior, commands, or limitations change. Avoid claiming full app uninstallation: the current implementation removes bundles only. Avoid equating logical file sizes with disk space reclaimed. Report scan omissions and the fixed-at-creation unused cutoff accurately until they are changed.

A completion message should briefly state:

- What changed and the user-visible effect.
- Which tests/builds/manual checks actually passed.
- Anything not verified, especially real Trash integration or privileged removal.
- Whether changes are uncommitted, committed, or pushed, when relevant.

Do not commit or push unless the user requests it. Keep build artifacts and personal scan data out of Git. Documentation-only changes need a consistency and diff check; they do not require repeating the full test suite.
