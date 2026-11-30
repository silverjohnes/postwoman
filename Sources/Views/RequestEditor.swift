import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Single request editor
struct RequestEditor: View {
    @EnvironmentObject var store: Store
    @ObservedObject var node: Node
    @State private var sub: Int         // 0 Params, 1 Headers, 2 Body, 3 Scripts, 4 History
    @State private var scriptSub: Int   // 0 PreScript, 1 PostScript
    init(node: Node) {
        _node = ObservedObject(wrappedValue: node)
        _sub = State(initialValue: node.uiTab); _scriptSub = State(initialValue: node.uiScriptTab)      // come back to the tab that was open
    }
    @AppStorage("showCurlPanel") private var showCurl = false
    @AppStorage("resultPaneWidth") private var resultWidth = 460.0          // width of the result half-screen: drag its left edge
    @State private var showResult = true          // the result half-screen; × hides it until the next send

    static let bodyModes: [(String, String)] = [("none", "none"), ("formdata", "form-data"), ("urlencoded", "x-www-form-urlencoded"), ("raw", "raw"), ("binary", "binary")]

    private var tabs: [(Int, String)] {
        [(0, L("Params") + (node.params.isEmpty ? "" : " (\(node.params.filter(\.enabled).count))")),
         (1, L("Headers") + (node.headers.isEmpty ? "" : " (\(node.headers.count))")),
         (2, L("Body") + (node.bodyMode == "none" ? "" : " •")),
         (3, L("Scripts") + (node.preScript.isEmpty && node.testScript.isEmpty ? "" : " •")),
         (4, L("History"))]
    }

