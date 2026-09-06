import Foundation

@MainActor
final class JunkFilesViewModel: ObservableObject {
    @Published private(set) var items: [CleanableItem] = [] {
        didSet { itemsRevision &+= 1 }
    }
    private(set) var itemsRevision = 0
    @Published private(set) var selectedItemIDs: Set<UUID> = []
    @Published private(set) var skippedLocations: [SkippedLocation] = []
    @Published private(set) var progress: ScanProgress?
    @Published private(set) var summary: ScanSummary?
    @Published private(set) var isScanning = false
    @Published var isShowingConfirmation = false
    @Published private(set) var lastCleanupError: String?
    @Published private(set) var statusMessage: String?

    private let scanner: any Scanner<CleanableItem>
    private let trashService: any TrashServicing
    @Published private(set) var isCleaning = false
    private var scanGeneration = UUID()
    private var scanTask: Task<Void, Never>?

    init(
        scanner: any Scanner<CleanableItem> = JunkFilesScanner(),
        trashService: any TrashServicing = TrashService()
    ) {
        self.scanner = scanner
        self.trashService = trashService
    }

    var totalSelectedBytes: Int64 {
        guard !selectedItemIDs.isEmpty else { return 0 }
        return items
            .filter { selectedItemIDs.contains($0.id) }
            .reduce(0) { $0 + $1.sizeInBytes }
    }

    var selectedItems: [CleanableItem] {
        items.filter { selectedItemIDs.contains($0.id) }
    }

    deinit {
        scanTask?.cancel()
    }

    func startScan() {
        guard !isCleaning else { return }
        scanGeneration = UUID()
        let generation = scanGeneration
        isScanning = true
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            await self?.scan(generation: generation)
        }
    }

    func cancelScan() {
        guard scanTask != nil else { return }
        scanGeneration = UUID()
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        statusMessage = "Scan stopped."
    }

    private func scan(generation: UUID) async {
        guard generation == scanGeneration, !Task.isCancelled else { return }
        items = []
        selectedItemIDs = []
        skippedLocations = []
        progress = nil
        summary = nil
        lastCleanupError = nil
        statusMessage = nil
        isScanning = true
        var pendingItems: [CleanableItem] = []
        let clock = ContinuousClock()
        var lastUpdate = clock.now

        for await event in scanner.scan() {
            guard generation == scanGeneration, !Task.isCancelled else { return }
            switch event {
            case .started:
                progress = ScanProgress(phase: "Preparing scan", scannedLocations: 0, itemsFound: 0, skippedLocations: 0)
            case .progress(let value):
                if clock.now - lastUpdate >= .milliseconds(250) {
                    flushPendingItems(&pendingItems)
                    progress = value
                    lastUpdate = clock.now
                }
                await Task.yield()
            case .itemFound(let item):
                pendingItems.append(item)

            case .skipped(let location):
                skippedLocations.append(location)
            case .finished(let value):
                flushPendingItems(&pendingItems)
                summary = value
                statusMessage = "Scan finished."
                scanTask = nil
                isScanning = false
            case .cancelled(let value):
                flushPendingItems(&pendingItems)
                summary = value
                statusMessage = "Scan stopped."
                scanTask = nil
                isScanning = false
            case .failed(let message):
                flushPendingItems(&pendingItems)
                lastCleanupError = message
                statusMessage = message
                scanTask = nil
                isScanning = false
            }
        }

        guard generation == scanGeneration else { return }
        scanTask = nil
        isScanning = false
    }

    private func flushPendingItems(_ pendingItems: inout [CleanableItem]) {
        guard !pendingItems.isEmpty else {
            return
        }

        // Both runs are sorted; merging avoids sorting the entire growing scan again.
        let incoming = pendingItems.sorted { $0.sizeInBytes > $1.sizeInBytes }
        pendingItems.removeAll(keepingCapacity: true)
        var merged: [CleanableItem] = []
        merged.reserveCapacity(items.count + incoming.count)
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < items.count && newIndex < incoming.count {
            if items[oldIndex].sizeInBytes >= incoming[newIndex].sizeInBytes {
                merged.append(items[oldIndex])
                oldIndex += 1
            } else {
                merged.append(incoming[newIndex])
                newIndex += 1
            }
        }
        merged.append(contentsOf: items[oldIndex...])
        merged.append(contentsOf: incoming[newIndex...])
        items = merged
    }

    func toggleSelection(for id: UUID) {
        guard !isCleaning else { return }
        if selectedItemIDs.contains(id) {
            selectedItemIDs.remove(id)
        } else {
            selectedItemIDs.insert(id)
        }
    }

    func selectItems(_ visibleItems: [CleanableItem]) {
        guard !isCleaning else { return }
        selectedItemIDs.formUnion(visibleItems.map(\.id))
    }

    func deselectAll() {
        guard !isCleaning else { return }
        selectedItemIDs.removeAll()
    }

    func loadPreviewItems(_ items: [CleanableItem]) {
        self.items = items
    }

    func cleanSelected() async throws {
        guard !isCleaning, !isScanning, !selectedItems.isEmpty else { return }
        isCleaning = true
        defer { isCleaning = false }
        lastCleanupError = nil
        let snapshot = selectedItems
        var failures: [String] = []
        var moved = 0
        for item in snapshot {
            do {
                try await trashService.trashItem(at: URL(fileURLWithPath: item.path))
                items.removeAll { $0.id == item.id }
                selectedItemIDs.remove(item.id)
                moved += 1
            } catch {
                failures.append("\(item.path): \(error.localizedDescription)")
            }
        }
        statusMessage = "Moved \(moved) of \(snapshot.count) items to Trash. Space is reclaimed when Trash is emptied."
        lastCleanupError = failures.isEmpty ? nil : failures.joined(separator: "\n")
        isShowingConfirmation = !failures.isEmpty
    }
}
