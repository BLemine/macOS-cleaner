import Foundation

@MainActor
final class LargeAppsViewModel: ObservableObject {
    @Published private(set) var items: [CleanableItem] = []
    @Published private(set) var selectedItemIDs: Set<UUID> = []
    @Published private(set) var skippedLocations: [SkippedLocation] = []
    @Published private(set) var progress: ScanProgress?
    @Published private(set) var summary: ScanSummary?
    @Published private(set) var isScanning = false
    @Published var isShowingConfirmation = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastCleanupError: String?

    private let scanner: any Scanner<CleanableItem>
    private let trashService: any TrashServicing
    @Published private(set) var isCleaning = false
    private var scanGeneration = UUID()
    private var scanTask: Task<Void, Never>?
    private let fileManager = FileManager.default

    init(
        scanner: any Scanner<CleanableItem> = LargeAppsScanner(),
        trashService: any TrashServicing = TrashService()
    ) {
        self.scanner = scanner
        self.trashService = trashService
    }

    deinit {
        scanTask?.cancel()
    }

    var totalSelectedBytes: Int64 {
        items
            .filter { selectedItemIDs.contains($0.id) }
            .reduce(0) { $0 + $1.sizeInBytes }
    }

    var selectedItems: [CleanableItem] {
        items.filter { selectedItemIDs.contains($0.id) }
    }

    var blockedSelectedItems: [CleanableItem] {
        selectedItems.filter { !canTrashApp($0) }
    }

    var canCleanSelected: Bool {
        !selectedItems.isEmpty && blockedSelectedItems.isEmpty
    }

    var permissionExplanation: String? {
        guard !blockedSelectedItems.isEmpty else {
            return nil
        }

        if blockedSelectedItems.count == 1 {
            return "This item cannot be moved with current permissions. Review it in Finder or adjust access before trying again."
        }

        return "Some selected items cannot be moved with current permissions. Deselect them to clean the remaining items."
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

    func toggleSelection(for id: UUID) {
        guard !isCleaning else { return }
        if selectedItemIDs.contains(id) {
            selectedItemIDs.remove(id)
        } else {
            selectedItemIDs.insert(id)
        }
    }

    func cleanSelected() async throws {
        guard !isCleaning, !isScanning, !selectedItems.isEmpty else { return }
        guard blockedSelectedItems.isEmpty else {
            lastCleanupError = permissionExplanation
            return
        }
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

        for await event in scanner.scan() {
            guard generation == scanGeneration, !Task.isCancelled else { return }
            switch event {
            case .started:
                progress = ScanProgress(phase: "Preparing scan", scannedLocations: 0, itemsFound: 0, skippedLocations: 0)
            case .progress(let value):
                progress = value
            case .itemFound(let item):
                items.append(item)
                items.sort { $0.sizeInBytes > $1.sizeInBytes }
            case .skipped(let location):
                skippedLocations.append(location)
            case .finished(let value):
                summary = value
                statusMessage = "Scan finished."
                scanTask = nil
                isScanning = false
            case .cancelled(let value):
                summary = value
                statusMessage = "Scan stopped."
                scanTask = nil
                isScanning = false
            case .failed(let message):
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

    func canTrashApp(_ item: CleanableItem) -> Bool {
        let url = URL(fileURLWithPath: item.path)
        let standardizedPath = url.standardizedFileURL.path

        return fileManager.isDeletableFile(atPath: standardizedPath)
    }
}
