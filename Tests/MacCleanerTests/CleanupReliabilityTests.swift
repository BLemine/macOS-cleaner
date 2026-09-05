import Foundation
import XCTest
@testable import MacCleaner

@MainActor
final class CleanupReliabilityTests: XCTestCase {
    func test_partial_failure_keeps_only_failed_items_selected() async throws {
        let good = CleanableItem(name: "good", path: "/tmp/good", sizeInBytes: 1, category: .junkFiles)
        let bad = CleanableItem(name: "bad", path: "/tmp/bad", sizeInBytes: 1, category: .junkFiles)
        let model = JunkFilesViewModel(trashService: FailingTrash())
        model.loadPreviewItems([bad, good])
        model.toggleSelection(for: good.id)
        model.toggleSelection(for: bad.id)
        try await model.cleanSelected()
        XCTAssertEqual(model.items, [bad])
        XCTAssertEqual(model.selectedItemIDs, [bad.id])
        XCTAssertTrue(model.lastCleanupError?.contains("/tmp/bad") == true)
        XCTAssertFalse(model.isCleaning)
    }

    func test_duplicate_cleanup_is_ignored() async throws {
        let service = PausingTrash()
        let model = JunkFilesViewModel(trashService: service)
        let item = CleanableItem(name: "a", path: "/tmp/a", sizeInBytes: 1, category: .junkFiles)
        model.loadPreviewItems([item])
        model.toggleSelection(for: item.id)
        let first = Task { try await model.cleanSelected() }
        while !model.isCleaning { await Task.yield() }
        try await model.cleanSelected()
        try await first.value
        let calls = await service.calls
        XCTAssertEqual(calls, 1)
    }

    func test_stop_immediately_prevents_pending_scan_from_starting() async {
        let model = JunkFilesViewModel()
        model.startScan()
        model.cancelScan()
        await Task.yield()
        XCTAssertFalse(model.isScanning)
        XCTAssertTrue(model.items.isEmpty)
    }
}

private struct FailingTrash: TrashServicing {
    func trashItem(at url: URL) async throws {
        if url.lastPathComponent == "bad" { throw CocoaError(.fileWriteNoPermission) }
    }
}

private actor PausingTrash: TrashServicing {
    var calls = 0
    func trashItem(at url: URL) async throws {
        calls += 1
        try await Task.sleep(for: .milliseconds(30))
    }
}
