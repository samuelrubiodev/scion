// forms.swift: the macOS 12-14 APIs real apps use (Whisky): a group box, a collapsible section in a list with a
// set of selected rows, a plain text field with focus state and an onSubmit action, a search field, a safe area inset,
// foregroundStyle, a stroked shape view, a progress view, the two-value onChange, namespaces, AppStorage of a URL and
// several commands. Prints "FORMS OK" when everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import AppKit

final class Model: ObservableObject {
    static let shared = Model()
    @Published var expanded = false
    @Published var selection: Set<Int> = [2]
    @Published var query = ""
    @Published var count = 0
    var submitted = 0
    var changes: [String] = []
    var namespaces: [Namespace.ID] = []
}

struct Root: View {
    @ObservedObject var m = Model.shared
    @FocusState var focused: Bool
    @Namespace var first
    @Namespace var second
    @State var name = ""
    @AppStorage("forms.url") var url: URL = URL(fileURLWithPath: "/tmp")
    var body: some View {
        VStack(spacing: 4) {
            GroupBox("Settings") { Text("Inside") }
            List(selection: $m.selection) {
                Section("Rows", isExpanded: $m.expanded) {
                    Text("Row A").tag(1)
                    Text("Row B").tag(2)
                }
            }
            .frame(height: 90)
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { m.submitted += 1 }
            Circle().stroke(Color.red, lineWidth: 2).frame(width: 20, height: 20)
            Text("Styled").foregroundStyle(Color.blue)
            ProgressView(value: 0.5)
            Text("Count \(m.count)")
                .onChange(of: m.count) { old, new in m.changes.append("\(old)->\(new)") }
            Button("Inc") { m.count += 1 }
            Text(url.path)
        }
        .frame(width: 360, height: 420)
        .searchable(text: $m.query, prompt: "Find")
        .safeAreaInset(edge: .bottom) { Text("Footer") }
        .onAppear {
            m.namespaces = [first, second]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() }
        }
    }
}

struct One: Commands { var body: some Commands { CommandMenu("One") { Button("A") {} } } }
struct Two: Commands { var body: some Commands { CommandMenu("Two") { Button("B") {} } } }

@main struct FormsApp: App {
    var body: some Scene {
        WindowGroup { Root() }
            .commands {
                One()
                Two()
            }
    }
}

enum Test {
    static var failures: [String] = []
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func pause(_ s: Double = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    static func line(_ tree: String, _ text: String) -> Int? {
        tree.split(separator: "\n").firstIndex { $0.hasSuffix("\"\(text)\"") }
    }
    static func y(_ tree: String, _ text: String) -> Int {
        guard let i = line(tree, text) else { return -999 }
        let l = tree.split(separator: "\n")[i], parts = l.split(separator: " ").filter { !$0.isEmpty }
        return Int(parts[1].split(separator: ",")[1]) ?? -999
    }
    static func fields(_ v: NSView) -> [NSTextField] {
        var r: [NSTextField] = []
        func walk(_ v: NSView) { if let f = v as? NSTextField, f.isEditable { r.append(f) }; v.subviews.forEach(walk) }
        walk(v)
        return r
    }
    static func run() {
        let m = Model.shared
        guard let w = NSApplication.shared.windows.first, let v = w.contentView else { print("FAIL: no window"); exit(1) }
        var t = _mwTestDump(v)
        if ProcessInfo.processInfo.environment["SCION_SWIFTUI_DUMP"] != nil { print(t) }
        for s in ["Settings", "Inside", "Rows", "Styled", "Count 0", "Inc", "Footer", "/tmp"] { ok(line(t, s) != nil, "\(s) shows") }
        ok(y(t, "Settings") < y(t, "Inside"), "the group box title above its content")
        ok(y(t, "Footer") > y(t, "Inc"), "the inset below the view (\(y(t, "Footer")) \(y(t, "Inc")))")
        ok(line(t, "Row A") == nil, "a collapsed section hides its rows")
        m.expanded = true
        pause()
        t = _mwTestDump(v)
        ok(line(t, "Row A") != nil && line(t, "Row B") != nil, "an expanded section shows its rows")

        let fs = fields(v)
        ok(fs.contains { $0.placeholderString == "Find" }, "a search field")
        if let name = fs.first(where: { $0.placeholderString == "Name" }) {
            ok(!name.isBezeled && !name.drawsBackground, "a plain text field")
            name.stringValue = "Bottle"
            _ = name.sendAction(name.action, to: name.target)
            pause()
            ok(m.submitted == 1, "onSubmit runs on Return (\(m.submitted))")
        } else { ok(false, "the name field") }

        ok(_mwTestTap(v, "Inc"), "press Inc")
        pause()
        ok(_mwTestTap(v, "Inc"), "press Inc again")
        pause()
        ok(m.changes == ["0->1", "1->2"], "onChange gets the old and new values (\(m.changes))")
        ok(m.namespaces.count == 2 && m.namespaces[0] != m.namespaces[1], "two namespaces differ")

        let menus = NSApplication.shared.mainMenu?.items.map { $0.title } ?? []
        ok(menus.contains("One") && menus.contains("Two"), "both commands add their menus (\(menus))")

        print(failures.isEmpty ? "FORMS OK" : "FORMS: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
}
