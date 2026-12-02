import Foundation
import XCTest
@testable import MacCleaner

@MainActor
final class LargeAppsViewModelTests: XCTestCase {
    func test_items_remain_sorted_by_size_descending() async {
        let small = CleanableItem(name: "Small", path: "/Applications/Small.app", sizeInBytes: 1024, category: .largeApps)
        let large = CleanableItem(name: "Large", path: "/Applications/Large.app", sizeInBytes: 4096, category: .largeApps)

        let scanner = MockLargeAppsScanner(events: [
            .started,
            .itemFound(small),
            .itemFound(large),
            .finished(.init(itemsFound: 2, skippedLocations: 0, totalBytes: 5120))
        ])

        let viewModel = LargeAppsViewModel(
            scanner: scanner,
            trashService: RecordingLargeAppsTrashService(),
            privilegedTrashService: RecordingLargeAppsTrashService()
        )
        viewModel.startScan()

        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(viewModel.items.map(\.name), ["Large", "Small"])
    }

    func test_cleanup_routes_admin_items_through_privileged_service() async throws {
        let userApp = app("User")
        let rootApp = app("Root")
        let direct = RoutingTrash()
        let privileged = RoutingTrash()
        let model = await scannedModel(
            items: [userApp, rootApp],
            direct: direct,
            privileged: privileged,
            access: [rootApp.path: .requiresAdministrator]
        )
        model.toggleSelection(for: userApp.id)
        model.toggleSelection(for: rootApp.id)

        XCTAssertTrue(model.canCleanSelected)
        XCTAssertEqual(model.administratorSelectedItems, [rootApp])
        XCTAssertNotNil(model.administratorExplanation)

        try await model.cleanSelected()

        let directPaths = await direct.paths
        let privilegedPaths = await privileged.paths
        XCTAssertEqual(directPaths, [userApp.path])
        XCTAssertEqual(privilegedPaths, [rootApp.path])
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(model.lastCleanupError)
    }

    func test_direct_permission_failure_retries_through_privileged_service() async throws {
        let protectedApp = app("Protected")
        let direct = RoutingTrash(failing: [protectedApp.path: CocoaError(.fileWriteNoPermission)])
        let privileged = RoutingTrash()
        let model = await scannedModel(items: [protectedApp], direct: direct, privileged: privileged)
        model.toggleSelection(for: protectedApp.id)

        try await model.cleanSelected()

        let privilegedPaths = await privileged.paths
        XCTAssertEqual(privilegedPaths, [protectedApp.path])
        XCTAssertTrue(model.items.isEmpty)
    }

    func test_non_permission_failure_is_not_retried() async throws {
        let item = app("Busy")
        let direct = RoutingTrash(failing: [item.path: CocoaError(.fileNoSuchFile)])
        let privileged = RoutingTrash()
        let model = await scannedModel(items: [item], direct: direct, privileged: privileged)
        model.toggleSelection(for: item.id)

        try await model.cleanSelected()

        let privilegedPaths = await privileged.paths
        XCTAssertTrue(privilegedPaths.isEmpty)
        XCTAssertEqual(model.failedItemPaths, [item.path])
    }

    func test_privileged_failure_keeps_item_selected_with_reveal_path() async throws {
        let rootApp = app("Root")
        let userApp = app("User")
        let privileged = RoutingTrash(failing: [rootApp.path: FinderTrashError.userCancelled])
        let model = await scannedModel(
            items: [rootApp, userApp],
            direct: RoutingTrash(),
            privileged: privileged,
            access: [rootApp.path: .requiresAdministrator]
        )
        model.toggleSelection(for: rootApp.id)
        model.toggleSelection(for: userApp.id)

        try await model.cleanSelected()

        XCTAssertEqual(model.items, [rootApp])
        XCTAssertEqual(model.selectedItemIDs, [rootApp.id])
        XCTAssertEqual(model.failedItemPaths, [rootApp.path])
        XCTAssertTrue(model.lastCleanupError?.contains("cancelled") == true)
        XCTAssertTrue(model.isShowingConfirmation)
    }

