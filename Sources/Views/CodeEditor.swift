import SwiftUI
import AppKit

/// Plain-text code editor (NSTextView): no smart quotes/dashes/autocorrect (they break JavaScript), monospaced, undo, wraps lines.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var syntax: Syntax = .plain
    var autofocus = false
    var find = ""                                 // case-insensitive; hits are marked, the current one is scrolled to
    var findIndex = 0
    var onCount: ((Int) -> Void)? = nil

    final class Coord: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        var shown: Syntax?
        let marks = MarkState()
        var ruler: FindRulerView?
        weak var tv: NSTextView?
        var pend: DispatchWorkItem?
        @objc func themeChanged(_ n: Notification) {
            MainActor.assumeIsolated { if let tv, let st = tv.textStorage, !tv.hasMarkedText() { Highlighter.apply(to: st, syntax: parent.syntax, size: 12) } }
        }
        @objc func selChanged(_ n: Notification) {          // the same text as the selection is marked elsewhere (after a short pause)
            pend?.cancel()
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self, let tv = self.tv { self.remark(tv, scroll: false) } } }
            pend = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: w)
        }
        var lastFind = "", lastIdx = -1
        /// Each editor owns its undo stack. With the window's shared manager, entries of an editor that SwiftUI has already destroyed
        /// (switching requests, ⌘Z of the request tree) pointed at freed memory and crashed on the next ⌘Z.
        let undo = UndoManager()
        init(_ p: CodeEditor) { parent = p }
        func undoManager(for view: NSTextView) -> UndoManager? { undo }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            if parent.text != tv.string { parent.text = tv.string }
            if !tv.hasMarkedText(), let st = tv.textStorage { Highlighter.apply(to: st, syntax: parent.syntax, size: 12) }
            if !parent.find.isEmpty || !marks.find.isEmpty || !marks.occ.isEmpty { MainActor.assumeIsolated { remark(tv, scroll: false) } }       // typing moves the hits
        }
        @MainActor func remark(_ tv: NSTextView, scroll: Bool) {
            lastFind = parent.find; lastIdx = parent.findIndex
            let n = FindMarks.apply(tv, find: parent.find, index: parent.findIndex, scroll: scroll, selected: FindMarks.selectedText(tv), state: marks, ruler: ruler)
            if let cb = parent.onCount { DispatchQueue.main.async { cb(n) } }
        }
    }
    func makeCoordinator() -> Coord { Coord(self) }
    static func dismantleNSView(_ nv: NSView, coordinator: Coord) {
        coordinator.undo.removeAllActions()
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.pend?.cancel()
        ((nv as? FindContainer)?.scroll.documentView as? NSTextView)?.delegate = nil
    }

    func makeNSView(context: Context) -> NSView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true; sv.hasHorizontalScroller = false; sv.autohidesScrollers = true; sv.borderType = .lineBorder
        let tv = CommentTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        tv.minSize = NSSize(width: 0, height: 0); tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true; tv.isHorizontallyResizable = false; tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true; tv.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        sv.documentView = tv
        tv.commentable = syntax == .javascript
        tv.delegate = context.coordinator
        tv.isRichText = false; tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textColor = .labelColor
        tv.drawsBackground = true; tv.backgroundColor = .textBackgroundColor
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.string = text
        if let st = tv.textStorage { Highlighter.apply(to: st, syntax: syntax, size: 12) }
        if autofocus {
            DispatchQueue.main.async { sv.window?.makeFirstResponder(tv); tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0)) }
        }
        let box = FindContainer(scroll: sv)
        context.coordinator.ruler = box.ruler; context.coordinator.tv = tv
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coord.selChanged(_:)), name: NSTextView.didChangeSelectionNotification, object: tv)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coord.themeChanged(_:)), name: .codeThemeChanged, object: nil)
        return box
    }
    func updateNSView(_ nv: NSView, context: Context) {
        context.coordinator.parent = self
        guard let sv = (nv as? FindContainer)?.scroll, let tv = sv.documentView as? NSTextView else { return }
        (tv as? CommentTextView)?.commentable = syntax == .javascript
        let c = context.coordinator
        if tv.string == text {
            if c.shown != syntax, let st = tv.textStorage { c.shown = syntax; Highlighter.apply(to: st, syntax: syntax, size: 12) }
            if c.lastFind != find || c.lastIdx != findIndex { c.remark(tv, scroll: true) }
            return
        }
        context.coordinator.shown = syntax
        context.coordinator.undo.removeAllActions()                // the text was replaced from outside: old typing history no longer matches
        let sel = tv.selectedRange()
        tv.string = text
        if let st = tv.textStorage { Highlighter.apply(to: st, syntax: syntax, size: 12) }
        tv.setSelectedRange(NSRange(location: min(sel.location, (text as NSString).length), length: 0))
        c.marks.find = []; c.marks.occ = []; if !find.isEmpty { c.remark(tv, scroll: false) }
    }
}

