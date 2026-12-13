// keyframes.swift: the animation API of macOS 14 on a stopped clock: a PhaseAnimator stepping through its phases, a
// phaseAnimator run by a trigger (once through, back to the first phase), a KeyframeAnimator run by a trigger (two
// tracks) and a repeating keyframeAnimator; KeyframeTimeline (linear, spring, move, cubic keyframes), Spring and
// UnitCurve. Prints "KEYFRAMES OK" when everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import AppKit

/// the stopped clock: from before the window opens
let base = Date().timeIntervalSinceReferenceDate + 100

final class Model: ObservableObject {
    static let shared = Model()
    @Published var taps = 0
    @Published var kicks = 0
}
struct Values { var x: CGFloat = 0; var y: CGFloat = 0 }

struct Content: View {
    @ObservedObject var model = Model.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PhaseAnimator([0.0, 1.0, 2.0]) { p in Text("P").offset(x: CGFloat(p) * 50) } animation: { _ in .linear(duration: 1) }
            Text("T").phaseAnimator([CGFloat(1), 2], trigger: model.taps) { content, s in content.scaleEffect(s) } animation: { _ in .linear(duration: 1) }
            KeyframeAnimator(initialValue: Values(), trigger: model.kicks) { v in
                Text("K").offset(x: v.x, y: v.y)
            } keyframes: { _ in
                KeyframeTrack(\.x) { LinearKeyframe(100, duration: 1); LinearKeyframe(0, duration: 1) }
                KeyframeTrack(\.y) { MoveKeyframe(4); LinearKeyframe(4, duration: 2) }
            }
            Text("R").keyframeAnimator(initialValue: 0.0, repeating: true) { content, v in content.offset(x: CGFloat(v)) } keyframes: { _ in
                LinearKeyframe(40.0, duration: 1)
                LinearKeyframe(0.0, duration: 1)
            }
        }
        .padding(30)
        .frame(width: 400, height: 300, alignment: .topLeading)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() } }
    }
}

