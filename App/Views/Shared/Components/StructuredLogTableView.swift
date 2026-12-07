import AppKit
import SwiftUI

struct StructuredLogTableView: NSViewRepresentable {
    let logs: [LogEntry]
    @Binding var selection: Set<UUID>
    var useDarkAppearance: Bool = false

    private enum Layout {
        static let minimumRowHeight: CGFloat = 24
        static let rowSpacing: CGFloat = 2
        static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection, useDarkAppearance: useDarkAppearance)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = makeScrollView()
        let tableView = makeTableView(delegate: context.coordinator)
        applyAppearance(to: scrollView, tableView: tableView)
        context.coordinator.tableView = tableView
        scrollView.documentView = tableView
        context.coordinator.update(tableView, logs: logs, selection: $selection, useDarkAppearance: useDarkAppearance)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let tableView = context.coordinator.tableView ?? scrollView.documentView as? NSTableView else {
            return
        }

        applyAppearance(to: scrollView, tableView: tableView)
        context.coordinator.tableView = tableView
        context.coordinator.update(tableView, logs: logs, selection: $selection, useDarkAppearance: useDarkAppearance)
    }

    private func applyAppearance(to scrollView: NSScrollView, tableView: NSTableView) {
        let appearance = useDarkAppearance ? NSAppearance(named: .darkAqua) : nil
        scrollView.appearance = appearance
        tableView.appearance = appearance
    }

    private func makeScrollView() -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScroller?.controlSize = .small
        scrollView.verticalScrollElasticity = .automatic
        scrollView.horizontalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false
        return scrollView
    }

    private func makeTableView(delegate: Coordinator) -> NSTableView {
        let tableView = NSTableView(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("log-line"))
        column.resizingMask = .autoresizingMask
        column.width = 600
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.backgroundColor = .clear
        tableView.focusRingType = .none
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.selectionHighlightStyle = .regular
        tableView.intercellSpacing = NSSize(width: 0, height: Layout.rowSpacing)
        tableView.rowHeight = Layout.minimumRowHeight
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.delegate = delegate
        tableView.dataSource = delegate
        tableView.usesAutomaticRowHeights = true
        return tableView
    }

    struct Rows {
        private(set) var logs: [LogEntry] = []
        private(set) var formattedLines: [UUID: String] = [:]

        mutating func update(_ incoming: [LogEntry]) -> Bool {
            guard !logs.elementsEqual(incoming, by: { $0.id == $1.id }) else { return false }
            formattedLines = Dictionary(uniqueKeysWithValues: incoming.map { ($0.id, formattedLines[$0.id] ?? $0.formattedLine) })
            logs = incoming
            return true
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        @Binding private var selection: Set<UUID>
        private var useDarkAppearance: Bool
        fileprivate weak var tableView: NSTableView?
        private var rows = Rows()

        init(selection: Binding<Set<UUID>>, useDarkAppearance: Bool) {
            self._selection = selection
            self.useDarkAppearance = useDarkAppearance
        }

        private var isApplyingSelection = false

        func update(_ table: NSTableView, logs incoming: [LogEntry], selection binding: Binding<Set<UUID>>,
                    useDarkAppearance: Bool) {
            _selection = binding
            isApplyingSelection = true
            defer { isApplyingSelection = false }
            let themeChanged = self.useDarkAppearance != useDarkAppearance
            self.useDarkAppearance = useDarkAppearance
            if rows.update(incoming) || themeChanged { table.reloadData() }
            let indexes = IndexSet(rows.logs.indices.filter { selection.contains(rows.logs[$0].id) })
            if indexes != table.selectedRowIndexes { table.selectRowIndexes(indexes, byExtendingSelection: false) }
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            rows.logs.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("structured-log-cell")
            let cellView: NSTableCellView

            if let reusedView = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView {
                cellView = reusedView
            } else {
                let textField = NSTextField(labelWithString: "")
                textField.translatesAutoresizingMaskIntoConstraints = false
                textField.lineBreakMode = .byWordWrapping
                textField.maximumNumberOfLines = 0
                textField.cell?.wraps = true
                textField.cell?.usesSingleLineMode = false
                textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

                let view = NSTableCellView()
                view.identifier = identifier
                view.textField = textField
                view.addSubview(textField)
                NSLayoutConstraint.activate([
                    view.heightAnchor.constraint(greaterThanOrEqualToConstant: Layout.minimumRowHeight),
                    textField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
                    textField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
                    textField.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
                    textField.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2)
                ])
                cellView = view
            }

            let log = rows.logs[row]
            cellView.textField?.stringValue = rows.formattedLines[log.id] ?? ""
            cellView.textField?.font = Layout.font
            cellView.textField?.textColor = color(for: log.level)
            return cellView
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isApplyingSelection, let tableView else {
                return
            }

            let selectedIDs = Set<UUID>(
                tableView.selectedRowIndexes.compactMap { index in
                    guard rows.logs.indices.contains(index) else {
                        return nil
                    }
                    return rows.logs[index].id
                }
            )
            if selection != selectedIDs { selection = selectedIDs }
        }

        private func color(for level: LogLevel) -> NSColor {
            if useDarkAppearance {
                switch level {
                case .info:
                    return NSColor(calibratedRed: 0.92, green: 0.94, blue: 0.96, alpha: 1)
                case .success:
                    return NSColor(calibratedRed: 0.34, green: 0.84, blue: 0.52, alpha: 1)
                case .warning:
                    return NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.25, alpha: 1)
                case .error:
                    return NSColor(calibratedRed: 0.98, green: 0.45, blue: 0.45, alpha: 1)
                }
            }
            switch level {
            case .info:
                return .labelColor
            case .success:
                return .systemGreen
            case .warning:
                return .systemOrange
            case .error:
                return .systemRed
            }
        }
    }
}
