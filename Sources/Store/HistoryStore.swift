import Foundation
import Combine

/// One recorded execution of a request: everything that was sent and received.
/// Where a search text was found in an execution: detail section (0 request, 1 response, 2 failures, 3 data, 4 name / numbers) and a snippet around it.
struct HistoryHit: Sendable { var section: Int; var snippet: String }

extension HistoryEntry {
    /// The text of one detail section, exactly the values the detail pane shows.
    func searchText(_ section: Int) -> String {
        switch section {
        case 0: return ([method + " " + url] + reqHeaders.map { "\($0.key): \($0.value)" } + [reqBody]).joined(separator: "\n")
        case 1: return (["\(code) \(status)"] + resHeaders.map { "\($0.key): \($0.value)" } + [resBody]).joined(separator: "\n")
        case 2: return failures.joined(separator: "\n")
        case 3: return dataRow.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: "\n")
        default: return "\(name)\n\(timeMs) ms\n\(iteration)\n\(runID)"
        }
    }
    func contains(_ q: String, section: Int) -> Bool { searchText(section).range(of: q, options: .caseInsensitive) != nil }
    /// First section that contains `q` (case-insensitive) with a one-line snippet around the hit.
    func firstHit(_ q: String) -> HistoryHit? {
        for sec in 0...4 {
            let t = searchText(sec)
            guard let r = t.range(of: q, options: .caseInsensitive) else { continue }
            if sec == 4 { return HistoryHit(section: 4, snippet: "") }
            let a = t.index(r.lowerBound, offsetBy: -30, limitedBy: t.startIndex) ?? t.startIndex
            let b = t.index(r.upperBound, offsetBy: 40, limitedBy: t.endIndex) ?? t.endIndex
            let cut = String(t[a..<b]).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            return HistoryHit(section: sec, snippet: (a > t.startIndex ? "…" : "") + cut + (b < t.endIndex ? "…" : ""))
        }
        return nil
    }
}

struct HistoryEntry: Identifiable {
    var id = UUID().uuidString.lowercased()
    var ts = Date()                       // when the request was sent
    var runID = ""
    var iteration = 0
    var name = "", method = "", url = ""
    var reqHeaders: [KV] = [], reqBody = ""
    var code = 0, status = "", timeMs = 0
    var resHeaders: [KV] = [], resBody = ""
    var failures: [String] = []           // failed tests / transport errors
    var dataRow: [String: String] = [:]   // iteration data (CSV/JSON row), if any

    static let bodyCap = 4_000_000
    init(result r: ExecResult) {
        ts = r.started; runID = r.runID; iteration = r.iteration
        name = r.name; method = r.method; url = r.url
        reqHeaders = r.reqHeaders; reqBody = r.reqBody
        code = r.code; status = r.status; timeMs = r.time
        resHeaders = r.resHeaders
        // History files stay small enough to read quickly: one body is kept up to 4 MB (the Result pane shows the whole response of the run itself).
        resBody = r.resBody.utf8.count > Self.bodyCap ? String(r.resBody.prefix(Self.bodyCap)) + "\n…[history keeps the first \(Self.bodyCap) characters]" : r.resBody
        failures = r.failures; dataRow = r.dataRow
    }

    /// Tolerant reader: every field except the timestamp is optional, so future versions can add fields freely.
    init?(json j: JSON) {
        guard let t = j["ts"]?.number else { return nil }
        ts = Date(timeIntervalSince1970: t)
        id = j["id"]?.text ?? id
        runID = j["runID"]?.text ?? ""
        iteration = Int(j["iteration"]?.number ?? 0)
        name = j["name"]?.text ?? ""; method = j["method"]?.text ?? ""; url = j["url"]?.text ?? ""
        reqHeaders = Self.headers(j["reqHeaders"]); reqBody = j["reqBody"]?.text ?? ""
        code = Int(j["code"]?.number ?? 0); status = j["status"]?.text ?? ""; timeMs = Int(j["timeMs"]?.number ?? 0)
        resHeaders = Self.headers(j["resHeaders"]); resBody = j["resBody"]?.text ?? ""
        failures = (j["failures"]?.list ?? []).compactMap { $0.text }
        dataRow = (j["data"]?.dict ?? [:]).mapValues { $0.text ?? "" }
    }

