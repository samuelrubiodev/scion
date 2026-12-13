// desktop.swift: the desktop-app APIs real apps use (PureMac): a split view, a disclosure group, a view that fits,
// a stepper, a gradient, a progress view with a label, formatted text, task(id:), the inlinable offset, aspect ratio
// and safe area modifiers, a file document, and the accepted-but-inert commands, styles and environment values.
// Prints "DESKTOP OK" when everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import AppKit
import UniformTypeIdentifiers

final class Model: ObservableObject {
    static let shared = Model()
    @Published var count = 1
    @Published var id = 0
    var runs: [Int] = []
}

struct Doc: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text = "hi"
    init() {}
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

struct Root: View {
    @ObservedObject var m = Model.shared
    @State var exporting = false
    @AccessibilityFocusState var a11y: Bool
    @Environment(\.controlActiveState) var active
    var body: some View {
        VStack(spacing: 4) {
            HSplitView { Text("Left"); Text("Right") }.frame(height: 30)
            DisclosureGroup("More") { Text("Hidden") }
            ViewThatFits { Text("Wide choice"); Text("Narrow") }
            Stepper("Count \(m.count)", value: $m.count, in: 0...3)
            LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom).frame(width: 40, height: 10)
            ProgressView(value: 0.25) { Text("Cleaning") }
            Text(0.5, format: .number)
            Text("Moved").offset(x: 3).aspectRatio(contentMode: .fit).ignoresSafeArea()
            Text("Active \(active == .key ? "key" : "other")").accessibilityFocused($a11y).textSelection(.enabled)
        }
        .frame(width: 360, height: 400)
        .task(id: m.id) { m.runs.append(m.id) }
        .tint(Color.green)
        .tableStyle(.inset)
        .onMoveCommand { _ in }
        .onExitCommand {}
        .fileExporter(isPresented: $exporting, document: Doc(), contentType: .plainText) { _ in }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() } }
    }
}

@main struct DesktopApp: App {
    var body: some Scene { WindowGroup { Root() }.windowToolbarStyle(.unified) }
}

enum Test {
    static var failures: [String] = []
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func pause(_ s: Double = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    static func line(_ tree: String, _ text: String) -> Int? { tree.split(separator: "\n").firstIndex { $0.hasSuffix("\"\(text)\"") } }
    static func x(_ tree: String, _ text: String) -> Int {
        guard let i = line(tree, text) else { return -999 }
        let parts = tree.split(separator: "\n")[i].split(separator: " ").filter { !$0.isEmpty }
        return Int(parts[1].split(separator: ",")[0]) ?? -999
    }
    static func run() {
        let m = Model.shared
        guard let w = NSApplication.shared.windows.first, let v = w.contentView else { print("FAIL: no window"); exit(1) }
        var t = _mwTestDump(v)
        if ProcessInfo.processInfo.environment["SCION_SWIFTUI_DUMP"] != nil { print(t) }
        for s in ["Left", "Right", "More", "Wide choice", "Count 1", "Cleaning", "0.5", "Moved", "Active key"] { ok(line(t, s) != nil, "\(s) shows") }
        ok(x(t, "Left") < x(t, "Right"), "split panes side by side")
        ok(line(t, "Hidden") == nil, "a disclosure group starts collapsed")
        ok(line(t, "Narrow") == nil, "a view that fits shows one choice")
        ok(m.runs == [0], "task(id:) runs once (\(m.runs))")

        ok(_mwTestTap(v, "More"), "press the disclosure group")
        pause()
        ok(_mwTestTap(v, "+"), "press +")
        pause()
        t = _mwTestDump(v)
        ok(line(t, "Hidden") != nil, "an expanded disclosure group shows its content")
        ok(m.count == 2 && line(t, "Count 2") != nil, "the stepper increments (\(m.count))")
        for _ in 0..<3 { _ = _mwTestTap(v, "+"); pause(0.1) }
        ok(m.count == 3, "the stepper stops at its upper bound (\(m.count))")

        m.id = 5
        for _ in 0..<20 where m.runs.count < 2 { pause(0.1) }   /* the task starts asynchronously: up to 2 s on a busy runner */
        ok(m.runs == [0, 5], "task(id:) runs again when the id changes (\(m.runs))")

        let doc = Doc()
        let wrapper = try? doc.fileWrapper(configuration: FileDocumentWriteConfiguration._test)
        ok(wrapper?.regularFileContents == Data("hi".utf8), "a file document writes its wrapper")
        ok(Doc.writableContentTypes == [.plainText], "writable types default to the readable ones")
        ok(Gradient(colors: [.red, .green, .blue]).stops.map(\.location) == [0, 0.5, 1], "gradient stops are spread evenly")

        print(failures.isEmpty ? "DESKTOP OK" : "DESKTOP: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
}
