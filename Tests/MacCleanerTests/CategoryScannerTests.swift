import Foundation
import XCTest
@testable import MacCleaner

final class CategoryScannerTests: XCTestCase {
    func test_cache_groups_include_hidden_files_without_child_rows() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let group = root.appending(path: "com.example.app")
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(repeating: 0, count: 10).write(to: group.appending(path: "data"))
        try Data(repeating: 0, count: 20).write(to: group.appending(path: ".hidden"))
        var found: [CleanableItem] = []
        for await event in LargeAppsScanner(scanRoots: [root], category: .largeCaches).scan() {
            if case .itemFound(let item) = event { found.append(item) }
        }
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.sizeInBytes, 30)
        XCTAssertEqual(found.first?.name, "com.example.app")
        XCTAssertEqual(found.first?.category, .largeCaches)
    }

    func test_unused_apps_excludes_recent_and_unknown_dates() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        for name in ["Old.app", "Recent.app", "Unknown.app"] {
            try FileManager.default.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let scanner = LargeAppsScanner(scanRoots: [root], category: .unusedApps,
            unusedBefore: Date(timeIntervalSince1970: 100), lastUsedDate: { url in
                switch url.lastPathComponent {
                case "Old.app": Date(timeIntervalSince1970: 50)
                case "Recent.app": Date(timeIntervalSince1970: 150)
                default: nil
                }
            })
        var found: [CleanableItem] = []
        var skipped: [SkippedLocation] = []
        for await event in scanner.scan() {
            if case .itemFound(let item) = event { found.append(item) }
            if case .skipped(let item) = event { skipped.append(item) }
        }
        XCTAssertEqual(found.map(\.name), ["Old"])
        XCTAssertEqual(skipped.count, 1)
        XCTAssertTrue(skipped.first?.path.hasSuffix("Unknown.app") == true)
    }
}

private final class CancellationSizer: DirectorySizing, @unchecked Sendable {
    let started: XCTestExpectation
    let stopped: XCTestExpectation
    init(started: XCTestExpectation, stopped: XCTestExpectation) {
        self.started = started
        self.stopped = stopped
    }
    func sizeOfItem(at url: URL) throws -> Int64 {
        started.fulfill()
        let deadline = Date().addingTimeInterval(3)
        while !Task.isCancelled && Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
        if Task.isCancelled { stopped.fulfill() }
        try Task.checkCancellation()
        return 0
    }
}

extension CategoryScannerTests {
    func test_cancelling_consumer_stops_background_size_work() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appending(path: "App.app"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let started = expectation(description: "Sizing started")
        let stopped = expectation(description: "Sizing cancelled")
        let scanner = LargeAppsScanner(scanRoots: [root], directorySizer: CancellationSizer(started: started, stopped: stopped))
        let consumer = Task { for await _ in scanner.scan() {} }
        await fulfillment(of: [started], timeout: 2)
        consumer.cancel()
        await fulfillment(of: [stopped], timeout: 2)
        await consumer.value
    }
}