/// NSTextView that toggles `//` comments on the selected lines with ⌘/ (in scripts). Handled here, as a key equivalent, so the system never sees the shortcut
/// (it must not leave full-screen mode). Works on any keyboard layout: the physical "/" key is matched by key code.
final class CommentTextView: NSTextView {
    var commentable = false
    /// Triple click inside a quoted string selects the text of that string (not the whole line). Double click (a word) is unchanged.
    override func mouseDown(with event: NSEvent) {
        if openLink(at: event) { return }
        if event.clickCount == 3, let r = quotedRange(at: event) { setSelectedRange(r); return }
        super.mouseDown(with: event)
    }
    override func insertText(_ string: Any, replacementRange: NSRange) {
        if surroundSelection(of: self, with: string) { return }
        if autoPair(string, replacementRange) { return }
        super.insertText(string, replacementRange: replacementRange)
    }
    /// Typing `"` or `{` with nothing selected inserts the closing character after the cursor; typing the closing character (`"`, `}`) right before an identical one just steps over it.
    /// The pair is added only when the next character is the end of the text, a space/line break or a closing character, so typing in front of existing text stays plain; `\"` (escaped quote) is plain too.
    private func autoPair(_ string: Any, _ replacementRange: NSRange) -> Bool {
        guard let t = (string as? String) ?? (string as? NSAttributedString)?.string, t == "\"" || t == "{" || t == "}",
              selectedRange().length == 0, !hasMarkedText(), replacementRange.location == NSNotFound || replacementRange.length == 0 else { return false }
        let ns = self.string as NSString
        let at = selectedRange().location
        let next: unichar? = at < ns.length ? ns.character(at: at) : nil
        let prev: unichar? = at > 0 ? ns.character(at: at - 1) : nil
        if let n = next, String(utf16CodeUnits: [n], count: 1) == (t == "{" ? "}" : t), t != "{" {
            if t == "\"", prev == 0x5C { return false }
            setSelectedRange(NSRange(location: at + 1, length: 0)); return true                                  // step over the closing character
        }
        guard t != "}", prev != 0x5C || t == "{" else { return false }
        if let n = next, !(n == 0x20 || n == 0x09 || n == 0x0A || n == 0x0D || ")]}\",:;".utf16.contains(n)) { return false }
        super.insertText(t == "{" ? "{}" : "\"\"", replacementRange: replacementRange)
        setSelectedRange(NSRange(location: at + 1, length: 0))
        return true
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if commentable, mods == .command, e.keyCode == 44 || e.charactersIgnoringModifiers == "/", window?.firstResponder === self {
            toggleComment(); return true
        }
        return super.performKeyEquivalent(with: e)
    }
    func toggleComment() {
        let ns = string as NSString
        let sel = selectedRange()
        var probe = sel
        if sel.length > 0, ns.character(at: NSMaxRange(sel) - 1) == 10 { probe.length -= 1 }      // a selection that ends right after a line break does not include the next line
        let lr = ns.lineRange(for: probe)
        let hadNewline = lr.length > 0 && ns.character(at: NSMaxRange(lr) - 1) == 10
        var lines = ns.substring(with: lr).components(separatedBy: "\n")
        if hadNewline { lines.removeLast() }
        func lead(_ l: String) -> Int { l.prefix { $0 == " " || $0 == "\t" }.count }
        let filled = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        let allCommented = !filled.isEmpty && filled.allSatisfy { lines[$0].dropFirst(lead(lines[$0])).hasPrefix("//") }
        if allCommented {
            for i in filled {
                var l = lines[i]; let at = l.index(l.startIndex, offsetBy: lead(l))
                var end = l.index(at, offsetBy: 2)
                if end < l.endIndex, l[end] == " " { end = l.index(after: end) }
                l.removeSubrange(at..<end); lines[i] = l
            }
        } else if !filled.isEmpty {
            let indent = filled.map { lead(lines[$0]) }.min() ?? 0
            for i in filled { var l = lines[i]; l.insert(contentsOf: "// ", at: l.index(l.startIndex, offsetBy: indent)); lines[i] = l }
        } else { return }
        let new = lines.joined(separator: "\n") + (hadNewline ? "\n" : "")
        guard shouldChangeText(in: lr, replacementString: new) else { return }
        replaceCharacters(in: lr, with: new)                      // goes through the undo manager: ⌘Z reverts the whole toggle
        didChangeText()
        let newLen = (new as NSString).length
        if sel.length == 0 { setSelectedRange(NSRange(location: max(lr.location, min(lr.location + newLen, sel.location + newLen - lr.length)), length: 0)) }
        else { setSelectedRange(NSRange(location: lr.location, length: newLen - (hadNewline ? 1 : 0))) }
    }
}

