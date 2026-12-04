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
        return rows.sorted(using: navigation.processSortOrder)
    }

    private var selected: ProcessUsage? {
        selection.flatMap { pid in store.processes.first { $0.pid == pid } }
    }

    var body: some View {
        let rows = rows
        let now = store.lastUpdate
        VStack(spacing: 0) {
            Table(rows, selection: $selection, sortOrder: $navigation.processSortOrder) {
                TableColumn("Process", value: \.name) { process in
                    HStack(spacing: 7) {
                        ProcessIcon(path: process.bundlePath)
                            .frame(width: 18, height: 18)
                        Text(process.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .width(min: 160, ideal: 260)

                TableColumn("PID", value: \.pid) { process in
                    numeric(String(process.pid)).foregroundStyle(.secondary)
                }
                .width(min: 48, ideal: 58, max: 70)

                TableColumn("User", value: \.user) { process in
                    Text(process.user)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 90, max: 140)

                TableColumn("CPU", value: \.cpuPercent) { process in
                    numeric(String(format: "%.1f%%", process.cpuPercent))
                }
                .width(min: 56, ideal: 66, max: 80)

                TableColumn("Memory", value: \.memory) { process in
                    numeric(ByteFormat.memory(process.memory))
                }
                .width(min: 68, ideal: 80, max: 96)

                TableColumn("Running", value: \.startSortKey) { process in
                    numeric(process.runningTime(at: now).map(DurationFormat.runtime) ?? "–")
                        .help(process.startTime.map {
                            "Started \($0.formatted(date: .abbreviated, time: .standard))"
                        } ?? "")
                }
                .width(min: 68, ideal: 80, max: 96)

                TableColumn("") { process in
                    if ProcessTerminator.canQuit(process) {
                        Button {
                            selection = process.pid
                            ProcessTerminator.confirmQuit(process)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Quit \(process.name)…")
                        .accessibilityLabel("Quit \(process.name)")
                    }
                }
                .width(22)
            }
            .contextMenu(forSelectionType: pid_t.self) { pids in
                if let pid = pids.first, let process = store.processes.first(where: { $0.pid == pid }) {
                    Button("Quit “\(process.name)”…") { ProcessTerminator.confirmQuit(process) }
                        .disabled(!ProcessTerminator.canQuit(process))
                    if let path = process.bundlePath {
                        Divider()
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                    }
                }
            }
            // Rows reorder every sample; animating that just looks jittery.
            .transaction { $0.animation = nil }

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
        .onDeleteCommand {
            if let selected, ProcessTerminator.canQuit(selected) { ProcessTerminator.confirmQuit(selected) }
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

    private func numeric(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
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