    var body: some View {
        GeometryReader { geo in
            let curlW: CGFloat = showCurl ? 381 : 0
            let maxPane = max(300, geo.size.width - curlW - 320)                // the editor always keeps at least 320 pt
            let paneW = min(max(CGFloat(resultWidth), 300), maxPane)
            HStack(spacing: 0) {
                editor.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
                if let pane = resultPane {
                    ResizeHandle(width: $resultWidth, minWidth: 300, maxWidth: maxPane)
                    pane.frame(width: paneW).clipped()
                }
                if showCurl {
                    Divider()
                    CurlPanel(node: node) { showCurl = false }.frame(width: 380)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .onChange(of: store.singleRunNode) { if store.singleRunNode == node.stableID { showResult = true } }
        .onChange(of: sub) { node.uiTab = sub }
        .onChange(of: scriptSub) { node.uiScriptTab = scriptSub }
        .onChange(of: store.authAlert) { if store.authAlert == node.id { sub = 1 } }
        .onAppear { if node.uiFocusURL { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { node.uiFocusURL = false } } }
        .onAppear { if node.uiRefocus { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { node.uiRefocus = false } } }
    }

    /// The result of this request as sent from this tab (a mass run in the Runner tab has its own list there).
    private var resultPane: AnyView? {
        guard showResult else { return nil }
        let sending = store.singleRunNode == node.stableID && store.runner.state != .idle
        let result = store.singleResults[node.stableID]
        guard sending || result != nil else { return nil }
        return AnyView(
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Result").font(.headline)
                    Spacer()
                    CloseButton(help: "Hide") { showResult = false }
                }
                if sending {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Sending request…").foregroundStyle(.secondary)
                        Spacer()
                        Button("Stop", role: .destructive) { store.runner.stop() }.controlSize(.small)
                    }
                    Spacer(minLength: 0)
                } else if let r = result {
                    ResultDetail(r: r).id(r.id)
                }
            }
            .padding(10)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        )
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Name", text: $node.name).textFieldStyle(.plain).font(.title3.bold())
                Button { showCurl.toggle() } label: { Text("</>").font(.system(.body, design: .monospaced).bold()) }
                    .help("curl").buttonStyle(.bordered).tint(showCurl ? Color.accentColor : Color.secondary)
            }
            HStack {
                Picker("", selection: $node.method) { ForEach(["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"], id: \.self) { Text($0) } }.frame(width: 110).labelsHidden()
                VarField(text: $node.url, placeholder: L("URL"), mono: true, autofocus: node.uiFocusURL, pathSelect: true, onBeginEditing: { showResult = false }).frame(maxWidth: .infinity).frame(height: 24)
                Button("Run") { store.run() }.buttonStyle(.borderedProminent)
            }
            HStack {
                TabStrip(items: tabs, selection: $sub)
                Spacer(minLength: 0)
            }
            switch sub {
            case 0: paramsTab
            case 1: headersTab
            case 2: bodyTab
            case 3: scriptsTab
            default: HistoryTab(history: store.history, node: node)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    // MARK: Headers
    private var headersTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            let inh = store.inherited(for: node)
            if !inh.isEmpty {
                GroupBox("Inherited from folders (read-only)") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(inh) { i in
                            let over = node.headers.contains { $0.key.caseInsensitiveCompare(i.h.key) == .orderedSame }
                            HStack(spacing: 8) {
                                Image(systemName: "lock.fill").font(.caption)
                                Text(i.h.key).font(.system(.body, design: .monospaced)).frame(width: 180, alignment: .leading)
                                Text(i.h.value).font(.system(.body, design: .monospaced)).strikethrough(over).lineLimit(1)
                                Spacer()
                                Text(L("from %@", "\(i.from)") + (over ? L(" · overridden below") : "")).font(.caption)
                            }.foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            AuthBanner(node: node)
            HeadersEditor(items: $node.headers, memoKey: node.stableID + ":headers", auto: node.autoHeaders(effective: Node.merge(inh.map(\.h), node.headers)),
                          removed: node.disabledAuto.sorted(),
                          onRemoveAuto: { node.disabledAuto.insert($0.lowercased()) }, onRestoreAuto: { node.disabledAuto.remove($0.lowercased()) })
        }
    }

    // MARK: Body
    private var bodyModeItems: [(String, String)] {
        var m = Self.bodyModes
        if !m.contains(where: { $0.0 == node.bodyMode }) { m.append((node.bodyMode, node.bodyMode)) }
        return m
    }
    private var bodyTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TabStrip(items: bodyModeItems, selection: $node.bodyMode)
                if node.bodyMode == "raw" {
                    Picker("", selection: $node.rawLang) {
                        Text("Text").tag("text"); Text("JSON").tag("json"); Text("JavaScript").tag("javascript"); Text("HTML").tag("html"); Text("XML").tag("xml")
                    }.frame(width: 130).labelsHidden()
                    if node.rawLang == "json" {
                        JSONStatus(text: node.body)
                        Button("Beautify") { beautify() }.disabled(node.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Spacer(minLength: 0)
            }
            switch node.bodyMode {
            case "none": Placeholder("This request does not have a body")
            case "formdata": FormEditor(rows: $node.formData, memoKey: node.stableID + ":form")
            case "urlencoded": HeadersEditor(items: $node.urlencoded, memoKey: node.stableID + ":urlencoded", addTitle: "Add field")
            case "raw": FoundEditor(text: $node.body, syntax: node.rawLang == "json" ? .json : node.rawLang == "javascript" ? .javascript : .plain, autofocus: node.uiRefocus)
            case "binary": binaryPane
            default: Placeholder("This body type is kept as imported and cannot be edited here")
            }
        }
    }
    private var binaryPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "doc")
                Text(node.binaryPath.isEmpty ? L("No file selected") : (node.binaryPath as NSString).lastPathComponent)
                    .font(.system(.body, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Button("Select file…") { if let p = Attachments.pick() { node.binaryPath = p } }
                if !node.binaryPath.isEmpty { Button("Remove") { node.binaryPath = "" } }
            }
            Text("The file is sent as the raw body. It is copied into the storage folder (files).").font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
    }

