// transitions.swift: the Transition protocol on a stopped clock: OpacityTransition, a custom Transition (rotation and
// opacity by phase) and MoveTransition, as views appear and go away; and an Animation made from a CustomAnimation.
// Prints "TRANSITIONS OK" when everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import AppKit

final class Model: ObservableObject {
    static let shared = Model()
    @Published var show = true
    @Published var wide = false
}

struct Spin: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.rotationEffect(.degrees(phase.value * 90)).opacity(phase.isIdentity ? 1 : 0)
    }
}
/// nothing for half the time, then halfway, then done
struct Steps: CustomAnimation {
    func animate<V>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? where V: VectorArithmetic {
        if time >= 1 { return nil }
        var v = value; v.scale(by: time < 0.5 ? 0 : 0.5)
        return v
    }
}

struct Root: View {
    @ObservedObject var model = Model.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                if model.show {
                    Text("Op").transition(OpacityTransition())
                    Text("Spin").transition(Spin())
                    Text("Mv").transition(MoveTransition(edge: .trailing))
                }
            }
            .frame(width: 200, height: 120, alignment: .topLeading)
            Text("Bar").frame(width: model.wide ? 200 : 100, alignment: .trailing)
        }
        .padding()
        .frame(width: 400, height: 300, alignment: .topLeading)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() } }
    }
}

enum Test {
    static var failures: [String] = []
    static var view: NSView!
    static var now = Date().timeIntervalSinceReferenceDate + 100
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func pause(_ s: Double = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    static func lines(_ tree: String) -> [String] { tree.split(separator: "\n").map(String.init) }
    static func x(_ tree: String, _ text: String) -> Int {
        guard let l = lines(tree).first(where: { $0.hasSuffix("\"\(text)\"") }) else { return -999 }
        let p = l.split(separator: " ").filter { !$0.isEmpty }
        return Int(p[1].split(separator: ",").first ?? "") ?? -999
    }
    /// the lines above the text node showing `text` (its wrappers), joined
    static func above(_ tree: String, _ text: String, _ n: Int = 3) -> String {
        let ls = lines(tree)
        guard let i = ls.firstIndex(where: { $0.hasSuffix("\"\(text)\"") }) else { return "(no \(text))" }
        return ls[max(0, i - n)..<i].joined(separator: " | ")
    }
    static func animate(_ a: Animation, _ change: () -> Void) {
        now += 10
        _mwTestAnimationTime(now)
        withAnimation(a, change)
        pause()
    }
    static func at(_ s: Double) -> String { _mwTestAnimationTime(now + s); return _mwTestDump(view) }

    static func run() {
        guard let w = NSApplication.shared.windows.first, let v = w.contentView else { print("FAIL: no window"); exit(1) }
        view = v
        let m = Model.shared
        _mwTestAnimationTime(now)
        var t = _mwTestDump(v)
        if ProcessInfo.processInfo.environment["SCION_SWIFTUI_DUMP"] != nil { print(t) }
        let mv = x(t, "Mv"), bar = x(t, "Bar")
        ok(mv > -999 && bar > -999, "the views")
        ok(above(t, "Op").contains("alpha=1.00"), "a transition's body at the identity phase (\(above(t, "Op")))")

        // going away: each one towards its didDisappear phase
        animate(.linear(duration: 1)) { m.show = false }
        t = at(0.5)
        ok(t.contains("ghost"), "removed views stay while they go")
        ok(above(t, "Op").contains("alpha=0.50"), "OpacityTransition halfway out (\(above(t, "Op")))")
        ok(above(t, "Spin").contains("rot=45.00") && above(t, "Spin").contains("alpha=0.50"), "a custom Transition halfway out (\(above(t, "Spin")))")
        ok(x(t, "Mv") > mv + 5, "MoveTransition halfway out (\(x(t, "Mv") - mv))")
        t = at(1.01)
        ok(!t.contains("\"Op\"") && !t.contains("ghost"), "gone at the end")

        // coming back: from the willAppear phase
        animate(.linear(duration: 1)) { m.show = true }
        t = at(0.5)
        ok(above(t, "Op").contains("alpha=0.50"), "OpacityTransition halfway in (\(above(t, "Op")))")
        ok(above(t, "Spin").contains("rot=-45.00"), "a custom Transition halfway in (\(above(t, "Spin")))")
        ok(x(t, "Mv") > mv + 5, "MoveTransition halfway in (\(x(t, "Mv") - mv))")
        t = at(1.01)
        ok(x(t, "Mv") == mv && above(t, "Op").contains("alpha=1.00") && above(t, "Spin").contains("rot=0.00"), "in place at the end")

        // an Animation made from a CustomAnimation
        animate(Animation(Steps())) { m.wide = true }
        ok(x(at(0.4), "Bar") == bar, "a custom animation: nothing yet (\(x(at(0.4), "Bar") - bar))")
        ok(abs(x(at(0.6), "Bar") - (bar + 50)) <= 2, "a custom animation: halfway (\(x(at(0.6), "Bar") - bar))")
        ok(x(at(1.1), "Bar") == bar + 100, "a custom animation: over when it returns nil")

        if let e = getenv("SWIFTUI_WAIT"), let s = Double(String(cString: e)) { pause(s) }   // for screenshots
        print(failures.isEmpty ? "TRANSITIONS OK" : "TRANSITIONS: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
}

@main
struct TestApp: App {
    var body: some Scene {
        WindowGroup("Transitions test") { Root() }
    }
}
