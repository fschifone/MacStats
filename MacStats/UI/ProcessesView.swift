import AppKit
import SwiftUI

extension Notification.Name {
    /// Asks the menu bar popover to close (e.g. before a modal alert).
    static let macStatsClosePopover = Notification.Name("MacStatsClosePopover")
}

/// Quits processes, always after an explicit confirmation.
@MainActor
enum ProcessTerminator {
    static func canQuit(_ process: ProcessUsage) -> Bool {
        process.isOwn && process.pid > 1
    }

    /// Asks "Quit / Force Quit / Cancel" and acts on the answer. Shown as a
    /// sheet on the dashboard, or as a standalone alert from the popover.
    static func confirmQuit(_ process: ProcessUsage) {
        guard canQuit(process) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Are you sure you want to quit “\(process.name)”?"
        var details = ["PID \(process.pid)"]
        if let running = process.runningTime() { details.append("running for \(DurationFormat.runtime(running))") }
        details.append("\(ByteFormat.memory(process.memory)) memory")
        details.append(String(format: "%.1f%% CPU", process.cpuPercent))
        alert.informativeText = details.joined(separator: " · ")
            + "\n\nQuit asks the process to exit. Force Quit ends it immediately; unsaved changes will be lost."
        if let path = process.bundlePath {
            alert.icon = NSWorkspace.shared.icon(forFile: path)
        }
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Force Quit").hasDestructiveAction = true

        let handle: (NSApplication.ModalResponse) -> Void = { response in
            switch response {
            case .alertFirstButtonReturn: terminate(process, force: false)
            case .alertThirdButtonReturn: terminate(process, force: true)
            default: break
            }
        }

        if let window = NSApp.keyWindow, window.styleMask.contains(.titled), window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            // From the popover: close it first so the alert isn't fighting a
            // transient window for key status.
            NotificationCenter.default.post(name: .macStatsClosePopover, object: nil)
            DispatchQueue.main.async {
                NSApp.activate()
                handle(alert.runModal())
            }
        }
    }

    private static func terminate(_ process: ProcessUsage, force: Bool) {
        // The pid may have been recycled while the alert was up; never signal
        // a different process than the one that was confirmed.
        guard let current = ProcessSampler.bsdInfo(of: process.pid),
              process.startTime.map({ abs($0.timeIntervalSince(current.start)) < 1 }) ?? true
        else {
            report("“\(process.name)” has already quit.", detail: nil)
            return
        }
        if !force, let app = NSRunningApplication(processIdentifier: process.pid), app.terminate() {
            return
        }
        if kill(process.pid, force ? SIGKILL : SIGTERM) != 0 {
            let code = errno
            if code == ESRCH {
                report("“\(process.name)” has already quit.", detail: nil)
            } else {
                report("Couldn’t quit “\(process.name)”.", detail: String(cString: strerror(code)))
            }
        }
    }

    private static func report(_ message: String, detail: String?) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = message
        if let detail { alert.informativeText = detail }
        DispatchQueue.main.async {
            if let window = NSApp.keyWindow, window.styleMask.contains(.titled), window.attachedSheet == nil {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }
    }
}

enum ProcessColumn: String, CaseIterable {
    case name, pid, user, cpu, memory, running, quit

    var title: String {
        switch self {
        case .name: return "Process"
        case .pid: return "PID"
        case .user: return "User"
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .running: return "Running"
        case .quit: return ""
        }
    }

    /// (min, ideal, max) widths.
    var widths: (CGFloat, CGFloat, CGFloat) {
        switch self {
        case .name: return (160, 300, 2000)
        case .pid: return (48, 60, 80)
        case .user: return (60, 100, 160)
        case .cpu: return (56, 70, 90)
        case .memory: return (68, 84, 100)
        case .running: return (68, 84, 100)
        case .quit: return (24, 24, 24)
        }
    }

    var isNumeric: Bool { self == .pid || self == .cpu || self == .memory || self == .running }

    /// Direction of the first click on the header: biggest consumers and
    /// longest-running processes first.
    var startsAscending: Bool { self != .cpu && self != .memory }
}

