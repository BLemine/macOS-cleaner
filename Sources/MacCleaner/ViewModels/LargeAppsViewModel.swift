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
    @Published private(set) var failedItemPaths: [String] = []

    private let scanner: any Scanner<CleanableItem>
    private let trashService: any TrashServicing
    private let privilegedTrashService: any TrashServicing
    private let accessChecker: any TrashAccessChecking
    @Published private(set) var isCleaning = false
    private var scanGeneration = UUID()
    private var scanTask: Task<Void, Never>?

    init(
        scanner: any Scanner<CleanableItem> = LargeAppsScanner(),
        trashService: any TrashServicing = TrashService(),
        privilegedTrashService: any TrashServicing = FinderTrashService(),
        accessChecker: any TrashAccessChecking = FileSystemTrashAccessChecker()
    ) {
        self.scanner = scanner
        self.trashService = trashService
        self.privilegedTrashService = privilegedTrashService
        self.accessChecker = accessChecker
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

    /// Selected items that no longer exist at their scanned path.
    var blockedSelectedItems: [CleanableItem] {
        selectedItems.filter { trashAccess(for: $0) == .unavailable }
    }

    /// Selected items that Finder will move after asking for an administrator password.
    var administratorSelectedItems: [CleanableItem] {
        selectedItems.filter { trashAccess(for: $0) == .requiresAdministrator }
    }

    var administratorExplanation: String? {
        let count = administratorSelectedItems.count
        guard count > 0 else { return nil }
        let subject = count == 1 ? "1 item is" : "\(count) items are"
        return "\(subject) not writable by your account. MacCleaner will ask Finder to move \(count == 1 ? "it" : "them") to Trash, and Finder will ask for an administrator password\(count == 1 ? "" : " for each item")."
    }

    var canCleanSelected: Bool {
        !selectedItems.isEmpty && blockedSelectedItems.isEmpty
    }

    var permissionExplanation: String? {
        guard !blockedSelectedItems.isEmpty else {
            return nil
        }

        if blockedSelectedItems.count == 1 {
            return "This item no longer exists at its scanned path. Deselect it or scan again."
        }

        return "Some selected items no longer exist at their scanned paths. Deselect them or scan again."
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
        failedItemPaths = []
        let snapshot = selectedItems.map { (item: $0, access: trashAccess(for: $0)) }
        var failures: [String] = []
        var failedPaths: [String] = []
        var moved = 0
        for (item, access) in snapshot {
            do {
                try await moveToTrash(item, access: access)
                items.removeAll { $0.id == item.id }
                selectedItemIDs.remove(item.id)
                moved += 1
            } catch {
                failures.append("\(item.path): \(error.localizedDescription)")
                failedPaths.append(item.path)
            }
        }
        statusMessage = "Moved \(moved) of \(snapshot.count) items to Trash. Space is reclaimed when Trash is emptied."
        lastCleanupError = failures.isEmpty ? nil : failures.joined(separator: "\n")
        failedItemPaths = failedPaths
        isShowingConfirmation = !failures.isEmpty
    }

    /// Moves directly when the account can, otherwise asks Finder, which handles administrator
    /// authorization. A direct move refused for permissions (for example by App Management)
    /// is retried once through Finder.
    private func moveToTrash(_ item: CleanableItem, access: TrashAccess) async throws {
        let url = URL(fileURLWithPath: item.path)
        if access == .requiresAdministrator {
            try await privilegedTrashService.trashItem(at: url)
            return
        }
        do {
            try await trashService.trashItem(at: url)
        } catch where TrashService.isPermissionError(error) {
            try await privilegedTrashService.trashItem(at: url)
        }
    }

    private func scan(generation: UUID) async {
        guard generation == scanGeneration, !Task.isCancelled else { return }
        items = []
        selectedItemIDs = []
        skippedLocations = []
        progress = nil
        summary = nil
        lastCleanupError = nil
        failedItemPaths = []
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

    func trashAccess(for item: CleanableItem) -> TrashAccess {
        accessChecker.access(forItemAt: URL(fileURLWithPath: item.path))
    }
}