    // MARK: Scripts
    private var scriptsTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            TabStrip(items: [(0, "PreScript" + (node.preScript.isEmpty ? "" : " •")), (1, "PostScript" + (node.testScript.isEmpty ? "" : " •"))], selection: $scriptSub)
            if scriptSub == 0 {
                ScriptPane(text: $node.preScript, title: "PreScript",
                           hint: "JavaScript, runs before the request: pm.request, pm.globals, pm.sendRequest, console.log… (Postman API)", autofocus: node.uiRefocus)
            } else {
                ScriptPane(text: $node.testScript, title: "PostScript",
                           hint: "JavaScript, runs after the response: pm.response, pm.test, pm.globals, pm.visualizer.set(template, data) → Visualize tab of the result", autofocus: node.uiRefocus)
            }
        }
    }

    var paramsTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            HeadersEditor(items: $node.params, memoKey: node.stableID + ":params", addTitle: "Add parameter")
        }
    }
    func beautify() {
        let strict = JSONFormat.beautify(node.body)
        let partial = strict == nil
        guard let b = strict ?? JSONFormat.beautify(node.body, lenient: true) else { return }
        if partial {      // not valid JSON: the correct parts are formatted anyway
            NSSound.beep(); store.log("body", "Beautify of \"\(node.name)\": body is not valid JSON, only its correct parts were formatted", .warn)
        }
        if b != node.body { node.body = b; store.log("body", "Beautified JSON body of \"\(node.name)\"", .debug) }
    }
}

// MARK: Authorization banner (Headers tab)
struct AuthBanner: View {
    @EnvironmentObject var store: Store
    @ObservedObject var node: Node
    var body: some View {
        let problem = node.authProblem, note = node.authNote
        if problem != nil || note != nil {
            let alert = store.authAlert == node.id
            VStack(alignment: .leading, spacing: 4) {
                if let note { Label(note, systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary) }
                if let problem {
                    HStack(spacing: 8) {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
                        if alert { Button("Run anyway") { store.authAlert = nil; store.run(force: true) }.controlSize(.small) }
                    }
                }
            }
            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(alert ? Color.red.opacity(0.25) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(alert ? Color.red : Color.clear, lineWidth: 2))
            .animation(.easeInOut(duration: 0.3), value: alert)
        }
    }
}

// MARK: curl panel
struct CurlPanel: View {
    @EnvironmentObject var store: Store
    @ObservedObject var node: Node
    let close: () -> Void
    @AppStorage("curlSubstitute") private var substitute = true
    private var text: String { node.curl(headers: store.inherited(for: node).map(\.h), vars: substitute ? store.globals : nil) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("curl").font(.system(.body, design: .monospaced).bold())
                Spacer()
                CopyButton(curl: true, onCopied: { DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { close() } }) { text }       // the panel closes 0.75 s after copying
                CloseButton { close() }
            }
            Toggle("Substitute variables", isOn: $substitute).toggleStyle(.checkbox).font(.caption)
            CodeText(text: text, syntax: .curl, size: 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Select any part of the command to copy only it.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
    }
}

struct JSONStatus: View {
    let text: String
    var body: some View {
        // `//` comments are ignored (never an error); {{variables}} are replaced by a literal so Postman templates still validate
        let stripped = JSONFormat.withoutComments(text)
        let t = stripped.replacingOccurrences(of: "\\{\\{[^}]*\\}\\}", with: "1", options: .regularExpression)
        if stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { EmptyView() }
        else if (try? JSONSerialization.jsonObject(with: Data(t.utf8), options: .fragmentsAllowed)) != nil {
            Label("Valid JSON", systemImage: "checkmark.circle").foregroundStyle(.green).font(.caption)
        } else { Label("Invalid JSON", systemImage: "xmark.circle").foregroundStyle(.red).font(.caption) }
    }
}

/// Width of the "name" column in the key / value tables: fitted to the longest name by default; dragged by hand it is remembered per request and table.
enum KeyColumn {
    private static let storeKey = "kvKeyWidths"
    static func saved(_ id: String?) -> Double? {
        guard let id else { return nil }
        return (UserDefaults.standard.dictionary(forKey: storeKey) as? [String: Double])?[id]
    }
    static func save(_ id: String?, _ w: Double?) {
        guard let id else { return }
        var d = (UserDefaults.standard.dictionary(forKey: storeKey) as? [String: Double]) ?? [:]
        d[id] = w
        UserDefaults.standard.set(d, forKey: storeKey)
    }
    static func fit(_ keys: [String]) -> Double {
        let f = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let longest = keys.map { ($0 as NSString).size(withAttributes: [.font: f]).width }.max() ?? 0
        return min(400, max(120, Double(longest) + 28))
    }
}