/// One script tab: explanation line + editor.
struct ScriptPane: View {
    @Binding var text: String
    let title: String
    let hint: LocalizedStringKey
    var autofocus = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title).bold()
                Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Text(L("%ld line(s)", text.isEmpty ? 0 : text.components(separatedBy: "\n").count)).font(.caption).foregroundStyle(.secondary)
            }
            CodeEditor(text: $text, syntax: .javascript, autofocus: autofocus).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}


/// Typing a bracket — `(`, `[`, `{`, `<` — or a quote — `"`, `'`, `` ` `` — over a selection wraps it in the pair and keeps the text selected, so a second `{` gives `{{ text }}` (variable syntax).
/// `{` also works on non-English layouts where that key types a letter (Russian "Х", Ukrainian "Х", …): Shift + the key that types `{` on the English one.
/// Returns false when it does not apply (nothing selected, another character): the caller inserts the character as usual.
@MainActor func surroundSelection(of tv: NSTextView, with string: Any) -> Bool {
    let typed = (string as? String) ?? (string as? NSAttributedString)?.string
    let sel = tv.selectedRange()
    guard sel.length > 0, !tv.hasMarkedText(), let t = typed else { return false }
    let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "<": ">", "\"": "\"", "'": "'", "`": "`"]
    var open = pairs[t] != nil ? t : nil
    if open == nil, t.count == 1, t.first?.isLetter == true, let e = NSApp.currentEvent, e.type == .keyDown, e.keyCode == 33,
       e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .shift { open = "{" }
    guard let o = open, let c = pairs[o] else { return false }
    let inner = (tv.string as NSString).substring(with: sel)
    guard tv.shouldChangeText(in: sel, replacementString: o + inner + c) else { return true }
    tv.textStorage?.replaceCharacters(in: sel, with: o + inner + c)
    tv.didChangeText()
    tv.setSelectedRange(NSRange(location: sel.location + 1, length: sel.length))
    return true
}

