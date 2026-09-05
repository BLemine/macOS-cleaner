import Foundation

struct LargeAppsScanner: Scanner {
    typealias Item = CleanableItem

    let scanRoots: [URL]
    let category: CleanerCategory
    let unusedBefore: Date
    let lastUsedDate: @Sendable (URL) -> Date?
    private let directorySizer: DirectorySizing
    private let permissionCoordinator: PermissionCoordinating

    init(
        scanRoots: [URL] = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications")],
        category: CleanerCategory = .largeApps,
        unusedBefore: Date = Date().addingTimeInterval(-90 * 24 * 60 * 60),
        lastUsedDate: @escaping @Sendable (URL) -> Date? = { NSMetadataItem(url: $0)?.value(forAttribute: "kMDItemLastUsedDate") as? Date },
        directorySizer: DirectorySizing? = nil,
        permissionCoordinator: PermissionCoordinating? = nil
    ) {
        self.scanRoots = scanRoots
        self.category = category
        self.unusedBefore = unusedBefore
        self.lastUsedDate = lastUsedDate
        self.directorySizer = directorySizer ?? DirectorySizer()
        self.permissionCoordinator = permissionCoordinator ?? PermissionCoordinator()
    }

    func scan() -> AsyncStream<ScanEvent<CleanableItem>> {
        AsyncStream { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                continuation.yield(.started)

                var itemsFound = 0
                var skippedLocations = 0
                var totalBytes: Int64 = 0
                var scannedLocations = 0

                for root in scanRoots {
                    guard !Task.isCancelled else {
                        continuation.yield(.cancelled(ScanSummary(
                            itemsFound: itemsFound,
                            skippedLocations: skippedLocations,
                            totalBytes: totalBytes
                        )))
                        continuation.finish()
                        return
                    }

                    switch permissionCoordinator.validateReadAccess(to: root) {
                    case .denied(let reason):
                        skippedLocations += 1
                        continuation.yield(.skipped(SkippedLocation(path: root.path, reason: reason)))
                        continue
                    case .allowed:
                        break
                    }

                    let resourceKeys: Set<URLResourceKey> = [
                        .isDirectoryKey,
                        .isApplicationKey,
                        .isSymbolicLinkKey,
                        .nameKey
                    ]

                    guard let enumerator = FileManager.default.enumerator(
                        at: root,
                        includingPropertiesForKeys: Array(resourceKeys),
                        options: [.skipsHiddenFiles, .skipsPackageDescendants],
                        errorHandler: { _, _ in true }
                    ) else {
                        skippedLocations += 1
                        continuation.yield(.skipped(SkippedLocation(path: root.path, reason: "Unable to enumerate location.")))
                        continue
                    }

                    while let url = enumerator.nextObject() as? URL {
                        guard !Task.isCancelled else {
                            continuation.yield(.cancelled(ScanSummary(
                                itemsFound: itemsFound,
                                skippedLocations: skippedLocations,
                                totalBytes: totalBytes
                            )))
                            continuation.finish()
                            return
                        }

                        do {
                            let values = try url.resourceValues(forKeys: resourceKeys)
                            if values.isSymbolicLink == true {
                                continue
                            }

                            guard values.isDirectory == true || category == .largeCaches else {
                                continue
                            }

                            guard category == .largeCaches || values.isApplication == true || url.pathExtension == "app" else {
                                continue
                            }

                            enumerator.skipDescendants()
                            if category == .unusedApps {
                                guard let lastUsed = lastUsedDate(url) else {
                                    skippedLocations += 1
                                    continuation.yield(.skipped(SkippedLocation(path: url.path, reason: "Last-used date unavailable; app was not classified as unused.")))
                                    continue
                                }
                                guard lastUsed < unusedBefore else { continue }
                            }
                            let standardizedURL = url.standardizedFileURL
                            let size = try directorySizer.sizeOfItem(at: standardizedURL)

                            itemsFound += 1
                            totalBytes += size

                            continuation.yield(.itemFound(CleanableItem(
                                name: category == .largeCaches ? standardizedURL.lastPathComponent : standardizedURL.deletingPathExtension().lastPathComponent,
                                path: standardizedURL.path,
                                sizeInBytes: size,
                                category: category,
                                sourceRoot: root.path
                            )))

                            continuation.yield(.progress(ScanProgress(
                                phase: "Scanning items (\(itemsFound) found)",
                                scannedLocations: scannedLocations,
                                itemsFound: itemsFound,
                                skippedLocations: skippedLocations
                            )))

                            enumerator.skipDescendants()
                        } catch {
                            skippedLocations += 1
                            continuation.yield(.skipped(SkippedLocation(path: url.path, reason: error.localizedDescription)))
                            continue
                        }
                    }

                    scannedLocations += 1
                }

                continuation.yield(.finished(ScanSummary(
                    itemsFound: itemsFound,
                    skippedLocations: skippedLocations,
                    totalBytes: totalBytes
                )))
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in worker.cancel() }
        }
    }
}