/// The thin bar between the name and the value field: drag to resize the name column (AppKit mouse tracking, so it works inside a List),
/// double-click = fit to the longest name again.
struct ColumnGrip: NSViewRepresentable {
    @Binding var width: Double
    var onEnd: () -> Void
    var onReset: () -> Void
    func makeNSView(context: Context) -> GripView { GripView() }
    func updateNSView(_ v: GripView, context: Context) {
        let w = _width
        v.getWidth = { w.wrappedValue }; v.setWidth = { w.wrappedValue = $0 }; v.onEnd = onEnd; v.onReset = onReset
    }
    final class GripView: NSView {
        var getWidth: () -> Double = { 0 }, setWidth: (Double) -> Void = { _ in }, onEnd: () -> Void = {}, onReset: () -> Void = {}
        private var startX: CGFloat = 0, startW = 0.0
        override var mouseDownCanMoveWindow: Bool { false }
        override var intrinsicContentSize: NSSize { NSSize(width: 7, height: 20) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func draw(_ r: NSRect) {
            NSColor.secondaryLabelColor.withAlphaComponent(0.35).setFill()
            NSRect(x: bounds.midX - 0.5, y: 1, width: 1, height: bounds.height - 2).fill()
        }
        override func mouseDown(with e: NSEvent) {
            if e.clickCount == 2 { onReset(); return }
            startX = e.locationInWindow.x; startW = getWidth()
        }
        override func mouseDragged(with e: NSEvent) { setWidth(max(70, startW + Double(e.locationInWindow.x - startX))) }
        override func mouseUp(with e: NSEvent) { if e.clickCount < 2 { onEnd() } }
    }
}

struct HeadersEditor: View {
    @Binding var items: [KV]
    var memoKey: String? = nil                // where the name column width is remembered (request id + table)
    @State private var manual: Double?
    @State private var autoW = 160.0
    @State private var viewW = 800.0
    private var keyW: Double { manual ?? autoW }
    private var maxKeyW: Double { max(120, viewW - 240) }          // the value field always keeps some room
    var addTitle = "Add header"
    var auto: [KV] = []                       // read-only rows added by the runtime
    var removed: [String] = []                // auto headers the user removed: they are not sent and not listed, only offered for restoring
    var onRemoveAuto: (String) -> Void = { _ in }
    var onRestoreAuto: (String) -> Void = { _ in }
    var body: some View {
        List {
            ForEach($items) { $h in
                HStack {
                    Toggle("", isOn: $h.enabled).labelsHidden()
                    HStack(spacing: 2) {         // the bar sits only a little wider than its grab area
                        VarField(text: $h.key, placeholder: L("Key")).frame(width: min(keyW, maxKeyW), height: 24)
                        ColumnGrip(width: Binding(get: { min(keyW, maxKeyW) }, set: { manual = min($0, maxKeyW) }), onEnd: { KeyColumn.save(memoKey, manual) }, onReset: { manual = nil; KeyColumn.save(memoKey, nil) }).frame(width: 7, height: 20)
                        VarField(text: $h.value, placeholder: L("Value")).frame(height: 24)
                    }
                    Button { items.removeAll { $0.id == h.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            Button(LocalizedStringKey(addTitle)) { items.append(KV()) }
            if !auto.isEmpty {
                Section("Auto-generated headers (added by the runtime when the request is sent)") {
                    ForEach(auto) { a in
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill").font(.caption)
                            Text(a.key).frame(width: 150, alignment: .leading)
                            Text(a.value).lineLimit(1).truncationMode(.middle).textSelection(.enabled).strikethrough(!a.enabled)
                            Spacer(minLength: 0)
                            if a.enabled {
                                Button("Override") { items.append(KV(key: a.key, value: a.value == Node.calculated ? "" : a.value)) }.buttonStyle(.borderless).font(.caption)
                            }
                            if Node.removableAuto.contains(a.key.lowercased()) {
                                Button { onRemoveAuto(a.key) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Do not send this header")
                            } else {
                                Color.clear.frame(width: 16, height: 1)
                            }
                        }
                        .font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
            if !removed.isEmpty {
                Menu {
                    ForEach(removed, id: \.self) { k in Button(k) { onRestoreAuto(k) } }
                } label: { Text(L("Send this header again") + " (\(removed.count))…").font(.caption) }
                    .menuStyle(.borderlessButton).fixedSize()
            }
        }
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { viewW = $0 }
        .onAppear { manual = KeyColumn.saved(memoKey); autoW = KeyColumn.fit(items.map(\.key)) }
        .onChange(of: items.count) { autoW = KeyColumn.fit(items.map(\.key)) }
    }
}

// MARK: form-data editor: text fields and files
struct FormEditor: View {
    @Binding var rows: [FormRow]
    var memoKey: String? = nil
    @State private var manual: Double?
    @State private var autoW = 160.0
    @State private var viewW = 800.0
    private var keyW: Double { manual ?? autoW }
    private var maxKeyW: Double { max(120, viewW - 240) }          // the value field always keeps some room
    var body: some View {
        List {
            ForEach($rows) { $r in
                HStack {
                    Toggle("", isOn: $r.enabled).labelsHidden()
                    HStack(spacing: 2) {
                        VarField(text: $r.key, placeholder: L("Key")).frame(width: min(keyW, maxKeyW), height: 24)
                        ColumnGrip(width: Binding(get: { min(keyW, maxKeyW) }, set: { manual = min($0, maxKeyW) }), onEnd: { KeyColumn.save(memoKey, manual) }, onReset: { manual = nil; KeyColumn.save(memoKey, nil) }).frame(width: 7, height: 20)
                    }.padding(.trailing, -4)
                    Picker("", selection: $r.isFile) { Text("Text").tag(false); Text("File").tag(true) }.labelsHidden().frame(width: 80)
                    if r.isFile {
                        Text(r.src.isEmpty ? L("No file selected") : (r.src as NSString).lastPathComponent)
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.secondary)
                        Button("Select file…") { if let p = Attachments.pick() { r.src = p } }
                    } else {
                        VarField(text: $r.value, placeholder: L("Value")).frame(height: 24)
                    }
                    Button { rows.removeAll { $0.id == r.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            Button("Add field") { rows.append(FormRow()) }
        }
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { viewW = $0 }
        .onAppear { manual = KeyColumn.saved(memoKey); autoW = KeyColumn.fit(rows.map(\.key)) }
        .onChange(of: rows.count) { autoW = KeyColumn.fit(rows.map(\.key)) }
    }
}

/// Files chosen for form-data / binary bodies are copied into `<storage>/files`, so they stay readable between launches (App Sandbox).
enum Attachments {
    static func pick() -> String? {
        let p = NSOpenPanel(); p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let u = p.url else { return nil }
        let dir = StorageLocation.current.appendingPathComponent("files")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(String(UUID().uuidString.prefix(8)).lowercased() + "-" + u.lastPathComponent)
        do { try FileManager.default.copyItem(at: u, to: dest); return dest.path } catch { return u.path }
    }
}


/// A thin draggable edge: dragging to the left makes the pane on its right wider.
struct ResizeHandle: View {
    @Binding var width: Double
    let minWidth: CGFloat, maxWidth: CGFloat
    @State private var start: Double?
    var body: some View {
        Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1)
            .padding(.horizontal, 3).background(Color.clear).contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    if start == nil { start = width }
                    width = min(max((start ?? width) - Double(g.translation.width), Double(minWidth)), Double(maxWidth))
                }
                .onEnded { _ in start = nil })
    }
}