/// Field editor of the single-line fields: same surround behaviour as the code editor.
final class SurroundFieldEditor: NSTextView {
    var pathSelect = false                         // URL field: 3 clicks = the part between "/" and "/", 4 clicks = the whole address
    override func mouseDown(with event: NSEvent) {
        if pathSelect {
            if event.clickCount == 4 { selectAll(nil); return }
            if event.clickCount == 3 {
                let ns = string as NSString
                let idx = min(characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)), ns.length)
                var a = idx; while a > 0, ns.character(at: a - 1) != 0x2F { a -= 1 }
                var b = idx; while b < ns.length, ns.character(at: b) != 0x2F { b += 1 }
                if b > a { setSelectedRange(NSRange(location: a, length: b - a)); return }
            }
        }
        super.mouseDown(with: event)
    }
    override func insertText(_ string: Any, replacementRange: NSRange) {
        if !surroundSelection(of: self, with: string) { super.insertText(string, replacementRange: replacementRange) }
    }
}
final class SurroundCell: NSTextFieldCell {
    private var editor: SurroundFieldEditor?
    var pathSelect = false
    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        if editor == nil { let e = SurroundFieldEditor(); e.isFieldEditor = true; editor = e }
        editor?.pathSelect = pathSelect
        return editor
    }
}
final class SurroundTextField: NSTextField {
    override class var cellClass: AnyClass? { get { SurroundCell.self } set {} }
    var onClick: (() -> Void)?                     // a mouse click into the field (not a programmatic focus)
    override func mouseDown(with event: NSEvent) { onClick?(); super.mouseDown(with: event) }
}

extension NSTextView {
    /// ⌘-click on an http(s) link opens it in the default browser. Returns true when a link was opened (the click is then consumed).
    func openLink(at event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), event.clickCount == 1 else { return false }
        let ns = string as NSString
        guard ns.length > 0 else { return false }
        let idx = min(characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)), ns.length - 1)
        let line = ns.lineRange(for: NSRange(location: idx, length: 0))
        guard let re = try? NSRegularExpression(pattern: "https?://[^\\s\"'<>`{}|\\\\^]+") else { return false }
        for m in re.matches(in: string, range: line) where idx >= m.range.location && idx <= NSMaxRange(m.range) {
            var r = m.range
            // trailing punctuation is not part of the link
            while r.length > 0, ".,;:!?)]".contains(Character(UnicodeScalar(ns.character(at: NSMaxRange(r) - 1)) ?? " ")) { r.length -= 1 }
            if NSMaxRange(r) < ns.length, ns.character(at: NSMaxRange(r)) == 0x7B { return false }          // {{variable}} follows: not a real link yet
            let text = ns.substring(with: r)
            let encoded = text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "%#:/?&=@+;,$!*()[]~-._").union(.alphanumerics))
            if let u = URL(string: encoded ?? text) { NSWorkspace.shared.open(u); return true }
        }
        return false
    }
    /// Range of the text (without the quotes) of the "…" or '…' string under the mouse, on its own line; nil when the click is not inside one.
    func quotedRange(at event: NSEvent) -> NSRange? {
        let ns = string as NSString
        guard ns.length > 0 else { return nil }
        let idx = min(characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)), ns.length - 1)
        let line = ns.lineRange(for: NSRange(location: idx, length: 0))
        let end = NSMaxRange(line)
        var i = line.location
        while i < end {
            let c = ns.character(at: i)
            if c == 0x22 || c == 0x27 {                                   // only " and '; an escaped quote (\" \') is an ordinary character
                var j = i + 1
                while j < end, ns.character(at: j) != c, ns.character(at: j) != 10 { j += ns.character(at: j) == 0x5C ? 2 : 1 }   // \ escapes the next character
                guard j < end, ns.character(at: j) == c else { return nil }   // unclosed on this line
                if idx >= i && idx <= j { return NSRange(location: i + 1, length: j - i - 1) }
                i = j + 1
            } else { i += 1 }
        }
        return nil
    }
}

/// Read-only text of the result panes: a triple click selects the quoted string under the mouse, like in the editors.
final class ResultTextView: NSTextView {
    override func mouseDown(with event: NSEvent) {
        if openLink(at: event) { return }
        if event.clickCount == 3, let r = quotedRange(at: event) { setSelectedRange(r); return }
        super.mouseDown(with: event)
    }
}