struct ProcessSortOrder: Equatable {
    var column = ProcessColumn.cpu
    var ascending = false

    func sorted(_ processes: [ProcessUsage]) -> [ProcessUsage] {
        func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
            a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
        }
        let wanted: ComparisonResult = ascending ? .orderedAscending : .orderedDescending
        return processes.sorted { a, b in
            let result: ComparisonResult
            switch column {
            case .name, .quit: result = a.name.localizedStandardCompare(b.name)
            case .pid: result = compare(a.pid, b.pid)
            case .user: result = a.user.localizedStandardCompare(b.user)
            case .cpu: result = compare(a.cpuPercent, b.cpuPercent)
            case .memory: result = compare(a.memory, b.memory)
            case .running: result = compare(a.startSortKey, b.startSortKey)
            }
            // Ties keep a stable order so rows don't shuffle between samples.
            return result == .orderedSame ? a.pid < b.pid : result == wanted
        }
    }
}

/// Dashboard page: every running process, sortable and searchable, with
/// usage, running time and a confirmed Quit.
struct ProcessesPage: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var navigation = DashboardNavigation.shared
    @State private var selection: pid_t?
    @State private var search = ""
    @State private var scope = Scope.all

    enum Scope: String, CaseIterable, Identifiable {
        case all = "All", mine = "Mine", system = "System"
        var id: String { rawValue }
    }

    private var rows: [ProcessUsage] {
        var rows = store.processes
        switch scope {
        case .all: break
        case .mine: rows = rows.filter(\.isOwn)
        case .system: rows = rows.filter { !$0.isOwn }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            rows = rows.filter {
                $0.name.localizedCaseInsensitiveContains(query) || String($0.pid) == query
                    || $0.user.localizedCaseInsensitiveContains(query)
            }
        }
        return navigation.processSort.sorted(rows)
    }

    private var selected: ProcessUsage? {
        selection.flatMap { pid in store.processes.first { $0.pid == pid } }
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 0) {
            ProcessTable(rows: rows, now: store.lastUpdate, selection: $selection,
                         sort: $navigation.processSort)
            Divider()
            footer(shown: rows.count)
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search processes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if let selected { ProcessTerminator.confirmQuit(selected) }
                } label: {
                    Label("Quit Process", systemImage: "xmark.octagon")
                }
                .disabled(!(selected.map(ProcessTerminator.canQuit) ?? false))
                .help(quitHelp)
            }
        }
        .onAppear { store.wantsAllProcesses = true }
        .onDisappear { store.wantsAllProcesses = false }
    }

    private var quitHelp: String {
        guard let selected else { return "Select a process to quit it" }
        return ProcessTerminator.canQuit(selected)
            ? "Quit \(selected.name)…"
            : "\(selected.name) belongs to \(selected.user); MacStats can only quit your own processes"
    }

    private func footer(shown: Int) -> some View {
        let all = store.processes
        let mine = all.filter(\.isOwn)
        return HStack(spacing: 12) {
            Picker("Show", selection: $scope) {
                ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Text(shown == all.count ? "\(all.count) processes" : "\(shown) of \(all.count) processes")
            Spacer()
            Text("Yours: \(String(format: "%.0f%%", mine.reduce(0) { $0 + $1.cpuPercent })) CPU · "
                + "\(ByteFormat.memory(mine.reduce(0) { $0 + $1.memory })) memory")
                .help("Total across your own processes. CPU is percent of one core.")
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.bar)
    }
}