    private static func headers(_ j: JSON?) -> [KV] {
        (j?.list ?? []).map { KV(key: $0["k"]?.text ?? "", value: $0["v"]?.text ?? "") }
    }
    private static func headersJSON(_ hs: [KV]) -> JSON {
        .arr(hs.map { .obj(["k": .str($0.key), "v": .str($0.value)]) })
    }
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    func toJSON() -> JSON {
        var o: [String: JSON] = [:]
        o["v"] = .num(1)                                                    // history line format version
        o["id"] = .str(id)
        o["ts"] = .num((ts.timeIntervalSince1970 * 1000).rounded() / 1000)  // machine-readable
        o["at"] = .str(Self.iso.string(from: ts))                           // human-readable duplicate
        o["runID"] = .str(runID); o["iteration"] = .num(Double(iteration))
        o["name"] = .str(name); o["method"] = .str(method); o["url"] = .str(url)
        o["reqHeaders"] = Self.headersJSON(reqHeaders); o["reqBody"] = .str(reqBody)
        o["code"] = .num(Double(code)); o["status"] = .str(status); o["timeMs"] = .num(Double(timeMs))
        o["resHeaders"] = Self.headersJSON(resHeaders); o["resBody"] = .str(resBody)
        o["failures"] = .arr(failures.map { .str($0) })
        if !dataRow.isEmpty { o["data"] = .obj(dataRow.mapValues { .str($0) }) }
        return .obj(o)
    }

    var asResult: ExecResult {
        var r = ExecResult(iteration: iteration)
        r.name = name; r.method = method; r.url = url; r.status = status
        r.code = code; r.time = timeMs
        r.reqHeaders = reqHeaders; r.reqBody = reqBody
        r.resHeaders = resHeaders; r.resBody = resBody
        r.failures = failures; r.started = ts; r.runID = runID; r.dataRow = dataRow
        return r
    }
}

/// One finished (or stopped) Runner run: the line in the run list. The executions themselves stay in the history files of their requests (found again by `id` = runID).
struct RunRecord: Identifiable {
    var id = ""                          // runID shared by all executions of the run
    var ts = Date(), end = Date()
    var target = ""                      // name of the collection / folder / request that was run
    var requests = 0, failed = 0, iterations = 1
    var stopped = false
    var nodes: [String] = []             // request ids whose history files hold the executions
    var dataFile = "", dataRows = 0      // data file (CSV/JSON) used by the run, with its row count; empty when none

    init(id: String, ts: Date, end: Date, target: String, requests: Int, failed: Int, iterations: Int, stopped: Bool, nodes: [String], dataFile: String = "", dataRows: Int = 0) {
        self.id = id; self.ts = ts; self.end = end; self.target = target; self.requests = requests; self.failed = failed
        self.iterations = iterations; self.stopped = stopped; self.nodes = nodes
        self.dataFile = dataFile; self.dataRows = dataRows
    }
    init?(json j: JSON) {
        guard let t = j["ts"]?.number, let id = j["id"]?.text, !id.isEmpty else { return nil }
        self.id = id; ts = Date(timeIntervalSince1970: t)
        end = Date(timeIntervalSince1970: j["end"]?.number ?? t)
        target = j["target"]?.text ?? ""
        requests = Int(j["requests"]?.number ?? 0); failed = Int(j["failed"]?.number ?? 0); iterations = Int(j["iterations"]?.number ?? 1)
        stopped = (j["stopped"]?.number ?? 0) != 0
        nodes = (j["nodes"]?.list ?? []).compactMap { $0.text }
        dataFile = j["dataFile"]?.text ?? ""; dataRows = Int(j["dataRows"]?.number ?? 0)
    }
    func toJSON() -> JSON {
        var o: [String: JSON] = [:]
        o["v"] = .num(1); o["id"] = .str(id)
        o["ts"] = .num((ts.timeIntervalSince1970 * 1000).rounded() / 1000)      // also read by the retention cleanup
        o["end"] = .num((end.timeIntervalSince1970 * 1000).rounded() / 1000)
        o["target"] = .str(target)
        o["requests"] = .num(Double(requests)); o["failed"] = .num(Double(failed)); o["iterations"] = .num(Double(iterations))
        o["stopped"] = .num(stopped ? 1 : 0)
        o["nodes"] = .arr(nodes.map { .str($0) })
        if !dataFile.isEmpty { o["dataFile"] = .str(dataFile); o["dataRows"] = .num(Double(dataRows)) }
        return .obj(o)
    }
}