enum Test {
    static var failures: [String] = []
    static var view: NSView!
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func pause(_ s: Double = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    static func near(_ a: Double, _ b: Double, _ d: Double = 2) -> Bool { abs(a - b) <= d }
    static func lines(_ tree: String) -> [Substring] { tree.split(separator: "\n") }
    /// the x of the text node showing `text`
    static func x(_ tree: String, _ text: String) -> Double {
        guard let l = lines(tree).first(where: { $0.hasSuffix("\"\(text)\"") }) else { return -999 }
        let p = l.split(separator: " ").filter { !$0.isEmpty }
        return Double(p[1].split(separator: ",").first ?? "") ?? -999
    }
    static func y(_ tree: String, _ text: String) -> Double {
        guard let l = lines(tree).first(where: { $0.hasSuffix("\"\(text)\"") }) else { return -999 }
        let p = l.split(separator: " ").filter { !$0.isEmpty }
        return Double(p[1].split(separator: ",").last ?? "") ?? -999
    }
    /// the line just above the text node showing `text` (its wrapper)
    static func above(_ tree: String, _ text: String) -> String {
        let ls = lines(tree)
        guard let i = ls.firstIndex(where: { $0.hasSuffix("\"\(text)\"") }), i > 0 else { return "" }
        return String(ls[i - 1])
    }
    /// the tree at `t` seconds on the stopped clock (after the views had a frame to follow it)
    static func at(_ t: Double) -> String { _mwTestAnimationTime(base + t); pause(); return _mwTestDump(view) }

    static func run() {
        guard let w = NSApplication.shared.windows.first, let v = w.contentView else { print("FAIL: no window"); exit(1) }
        view = v
        var t = _mwTestDump(v)
        if ProcessInfo.processInfo.environment["SCION_SWIFTUI_DUMP"] != nil { print(t) }
        let m = Model.shared

        // PhaseAnimator: from phase 0 to 1 at once, then to 2 when that animation is over
        t = at(0)
        let p0 = x(t, "P")
        ok(p0 > -999, "the phase animator's view")
        ok(near(x(at(0.5), "P"), p0 + 25), "phases: halfway to the second (\(x(at(0.5), "P") - p0))")
        _ = at(1.0)
        ok(near(x(at(1.5), "P"), p0 + 75), "phases: halfway to the third (\(x(at(1.5), "P") - p0))")

        // repeating keyframes: 0 -> 40 -> 0 every 2 seconds
        let r0 = x(at(0), "R")
        ok(near(x(at(2.5), "R"), r0 + 20), "repeating keyframes (\(x(at(2.5), "R") - r0))")

        // a trigger: the phases once, back to the first
        t = at(10)
        ok(above(t, "T").contains("scale=1.00"), "a trigger's phases wait for it (\(above(t, "T")))")
        m.taps += 1
        pause()   // (it starts at 10)
        t = at(10.5)
        ok(above(t, "T").contains("scale=1.50"), "trigger: halfway to the second phase (\(above(t, "T")))")
        _ = at(11.0)
        t = at(11.5)
        ok(above(t, "T").contains("scale=1.50"), "trigger: halfway back (\(above(t, "T")))")
        _ = at(12.1)
        t = at(15)
        ok(above(t, "T").contains("scale=1.00"), "trigger: back on the first phase, and stays (\(above(t, "T")))")

        // KeyframeAnimator: x 0 -> 100 -> 0 in 2 s, y moved to 4 at once
        t = at(20)
        let k0 = x(t, "K"), ky0 = y(t, "K")
        m.kicks += 1
        pause()
        t = at(20.5)
        ok(near(x(t, "K"), k0 + 50), "keyframes: halfway up (\(x(t, "K") - k0))")
        ok(near(y(t, "K"), ky0 + 4, 1), "keyframes: a move keyframe (\(y(t, "K") - ky0))")
        t = at(21.5)
        ok(near(x(t, "K"), k0 + 50), "keyframes: halfway down (\(x(t, "K") - k0))")
        t = at(25)
        ok(near(x(t, "K"), k0) && near(y(t, "K"), ky0 + 4, 1), "keyframes: they stay on the end value (\(x(t, "K") - k0), \(y(t, "K") - ky0))")

        // KeyframeTimeline, Spring, UnitCurve
        struct V { var a: Double = 0; var b: Double = 0 }
        let tl = KeyframeTimeline(initialValue: V()) {
            KeyframeTrack(\.a) { LinearKeyframe(10, duration: 1); SpringKeyframe(20, spring: .smooth) }
            KeyframeTrack(\.b) { MoveKeyframe(5); CubicKeyframe(15, duration: 2) }
        }
        ok(near(tl.value(time: 0.5).a, 5, 0.01) && near(tl.value(time: 1).a, 10, 0.01), "timeline: a linear keyframe")
        ok(near(tl.value(progress: 1).a, 20, 0.1) && tl.duration > 1, "timeline: a spring keyframe settles (\(tl.value(progress: 1).a), \(tl.duration))")
        ok(near(tl.value(time: 0).b, 5, 0.01) && near(tl.value(time: 2).b, 15, 0.01) && tl.value(time: 1).b > 5 && tl.value(time: 1).b < 15, "timeline: move and cubic keyframes")
        let s = Spring(mass: 1, stiffness: 100, damping: 10)
        ok(near(s.stiffness, 100, 0.01) && near(s.damping, 10, 0.01), "Spring(mass:stiffness:damping:)")
        ok(near(Spring(duration: 0.5, bounce: 0.3).bounce, 0.3, 0.001), "Spring(duration:bounce:)")
        ok(near(s.value(target: 1.0, time: 10), 1, 0.001) && s.value(target: 1.0, time: 0.1) > 0, "Spring.value")
        ok(near(UnitCurve.easeIn.value(at: 0.5), 0.315, 0.01), "UnitCurve.easeIn")
        ok(near(UnitCurve.circularEaseIn.inverse.value(at: 0.3), UnitCurve.circularEaseOut.value(at: 0.3), 0.001), "UnitCurve.inverse")

        if let e = getenv("SWIFTUI_WAIT"), let s = Double(String(cString: e)) { pause(s) }   // for screenshots
        print(failures.isEmpty ? "KEYFRAMES OK" : "KEYFRAMES: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
}

@main
struct TestApp: App {
    init() { _mwTestAnimationTime(base) }
    var body: some Scene {
        WindowGroup("Keyframes test") { Content() }
    }
}
