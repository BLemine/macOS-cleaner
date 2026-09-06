import SwiftUI
import AppKit

/// Fixed-height, reusable native rows keep scrolling independent of result count.
struct JunkFilesTable: NSViewRepresentable {
    let items: [CleanableItem]
    let revision: Int
    let searchText: String
    let selectedIDs: Set<UUID>
    let isCleaning: Bool
    let toggleSelection: (UUID) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let table = NSTableView()
        table.autoresizingMask = [.width]
        table.headerView = nil
        table.rowHeight = 52
        table.usesAutomaticRowHeights = false
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        column.minWidth = 200
        table.addTableColumn(column)
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        context.coordinator.update(self, table: table)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private(set) var rows: [CleanableItem] = []
        private var revision: Int?
        private var query = ""
        private var selectedIDs: Set<UUID> = []
        private var isCleaning = false
        private var toggleSelection: ((UUID) -> Void)?

        func update(_ input: JunkFilesTable, table: NSTableView) {
            toggleSelection = input.toggleSelection
            let resultsChanged = revision != input.revision || query != input.searchText
            selectedIDs = input.selectedIDs
            isCleaning = input.isCleaning
            if resultsChanged {
                revision = input.revision
                query = input.searchText
                rows = query.isEmpty ? input.items : input.items.filter {
                    $0.name.localizedCaseInsensitiveContains(query) || $0.path.localizedCaseInsensitiveContains(query)
                }
                table.reloadData()
            } else {
                // Selection and progress changes never reload or re-filter the full list.
                let visible = table.rows(in: table.visibleRect)
                guard visible.location != NSNotFound else { return }
                for row in visible.location..<min(NSMaxRange(visible), rows.count) {
                    if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? JunkFileCell {
                        cell.checkbox.state = selectedIDs.contains(rows[row].id) ? .on : .off
                        cell.checkbox.isEnabled = !isCleaning
                    }
                }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("junkFile")
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? JunkFileCell ?? JunkFileCell()
            cell.identifier = identifier
            let item = rows[row]
            cell.nameLabel.stringValue = item.name
            cell.pathLabel.stringValue = item.path
            cell.pathLabel.toolTip = item.path
            cell.sizeLabel.stringValue = SizeFormatter.string(for: item.sizeInBytes)
            cell.checkbox.state = selectedIDs.contains(item.id) ? .on : .off
            cell.checkbox.isEnabled = !isCleaning
            cell.checkbox.setAccessibilityLabel("Select \(item.name)")
            cell.checkbox.tag = row
            cell.checkbox.target = self
            cell.checkbox.action = #selector(toggle(_:))
            return cell
        }

        @objc private func toggle(_ sender: NSButton) {
            guard !isCleaning, rows.indices.contains(sender.tag) else { return }
            toggleSelection?(rows[sender.tag].id)
        }
    }
}

@MainActor
private final class JunkFileCell: NSTableCellView {
    let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let nameLabel = NSTextField(labelWithString: "")
    let pathLabel = NSTextField(labelWithString: "")
    let sizeLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        pathLabel.font = .systemFont(ofSize: 11)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.isSelectable = true
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.alignment = .right
        for label in [nameLabel, pathLabel, sizeLabel] {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        for view in [checkbox, nameLabel, pathLabel, sizeLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkbox.widthAnchor.constraint(equalToConstant: 20),
            nameLabel.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 10),
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            nameLabel.trailingAnchor.constraint(equalTo: sizeLabel.leadingAnchor, constant: -12),
            pathLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            pathLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
            pathLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            sizeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            sizeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            sizeLabel.widthAnchor.constraint(equalToConstant: 100)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
}