/// History lives next to the collections: `<storage folder>/history/<request id>.jsonl`, one JSON document per line.
/// Collection files are not touched (apart from the internal request id), so older data stays fully compatible.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var tick = 0                 // bumps after every change; views reload on it
    var log: (@MainActor (LogLevel, String) -> Void)?
    private let dirProvider: () -> URL
    init(dir: @escaping () -> URL) { dirProvider = dir }

    var directory: URL { dirProvider() }
    nonisolated static func fileName(_ nodeID: String) -> String {
        String(nodeID.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }) + ".jsonl"
    }
    private func file(_ nodeID: String) -> URL { directory.appendingPathComponent(Self.fileName(nodeID)) }
    func fileURL(_ nodeID: String) -> URL { file(nodeID) }

    /// Whole-history search of one request file (runs off the main thread): the executions that contain `query` anywhere, newest first,
    /// plus for each of them the first place where it was found (detail section, short snippet around the hit).
    nonisolated static func search(url: URL, query: String) -> (entries: [HistoryEntry], hits: [String: HistoryHit]) {
        guard let data = try? Data(contentsOf: url) else { return ([], [:]) }
        var out: [HistoryEntry] = []; var hits: [String: HistoryHit] = [:]
        for l in data.split(separator: 0x0A, omittingEmptySubsequences: true).reversed() {
            guard let j = JSON.parse(Data(l)), let e = HistoryEntry(json: j), let h = e.firstHit(query) else { continue }
            out.append(e); hits[e.id] = h
        }
        return (out, hits)
    }

    func append(_ r: ExecResult) {
        guard !r.nodeID.isEmpty else {
            log?(.warn, L("execution of \"%@\" has no request id — not recorded in history", "\(r.name)")); return
        }
        var line = HistoryEntry(result: r).toJSON().compactData(); line.append(0x0A)
        let url = file(r.nodeID)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: url.path) {
                let h = try FileHandle(forWritingTo: url)
                defer { try? h.close() }
                try h.seekToEnd(); try h.write(contentsOf: line)
            } else {
                try line.write(to: url)
            }
            tick += 1
            log?(.debug, L("history: recorded %@ \"%@\" → %@, %@ KB → %@", "\(r.method)", "\(r.name)", "\(r.code)", "\(max(1, line.count / 1024))", "\(url.lastPathComponent)"))
        } catch {
            log?(.error, L("cannot write history (%@): %@", "\(url.path)", "\(error.localizedDescription)"))
        }
    }

    /// Newest first. Only the latest `limit` entries are parsed; `total` is the number of lines in the file.
    func load(_ nodeID: String, limit: Int = 500) -> (entries: [HistoryEntry], total: Int) {
        let url = file(nodeID)
        guard let data = try? Data(contentsOf: url) else { return ([], 0) }
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        var out: [HistoryEntry] = []; var bad = 0
        for l in lines.suffix(limit) {
            if let j = JSON.parse(Data(l)), let e = HistoryEntry(json: j) { out.append(e) } else { bad += 1 }
        }
        if bad > 0 { log?(.warn, L("history file %@: %@ unreadable line(s) skipped", "\(url.lastPathComponent)", "\(bad)")) }
        return (out.reversed(), lines.count)
    }

    func clear(_ nodeID: String) {
        try? FileManager.default.removeItem(at: file(nodeID)); tick += 1
        log?(.info, L("history cleared for request %@", "\(nodeID)"))
    }
    /// Deletes the chosen executions of one request (their lines in its history file); unreadable lines are kept.
    func removeEntries(_ nodeID: String, ids: Set<String>) {
        let url = file(nodeID)
        guard !ids.isEmpty, let data = try? Data(contentsOf: url) else { return }
        var keep = Data(); var dropped = 0
        for l in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            if let j = JSON.parse(Data(l)), let id = j["id"]?.text, ids.contains(id) { dropped += 1 }
            else { keep.append(contentsOf: l); keep.append(0x0A) }
        }
        guard dropped > 0 else { return }
        if keep.isEmpty { try? FileManager.default.removeItem(at: url) } else { try? keep.write(to: url, options: .atomic) }
        tick += 1
        log?(.info, L("history: deleted %@ execution(s) of request %@", "\(dropped)", "\(nodeID)"))
    }
    func remove(_ nodeIDs: [String]) {
        guard !nodeIDs.isEmpty else { return }
        for id in nodeIDs { try? FileManager.default.removeItem(at: file(id)) }
        tick += 1
    }

    // MARK: Runner runs (list of past runs: `<history folder>/_runs.jsonl`, one line per run; the retention cleanup covers it too)
    private var runsURL: URL { directory.appendingPathComponent("_runs.jsonl") }

    func appendRun(_ r: RunRecord) {
        var line = r.toJSON().compactData(); line.append(0x0A)
        let url = runsURL
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: url.path) {
                let h = try FileHandle(forWritingTo: url)
                defer { try? h.close() }
                try h.seekToEnd(); try h.write(contentsOf: line)
            } else { try line.write(to: url) }
            tick += 1
            log?(.debug, L("history: recorded run \"%@\" (%@ request(s), %@ failed)", "\(r.target)", "\(r.requests)", "\(r.failed)"))
        } catch { log?(.error, L("cannot write run list (%@): %@", "\(url.path)", "\(error.localizedDescription)")) }
    }
    /// Newest first.
    func loadRuns(limit: Int = 200) -> (runs: [RunRecord], total: Int) {
        guard let data = try? Data(contentsOf: runsURL) else { return ([], 0) }
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        var out: [RunRecord] = []
        for l in lines.suffix(limit) { if let j = JSON.parse(Data(l)), let r = RunRecord(json: j) { out.append(r) } }
        return (out.reversed(), lines.count)
    }
    func removeRuns(ids: Set<String>) {
        guard !ids.isEmpty, let data = try? Data(contentsOf: runsURL) else { return }
        var keep = Data()
        for l in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            if let j = JSON.parse(Data(l)), let id = j["id"]?.text, ids.contains(id) { continue }
            keep.append(contentsOf: l); keep.append(0x0A)
        }
        if keep.isEmpty { try? FileManager.default.removeItem(at: runsURL) } else { try? keep.write(to: runsURL, options: .atomic) }
        tick += 1
    }
    func clearRuns() { try? FileManager.default.removeItem(at: runsURL); tick += 1 }

    /// The executions of one run, read back from the history files of its requests (oldest first). Executions already removed from a request's history are simply missing.
    nonisolated static func loadRun(dir: URL, rec: RunRecord) -> [ExecResult] {
        let key = Data(rec.id.utf8)
        var out: [ExecResult] = []
        for node in rec.nodes {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(fileName(node))) else { continue }
            for l in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
                guard l.range(of: key) != nil, let j = JSON.parse(Data(l)), let e = HistoryEntry(json: j), e.runID == rec.id else { continue }
                var r = e.asResult; r.nodeID = node; out.append(r)
            }
        }
        return out.sorted { $0.started < $1.started }
    }

    // MARK: Retention
    struct PruneResult { var files = 0, removedFiles = 0, removedEntries = 0, kept = 0 }

    /// Removes executions older than `cutoff`. Runs on a background queue. Unreadable lines are never deleted.
    nonisolated static func prune(dir: URL, cutoff: Date) -> PruneResult {
        var res = PruneResult()
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return res }
        let cut = cutoff.timeIntervalSince1970
        for n in names where n.hasSuffix(".jsonl") {
            let url = dir.appendingPathComponent(n)
            guard let data = try? Data(contentsOf: url) else { continue }
            res.files += 1
            var keep: [Data] = []; var dropped = 0
            for l in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
                if let t = timestamp(of: l), t < cut { dropped += 1 } else { keep.append(Data(l)) }
            }
            res.kept += keep.count; res.removedEntries += dropped
            guard dropped > 0 else { continue }
            if keep.isEmpty {
                try? fm.removeItem(at: url); res.removedFiles += 1
            } else {
                var out = Data(); for k in keep { out.append(k); out.append(0x0A) }
                try? out.write(to: url, options: .atomic)
            }
        }
        return res
    }

    /// Timestamp of one history line without parsing its (possibly huge) bodies: with sorted keys `"ts":` sits near the end.
    nonisolated static func timestamp(of line: Data) -> Double? {
        let tail = line.suffix(2000)
        guard let r = tail.range(of: Data("\"ts\":".utf8)) else { return JSON.parse(Data(line))?["ts"]?.number }
        var num = ""
        for b in tail[r.upperBound...] {
            if (b >= 48 && b <= 57) || b == 46 || b == 45 || b == 43 || b == 101 || b == 69 { num.append(Character(UnicodeScalar(b))) } else { break }
        }
        return Double(num)
    }
}