/// The process table. AppKit's NSTableView rather than SwiftUI's `Table`:
/// the list reorders on every sample, and with thousands of processes
/// `Table` re-diffs and moves rows for hundreds of milliseconds each time,
/// freezing the window. Here a sample only rewrites the visible cells.
struct ProcessTable: NSViewRepresentable {
    let rows: [ProcessUsage]
    let now: Date
    @Binding var selection: pid_t?
    @Binding var sort: ProcessSortOrder

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = KeyTableView()
        table.style = .inset
        table.rowHeight = 24
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for kind in ProcessColumn.allCases {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(kind.rawValue))
            column.title = kind.title
            (column.minWidth, column.width, column.maxWidth) = kind.widths
            column.headerCell.alignment = kind.isNumeric ? .right : .left
            if kind != .quit {
                column.sortDescriptorPrototype = NSSortDescriptor(key: kind.rawValue, ascending: kind.startsAscending)
            } else {
                column.resizingMask = []
            }
            table.addTableColumn(column)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.onDelete = { [weak coordinator = context.coordinator] in coordinator?.quitSelected() }
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        context.coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        // Keep the columns fitted to the visible width as the window or
        // sidebar resizes, so the Quit column never slides out of view.
        scroll.contentView.postsFrameChangedNotifications = true
        context.coordinator.frameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: .main) { [weak table] _ in
                MainActor.assumeIsolated { table?.sizeToFit() }
            }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.refresh()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var parent: ProcessTable
        weak var table: NSTableView?
        var frameObserver: NSObjectProtocol?
        private var rows: [ProcessUsage] = []
        /// Set while this class changes selection or sort itself, so the
        /// delegate callbacks don't echo it back as a user action.
        private var isSyncing = false

        init(_ parent: ProcessTable) { self.parent = parent }

        deinit {
            if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
        }

        func refresh() {
            guard let table else { return }
            isSyncing = true
            defer { isSyncing = false }

            let descriptor = NSSortDescriptor(key: parent.sort.column.rawValue, ascending: parent.sort.ascending)
            if table.sortDescriptors.first?.key != descriptor.key
                || table.sortDescriptors.first?.ascending != descriptor.ascending {
                table.sortDescriptors = [descriptor]
            }

            let countChanged = rows.count != parent.rows.count
            rows = parent.rows
            if countChanged { table.noteNumberOfRowsChanged() }
            if let clip = table.enclosingScrollView?.contentView, abs(table.frame.width - clip.bounds.width) > 0.5 {
                table.sizeToFit()
            }

            // Rewrite every existing cell in place, including the rows AppKit
            // keeps prepared just outside the visible area: what a row shows
            // must always be the process a click on it acts on. No rows are
            // torn down, so scrolling and clicks in progress are undisturbed.
            let columns = table.tableColumns
            table.enumerateAvailableRowViews { rowView, row in
                for (index, column) in columns.enumerated() {
                    if let view = rowView.view(atColumn: index) as? NSView {
                        self.configure(view, column: column, row: row)
                    }
                }
            }

            let index = parent.selection.flatMap { pid in rows.firstIndex { $0.pid == pid } }
            if let index {
                if table.selectedRow != index { table.selectRowIndexes([index], byExtendingSelection: false) }
            } else if table.selectedRow >= 0 {
                table.deselectAll(nil)
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let kind = ProcessColumn(rawValue: tableColumn.identifier.rawValue) else { return nil }
            let view = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) ?? makeCell(kind)
            configure(view, column: tableColumn, row: row)
            return view
        }

        private func makeCell(_ kind: ProcessColumn) -> NSView {
            if kind == .quit {
                let button = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill",
                                                     accessibilityDescription: "Quit process") ?? NSImage(),
                                      target: self, action: #selector(quitClicked(_:)))
                button.isBordered = false
                button.contentTintColor = .secondaryLabelColor
                button.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
                return button
            }
            let cell = ProcessCellView()
            cell.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
            let text = NSTextField(labelWithString: "")
            text.translatesAutoresizingMaskIntoConstraints = false
            text.lineBreakMode = kind == .name ? .byTruncatingMiddle : .byTruncatingTail
            text.alignment = kind.isNumeric ? .right : .left
            text.font = kind.isNumeric
                ? .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                : .systemFont(ofSize: NSFont.systemFontSize)
            if kind == .pid || kind == .user { text.textColor = .secondaryLabelColor }
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            cell.addSubview(text)
            cell.textField = text
            var leading = cell.leadingAnchor
            var gap: CGFloat = 2
            if kind == .name {
                let image = NSImageView()
                image.translatesAutoresizingMaskIntoConstraints = false
                image.imageScaling = .scaleProportionallyUpOrDown
                cell.addSubview(image)
                cell.imageView = image
                NSLayoutConstraint.activate([
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    image.widthAnchor.constraint(equalToConstant: 18),
                    image.heightAnchor.constraint(equalToConstant: 18),
                ])
                leading = image.trailingAnchor
                gap = 7
            }
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: leading, constant: gap),
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        private func configure(_ view: NSView, column: NSTableColumn, row: Int) {
            guard let process = rows[safe: row],
                  let kind = ProcessColumn(rawValue: column.identifier.rawValue) else { return }
            if kind == .quit {
                let canQuit = ProcessTerminator.canQuit(process)
                // The button carries the pid it is shown next to.
                (view as? NSButton)?.tag = Int(process.pid)
                view.isHidden = !canQuit
                view.toolTip = canQuit ? "Quit \(process.name)…" : nil
                return
            }
            guard let cell = view as? NSTableCellView else { return }
            let text: String
            var toolTip: String?
            switch kind {
            case .name:
                text = process.name
                toolTip = process.name
                let icon = ProcessIcon.image(for: process.bundlePath)
                if cell.imageView?.image !== icon { cell.imageView?.image = icon }
            case .pid: text = String(process.pid)
            case .user: text = process.user
            case .cpu: text = String(format: "%.1f%%", process.cpuPercent)
            case .memory: text = ByteFormat.memory(process.memory)
            case .running:
                text = process.runningTime(at: parent.now).map(DurationFormat.runtime) ?? "–"
                toolTip = process.startTime.map { "Started \($0.formatted(date: .abbreviated, time: .standard))" }
            case .quit: text = ""
            }
            if cell.textField?.stringValue != text { cell.textField?.stringValue = text }
            if cell.toolTip != toolTip { cell.toolTip = toolTip }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncing, let table else { return }
            let pid = rows[safe: table.selectedRow]?.pid
            if parent.selection != pid { parent.selection = pid }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isSyncing, let descriptor = tableView.sortDescriptors.first,
                  let column = descriptor.key.flatMap(ProcessColumn.init(rawValue:)) else { return }
            parent.sort = ProcessSortOrder(column: column, ascending: descriptor.ascending)
        }

        @objc private func quitClicked(_ sender: NSButton) {
            // Resolve by the pid the button displays, never by row position.
            guard let process = rows.first(where: { Int($0.pid) == sender.tag }) else { return }
            parent.selection = process.pid
            ProcessTerminator.confirmQuit(process)
        }

        func quitSelected() {
            guard let table, let process = rows[safe: table.selectedRow],
                  ProcessTerminator.canQuit(process) else { return }
            ProcessTerminator.confirmQuit(process)
        }

        // MARK: Context menu

        private var menuProcess: ProcessUsage?

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, let process = rows[safe: table.clickedRow] else { return }
            menuProcess = process
            let quit = menu.addItem(withTitle: "Quit “\(process.name)”…", action: #selector(menuQuit), keyEquivalent: "")
            quit.target = self
            quit.isEnabled = ProcessTerminator.canQuit(process)
            if !quit.isEnabled { quit.action = nil }
            if process.bundlePath != nil {
                menu.addItem(.separator())
                menu.addItem(withTitle: "Show in Finder", action: #selector(menuReveal), keyEquivalent: "").target = self
            }
        }

        @objc private func menuQuit() {
            if let menuProcess { ProcessTerminator.confirmQuit(menuProcess) }
        }

        @objc private func menuReveal() {
            if let path = menuProcess?.bundlePath {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
    }
}

/// Text cell that takes clicks itself instead of letting its label have
/// them: an NSTextField doesn't pass a right-click on, so the table's context
/// menu would not open when clicking on the text.
private final class ProcessCellView: NSTableCellView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }
}

/// Table view that reports ⌫ / ⌦ so the selected process can be quit.
private final class KeyTableView: NSTableView {
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if let key = event.specialKey, key == .delete || key == .deleteForward {
            onDelete?()
        } else {
            super.keyDown(with: event)
        }
    }
}
