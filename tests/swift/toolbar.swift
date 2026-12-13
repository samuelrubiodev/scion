// toolbar.swift: a window's toolbar from .toolbar on its views: ToolbarItem with navigation, principal and automatic
// placements, a ToolbarItemGroup, an item under `if`, a toolbar of plain views in a child view; one bar above the
// content with the items in their places; pressing a toolbar button changes the content. Prints "TOOLBAR OK" when
// everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import AppKit

final class Model: ObservableObject {
    static let shared = Model()
    @Published var count = 0
    @Published var extra = true
}

struct Child: View {
    var body: some View {
        Text("Child").toolbar { Button("Plain") {} }
    }
}

struct Content: View {
    @ObservedObject var model = Model.shared
    var body: some View {
        VStack {
            Text("Count \(model.count)")
            Child()
        }
        .frame(width: 420, height: 160)
        .toolbar {
            ToolbarItem(placement: .navigation) { Button("Back") {} }
            ToolbarItem(placement: .principal) { Text("Center") }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Add") { model.count += 1 }
                Button("Remove") { model.count -= 1 }
            }
            if model.extra { ToolbarItem { Text("Extra") } }
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() } }
    }
}

enum Test {
    static var failures: [String] = []
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func pause(_ s: Double = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    /// the frame of the text node showing `text`: x, y, width, height
    static func frame(_ tree: String, _ text: String) -> [Int] {
        guard let l = tree.split(separator: "\n").first(where: { $0.hasSuffix("\"\(text)\"") }) else { return [-999, -999, 0, 0] }
        let parts = l.split(separator: " ").filter { !$0.isEmpty }
        let xy = parts[1].split(separator: ",").compactMap { Int($0) }, wh = parts[2].split(separator: "x").compactMap { Int($0) }
        return xy.count == 2 && wh.count == 2 ? xy + wh : [-999, -999, 0, 0]
    }
    static func run() {
        guard let w = NSApplication.shared.windows.first, let v = w.contentView else { print("FAIL: no window"); exit(1) }
        var t = _mwTestDump(v)
        if ProcessInfo.processInfo.environment["SCION_SWIFTUI_DUMP"] != nil { print(t) }
        func f(_ s: String) -> [Int] { frame(t, s) }
        let back = f("Back"), center = f("Center"), add = f("Add"), remove = f("Remove"), extra = f("Extra"), plain = f("Plain")
        let count = f("Count 0"), child = f("Child")
        ok(![back, center, add, remove, extra, plain, count, child].contains { $0[0] == -999 }, "every view shows")
        ok(back[0] < center[0] && center[0] < add[0] && add[0] < remove[0], "navigation, principal, then the actions (\(back[0]) \(center[0]) \(add[0]) \(remove[0]))")
        ok(extra[0] > center[0] && plain[0] > center[0], "automatic items and plain views on the trailing side (\(extra[0]) \(plain[0]))")
        ok([back, center, add, remove, extra, plain].allSatisfy { $0[1] < count[1] && $0[1] < child[1] }, "the bar above the content")
        ok(abs(back[1] - add[1]) <= 3, "one bar (\(back[1]) \(add[1]))")

        ok(_mwTestTap(v, "Add"), "press Add")
        pause()
        t = _mwTestDump(v)
        ok(t.contains("\"Count 1\""), "a toolbar button acts on the content")
        Model.shared.extra = false
        pause()
        t = _mwTestDump(v)
        ok(!t.contains("\"Extra\"") && t.contains("\"Add\""), "an item under if goes away")

        if let e = getenv("SWIFTUI_WAIT"), let s = Double(String(cString: e)) { pause(s) }   // for screenshots
        print(failures.isEmpty ? "TOOLBAR OK" : "TOOLBAR: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
}

@main
struct TestApp: App {
    var body: some Scene {
        WindowGroup("Toolbar test") { Content() }
    }
}
