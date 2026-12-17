import SwiftUI
import AppKit

// MARK: Runner → "Run history": past runs of the Runner; a click opens the executions of that run (list + request/response, as in the live view)
struct RunHistoryView: View {
    @ObservedObject var history: HistoryStore
    @State private var runs: [RunRecord] = []
    @State private var total = 0
    @State private var selected: String?
    @State private var results: [ExecResult] = []
    @State private var loading = false
    @State private var picked: ExecResult.ID?
    @FocusState private var focused: Bool
    @AppStorage("historyRetentionValue") private var keepValue = 6
    @AppStorage("historyRetentionUnit") private var keepUnit = "months"

    private var keepText: String { keepUnit == "days" ? L("%ld day(s)", keepValue) : L("%ld month(s)", keepValue) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if runs.isEmpty {
                Placeholder("No runs recorded yet.\nStart a run and it will appear here.").multilineTextAlignment(.center)
            } else {
                HSplitView {
                    list.frame(minWidth: 200, idealWidth: 230, maxWidth: 340)
                    if loading { VStack { ProgressView().controlSize(.small); Text("Loading…").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    else if selected == nil { Placeholder("Select a run") }
                    else if results.isEmpty { Placeholder("The executions of this run are no longer in the history.") }
                    else {
                        ResultsList(results: results, picked: $picked, follow: false).frame(minWidth: 260)
                        if let r = results.first(where: { $0.id == picked }) { ResultDetail(r: r, remember: true).id(r.id) }
                        else { Placeholder("Select a request") }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: reload)
        .onChange(of: history.tick) { reload() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(total == 0 ? L("Run history") : L("%ld run(s)", total) + (total > runs.count ? L(", latest %ld shown", runs.count) : "")).bold()
            Text(L("kept for %@ · Settings → History", keepText)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if let id = selected { Button("Delete…") { askDelete(id) } }
            Button("Clear…") { confirmClear() }.disabled(total == 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(runs) { r in
                    RunRow(run: r, selected: selected == r.id)
                        .contentShape(Rectangle())
                        .onTapGesture { select(r.id); focused = true }
                        .contextMenu { Button("Delete…", role: .destructive) { askDelete(r.id) } }
                    Divider()
                }
            }
        }
        .background(Color.secondary.opacity(0.05))
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in
            switch press.key {
            case .delete, .deleteForward: if let id = selected { askDelete(id) }; return .handled
            case .upArrow: move(-1); return .handled
            case .downArrow: move(1); return .handled
            default: return .ignored
            }
        }
    }

    private func move(_ d: Int) {
        guard !runs.isEmpty else { return }
        let cur = runs.firstIndex { $0.id == selected } ?? 0
        select(runs[min(runs.count - 1, max(0, cur + d))].id)
    }

    private func reload() {
        let r = history.loadRuns(limit: 200)
        runs = r.runs; total = r.total
        if selected == nil || !runs.contains(where: { $0.id == selected }) { select(runs.first?.id) }
    }

    /// Reads the executions of the run from the history files of its requests (off the main thread: the files can be large).
    private func select(_ id: String?) {
        selected = id; picked = nil; results = []
        guard let id, let rec = runs.first(where: { $0.id == id }) else { loading = false; return }
        loading = true
        let dir = history.directory
        Task {
            let r = await Task.detached(priority: .userInitiated) { HistoryStore.loadRun(dir: dir, rec: rec) }.value
            guard selected == id else { return }
            results = r; picked = (r.first { $0.code == 0 || $0.code >= 400 || !$0.failures.isEmpty } ?? r.first)?.id; loading = false
        }
    }

    private func askDelete(_ id: String) {
        let a = NSAlert(); a.messageText = L("Delete the selected run?")
        a.informativeText = L("This cannot be undone. The executions stay in the History of their requests.")
        a.addButton(withTitle: L("Delete")); a.addButton(withTitle: L("Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let at = runs.firstIndex { $0.id == id } ?? 0
        history.removeRuns(ids: [id])
        selected = nil; reload()
        if !runs.isEmpty { select(runs[min(at, runs.count - 1)].id) }
    }
    private func confirmClear() {
        let a = NSAlert(); a.messageText = L("Clear the run history?")
        a.informativeText = L("%ld recorded run(s) will be deleted. The executions stay in the History of their requests.", total)
        a.addButton(withTitle: L("Clear")); a.addButton(withTitle: L("Cancel"))
        if a.runModal() == .alertFirstButtonReturn { history.clearRuns() }
    }
}

private struct RunRow: View {
    let run: RunRecord
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(HistoryTab.stamp.string(from: run.ts)).font(.system(.caption, design: .monospaced))
                Spacer(minLength: 0)
                if run.stopped { Image(systemName: "stop.circle").font(.caption).help(L("Stopped")) }
                if run.failed > 0 { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(selected ? Color.white : Color.orange) }
            }
            .foregroundStyle(selected ? Color.white.opacity(0.9) : Color.secondary)
            Text(run.target.isEmpty ? L("Run") : run.target).lineLimit(1)
            Text(L("%ld request(s), %ld failed", run.requests, run.failed) + (run.iterations > 1 ? " · " + L("%ld iteration(s)", run.iterations) : ""))
                .font(.caption).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary).lineLimit(1)
            if !run.dataFile.isEmpty {
                Label(run.dataFile + (run.dataRows > 0 ? " · " + L("%ld row(s)", run.dataRows) : ""), systemImage: "tablecells")
                    .font(.caption).foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.accentColor : Color.clear)
        .foregroundStyle(selected ? Color.white : Color.primary)
    }
}
