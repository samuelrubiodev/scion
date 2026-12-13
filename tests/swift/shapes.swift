// shapes.swift: animatable shapes on a stopped clock: a custom Shape whose animatableData changes in withAnimation
// is drawn with the data in between; trim(from:to:) and Path.trimmedPath; RoundedRectangle's corner size animates.
// Prints "SHAPES OK" when everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import AppKit

final class Model: ObservableObject {
    static let shared = Model()
    @Published var bars = 2.0
    @Published var corner: CGFloat = 4
    @Published var count = 0.0
    @Published var shift: CGFloat = 0
}
/// an Animatable view: its body shows the value an animation has it at
struct Counter: View, Animatable {
    var value: Double
    var animatableData: Double { get { value } set { value = newValue } }
    var body: some View { Text("Count \(Int(value.rounded()))") }
}
/// an Animatable modifier
struct Shift: ViewModifier, Animatable {
    var x: CGFloat
    var animatableData: CGFloat { get { x } set { x = newValue } }
    func body(content: Content) -> some View { content.offset(x: x) }
}
/// `count` bars side by side, as wide as the rectangle allows
struct Bars: Shape {
    var count: Double
    var animatableData: Double { get { count } set { count = newValue } }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let n = max(1, Int(count.rounded())), w = rect.width / CGFloat(2 * n)
        for i in 0..<n { p.addRect(CGRect(x: rect.minX + CGFloat(2 * i) * w, y: rect.minY, width: w, height: rect.height)) }
        return p
    }
}

struct Root: View {
    @ObservedObject var model = Model.shared
    var body: some View {
        VStack(spacing: 10) {
            Bars(count: model.bars).fill(Color.blue).frame(width: 100, height: 20)
            RoundedRectangle(cornerRadius: model.corner).stroke(Color.red).frame(width: 60, height: 30)
            Circle().trim(from: 0, to: 0.5).stroke(Color.green, lineWidth: 2).frame(width: 30, height: 30)
            Counter(value: model.count)
            Text("Shifted").modifier(Shift(x: model.shift))
        }
        .padding()
        .frame(width: 300, height: 200)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() } }
    }
}

enum Test {
    static var failures: [String] = []
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func pause(_ s: Double = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    static func shapes(_ tree: String) -> [String] {
        tree.split(separator: "\n").compactMap { l in l.range(of: "shape=").map { String(l[$0.upperBound...]) } }
    }
    static func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }
    static func run() {
        guard let w = NSApplication.shared.windows.first, let v = w.contentView else { print("FAIL: no window"); exit(1) }
        let m = Model.shared
        let base = Date().timeIntervalSinceReferenceDate + 100
        _mwTestAnimationTime(base)
        var t = _mwTestDump(v)
        if ProcessInfo.processInfo.environment["SCION_SWIFTUI_DUMP"] != nil { print(t) }
        ok(shapes(t).first == "2.0", "a shape node with its data (\(shapes(t)))")

        withAnimation(.linear(duration: 1)) { m.bars = 6; m.corner = 12 }
        pause()
        _mwTestAnimationTime(base + 0.5)
        t = _mwTestDump(v)
        ok(shapes(t).first == "4.0", "a custom shape halfway (\(shapes(t)))")
        ok(shapes(t).count > 1 && shapes(t)[1].contains("8.0"), "RoundedRectangle's corners halfway (\(shapes(t).count > 1 ? shapes(t)[1] : "none"))")
        _mwTestAnimationTime(base + 1.1)
        t = _mwTestDump(v)
        ok(shapes(t).first == "6.0", "a custom shape at the end (\(shapes(t)))")

        // trimming
        var line = Path()
        line.move(to: .zero); line.addLine(to: CGPoint(x: 100, y: 0))
        let r = line.trimmedPath(from: 0.25, to: 0.75).boundingRect
        ok(near(r.minX, 25) && near(r.width, 50), "Path.trimmedPath of a line (\(r))")
        var square = Path()
        square.addRect(CGRect(x: 0, y: 0, width: 10, height: 10))
        let half = square.trimmedPath(from: 0, to: 0.5).boundingRect
        ok(near(half.width, 10) && near(half.height, 10) && { let q = square.trimmedPath(from: 0, to: 0.25).boundingRect; return min(q.width, q.height) < 0.01 }(), "Path.trimmedPath around a square (\(half))")
        var ts = Circle().trim(from: 0.1, to: 0.9) as! _TrimmedShape<Circle>
        ts.animatableData.second = AnimatablePair(0.2, 0.4)
        ok(ts.startFraction == 0.2 && ts.endFraction == 0.4, "trim's animatable data")
        ok(t.contains("Circle"), "a trimmed circle is drawn")

        // Animatable views and modifiers: their bodies with the data in between
        func x(_ tree: String, _ text: String) -> Int {
            guard let l = tree.split(separator: "\n").first(where: { $0.hasSuffix("\"\(text)\"") }) else { return -999 }
            return Int(l.split(separator: " ").filter { !$0.isEmpty }[1].split(separator: ",").first ?? "") ?? -999
        }
        let x0 = x(t, "Shifted")
        _mwTestAnimationTime(base + 10)
        withAnimation(.linear(duration: 1)) { m.count = 10; m.shift = 40 }
        pause()
        _mwTestAnimationTime(base + 10.5)
        pause()
        t = _mwTestDump(v)
        ok(t.contains("\"Count 5\""), "an Animatable view halfway (\(t.split(separator: "\n").filter { $0.contains("Count") }))")
        ok(abs(x(t, "Shifted") - (x0 + 20)) <= 1, "an Animatable modifier halfway (\(x(t, "Shifted") - x0))")
        _mwTestAnimationTime(base + 11.1)
        pause()
        t = _mwTestDump(v)
        ok(t.contains("\"Count 10\"") && x(t, "Shifted") == x0 + 40, "Animatable views at the end")

        print(failures.isEmpty ? "SHAPES OK" : "SHAPES: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
}

@main
struct TestApp: App {
    var body: some Scene {
        WindowGroup("Shapes test") { Root() }
    }
}
