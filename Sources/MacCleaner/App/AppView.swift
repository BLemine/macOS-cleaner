import SwiftUI

enum AppSelection {
    static let defaultCategory: CleanerCategory = .junkFiles
}

struct AppView: View {
    @State private var selectedCategory: CleanerCategory? = AppSelection.defaultCategory
    @StateObject private var junkFilesViewModel = JunkFilesViewModel()
    @StateObject private var largeAppsViewModel = LargeAppsViewModel()

    @StateObject private var unusedAppsViewModel = LargeAppsViewModel(scanner: LargeAppsScanner(category: .unusedApps))
    @StateObject private var largeCachesViewModel = LargeAppsViewModel(scanner: LargeAppsScanner(
        scanRoots: [FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches")], category: .largeCaches))

    var body: some View {
        NavigationSplitView {
            SidebarView(selectedCategory: $selectedCategory)
        } detail: {
            Group {
                switch selectedCategory ?? .junkFiles {
                case .junkFiles:
                    JunkFilesView(viewModel: junkFilesViewModel)
                case .largeApps:
                    LargeAppsView(viewModel: largeAppsViewModel)
                case .unusedApps:
                    LargeAppsView(viewModel: unusedAppsViewModel, title: "Unused Apps", detail: "Apps last opened more than 90 days ago. Missing Spotlight dates are reported as skipped.")
                case .largeCaches:
                    LargeAppsView(viewModel: largeCachesViewModel, title: "Large Caches", detail: "User caches grouped by their top-level folder. Quit the owning app before cleaning its cache.")
                }
            }
            .navigationTitle(selectedCategory?.title ?? CleanerCategory.junkFiles.title)
        }
        .onChange(of: selectedCategory) { _, newValue in
            if newValue != .unusedApps { unusedAppsViewModel.cancelScan() }
            if newValue != .largeCaches { largeCachesViewModel.cancelScan() }
            if newValue != .junkFiles {
                junkFilesViewModel.cancelScan()
            }
            if newValue != .largeApps {
                largeAppsViewModel.cancelScan()
            }
        }
    }
}