    func test_missing_item_blocks_cleanup() async throws {
        let gone = app("Gone")
        let direct = RoutingTrash()
        let model = await scannedModel(
            items: [gone],
            direct: direct,
            privileged: RoutingTrash(),
            access: [gone.path: .unavailable]
        )
        model.toggleSelection(for: gone.id)

        XCTAssertFalse(model.canCleanSelected)
        try await model.cleanSelected()

        let directPaths = await direct.paths
        XCTAssertTrue(directPaths.isEmpty)
        XCTAssertEqual(model.items, [gone])
    }

    private func app(_ name: String) -> CleanableItem {
        CleanableItem(name: name, path: "/Applications/\(name).app", sizeInBytes: 1, category: .largeApps)
    }

    private func scannedModel(
        items: [CleanableItem],
        direct: RoutingTrash,
        privileged: RoutingTrash,
        access: [String: TrashAccess] = [:]
    ) async -> LargeAppsViewModel {
        let events: [ScanEvent<CleanableItem>] = [.started] + items.map { .itemFound($0) }
            + [.finished(.init(itemsFound: items.count, skippedLocations: 0, totalBytes: Int64(items.count)))]
        let model = LargeAppsViewModel(
            scanner: MockLargeAppsScanner(events: events),
            trashService: direct,
            privilegedTrashService: privileged,
            accessChecker: FixedAccessChecker(access: access)
        )
        model.startScan()
        for _ in 0..<1_000 where model.isScanning || model.items.count < items.count {
            await Task.yield()
        }
        XCTAssertEqual(model.items.count, items.count)
        return model
    }
}

final class FileSystemTrashAccessCheckerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "TrashAccess-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Restore write permission on the fixtures this test created so they can be removed.
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try FileManager.default.removeItem(at: root)
    }

    func test_writable_bundle_is_direct() throws {
        let bundle = try makeDirectory("Writable.app", in: root)
        XCTAssertEqual(FileSystemTrashAccessChecker().access(forItemAt: bundle), .direct)
    }

    func test_unwritable_bundle_requires_administrator() throws {
        let bundle = try makeDirectory("Locked.app", in: root)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bundle.path)
        XCTAssertEqual(FileSystemTrashAccessChecker().access(forItemAt: bundle), .requiresAdministrator)
    }

    func test_unwritable_parent_requires_administrator() throws {
        let parent = try makeDirectory("Parent", in: root)
        let file = parent.appending(path: "cache.db")
        try Data([1]).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)
        XCTAssertEqual(FileSystemTrashAccessChecker().access(forItemAt: file), .requiresAdministrator)
    }

    func test_missing_item_is_unavailable() {
        XCTAssertEqual(
            FileSystemTrashAccessChecker().access(forItemAt: root.appending(path: "Missing.app")),
            .unavailable
        )
    }

    func test_permission_errors_are_recognized() {
        XCTAssertTrue(TrashService.isPermissionError(CocoaError(.fileWriteNoPermission)))
        XCTAssertTrue(TrashService.isPermissionError(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
        XCTAssertFalse(TrashService.isPermissionError(CocoaError(.fileNoSuchFile)))
    }

    private func makeDirectory(_ name: String, in parent: URL) throws -> URL {
        let url = parent.appending(path: name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
}

private struct FixedAccessChecker: TrashAccessChecking {
    let access: [String: TrashAccess]

    func access(forItemAt url: URL) -> TrashAccess {
        access[url.path] ?? .direct
    }
}

private actor RoutingTrash: TrashServicing {
    private(set) var paths: [String] = []
    private let failing: [String: any Error]

    init(failing: [String: any Error] = [:]) {
        self.failing = failing
    }

    func trashItem(at url: URL) async throws {
        if let error = failing[url.path] { throw error }
        paths.append(url.path)
    }
}

private struct MockLargeAppsScanner: MacCleaner.Scanner {
    typealias Item = CleanableItem

    let events: [ScanEvent<CleanableItem>]

    func scan() -> AsyncStream<ScanEvent<CleanableItem>> {
        AsyncStream { continuation in
            Task {
                for event in events {
                    continuation.yield(event)
                }
                continuation.finish()
            }
        }
    }
}

private final class RecordingLargeAppsTrashService: TrashServicing, @unchecked Sendable {
    func trashItem(at url: URL) async throws {}
}
