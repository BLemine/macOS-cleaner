import AppKit
import SwiftUI
import XCTest
@testable import MacCleaner

@MainActor
final class JunkFilesTableTests: XCTestCase {
    func test_large_result_set_only_creates_visible_rows() throws {
        let items = fixtures(count: 100_000)
        let input = JunkFilesTable(items: items, revision: 1, searchText: "", selectedIDs: [], isCleaning: false, toggleSelection: { _ in })
        let hosting = NSHostingView(rootView: input)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(findScroll(in: hosting))
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        table.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.numberOfRows, 100_000)
        XCTAssertFalse(table.usesAutomaticRowHeights)
        var realized = 0
        table.enumerateAvailableRowViews { _, _ in realized += 1 }
        XCTAssertGreaterThan(realized, 0)
        XCTAssertLessThan(realized, 100, "Rows must be reused, not all materialized")
        table.scrollRowToVisible(90_000)
        table.layoutSubtreeIfNeeded()
        XCTAssertTrue(NSLocationInRange(90_000, table.rows(in: table.visibleRect)))
        realized = 0
        table.enumerateAvailableRowViews { _, _ in realized += 1 }
        XCTAssertLessThan(realized, 100)
    }

    func test_selection_updates_do_not_reload_results_and_search_uses_paths() {
        let items = fixtures(count: 10_000)
        let coordinator = JunkFilesTable.Coordinator()
        let table = ReloadRecordingTable()
        table.addTableColumn(NSTableColumn(identifier: .init("item")))
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.update(JunkFilesTable(items: items, revision: 1, searchText: "", selectedIDs: [], isCleaning: false, toggleSelection: { _ in }), table: table)
        let reloads = table.reloads
        coordinator.update(JunkFilesTable(items: items, revision: 1, searchText: "", selectedIDs: [items[0].id], isCleaning: true, toggleSelection: { _ in }), table: table)
        XCTAssertEqual(table.reloads, reloads)
        coordinator.update(JunkFilesTable(items: items, revision: 1, searchText: "/cache/9999/", selectedIDs: [], isCleaning: false, toggleSelection: { _ in }), table: table)
        XCTAssertEqual(coordinator.rows.map(\.id), [items[9999].id])
    }

    func test_bulk_selection_keeps_hidden_selections_and_deselects_all() {
        let model = JunkFilesViewModel()
        let items = fixtures(count: 10_000)
        model.loadPreviewItems(items)
        model.toggleSelection(for: items[0].id)
        model.selectItems(Array(items[5000...]))
        XCTAssertEqual(model.selectedItemIDs.count, 5001)
        model.selectItems(Array(items[5000...]))
        XCTAssertEqual(model.selectedItemIDs.count, 5001)
        model.deselectAll()
        XCTAssertTrue(model.selectedItemIDs.isEmpty)
        XCTAssertEqual(model.totalSelectedBytes, 0)
    }

    func test_scan_merges_batches_and_flushes_final_results_in_size_order() async throws {
        let items = fixtures(count: 400)
        let model = JunkFilesViewModel(scanner: BatchedScanner(items: items))
        model.startScan()
        let deadline = ContinuousClock.now + .seconds(3)
        while model.isScanning && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isScanning)
        XCTAssertEqual(model.items.map(\.sizeInBytes), (0..<400).reversed().map(Int64.init))
        XCTAssertEqual(model.items.count, 400)
        XCTAssertGreaterThanOrEqual(model.itemsRevision, 3)
    }

    private func fixtures(count: Int) -> [CleanableItem] {
        (0..<count).map { CleanableItem(name: "entry-\($0)", path: "/cache/\($0)/file.data", sizeInBytes: Int64($0), category: .junkFiles) }
    }

    private func findScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = findScroll(in: child) { return scroll }
        }
        return nil
    }
}

@MainActor
private final class ReloadRecordingTable: NSTableView {
    var reloads = 0
    override func reloadData() {
        reloads += 1
        super.reloadData()
    }
}

private struct BatchedScanner: MacCleaner.Scanner {
    let items: [CleanableItem]
    func scan() -> AsyncStream<ScanEvent<CleanableItem>> {
        AsyncStream { continuation in
            let worker = Task {
                continuation.yield(.started)
                for item in items.prefix(200) { continuation.yield(.itemFound(item)) }
                try? await Task.sleep(for: .milliseconds(300))
                continuation.yield(.progress(ScanProgress(phase: "Batch", scannedLocations: 1, itemsFound: 200, skippedLocations: 0)))
                for item in items.dropFirst(200) { continuation.yield(.itemFound(item)) }
                continuation.yield(.finished(ScanSummary(itemsFound: items.count, skippedLocations: 0, totalBytes: 79800)))
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in worker.cancel() }
        }
    }
}
