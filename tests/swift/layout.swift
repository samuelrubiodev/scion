// layout.swift: an app's own layouts (the Layout protocol): one that places its subviews on a diagonal, a flow layout
// that wraps at the proposed width, one that orders its subviews by a layoutValue(key:value:) and keeps a cache, one
// built on VStackLayout's methods; and AnyLayout switching between HStackLayout and VStackLayout. Checks the laid-out
// tree. Prints "LAYOUT OK" when everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import AppKit

final class Model: ObservableObject {
    static let shared = Model()
    @Published var vertical = false
}

struct Diagonal: Layout {
    var step: CGFloat = 20
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        var w: CGFloat = 0, h: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            w = max(w, CGFloat(i) * step + s.width); h = max(h, CGFloat(i) * step + s.height)
        }
        return CGSize(width: w, height: h)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, v) in subviews.enumerated() {
            v.place(at: CGPoint(x: bounds.minX + CGFloat(i) * step, y: bounds.minY + CGFloat(i) * step), proposal: .unspecified)
        }
    }
}

struct Flow: Layout {
    var spacing: CGFloat = 5
    /// each subview's place in rows `width` wide, and the size of it all
    func arrange(_ width: CGFloat, _ subviews: Subviews) -> ([CGPoint], CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxW: CGFloat = 0, at: [CGPoint] = []
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            at.append(CGPoint(x: x, y: y))
            x += s.width + spacing; maxW = max(maxW, x - spacing); rowH = max(rowH, s.height)
        }
        return (at, CGSize(width: maxW, height: y + rowH))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).1
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (at, _) = arrange(bounds.width, subviews)
        for (v, p) in zip(subviews, at) { v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }
}

struct Rank: LayoutValueKey { static let defaultValue = 0 }
nonisolated(unsafe) var cachesMade = 0
/// a row of its subviews, the highest rank first
struct Ranked: Layout {
    struct Cache { var order: [Int] }
    func makeCache(subviews: Subviews) -> Cache {
        cachesMade += 1
        return Cache(order: subviews.indices.sorted { subviews[$0][Rank.self] > subviews[$1][Rank.self] })
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(width: sizes.reduce(0) { $0 + $1.width } + CGFloat(max(0, sizes.count - 1)) * 10, height: sizes.map(\.height).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var x = bounds.minX
        for i in cache.order {
            subviews[i].place(at: CGPoint(x: x, y: bounds.minY), proposal: .unspecified)
            x += subviews[i].sizeThatFits(.unspecified).width + 10
        }
    }
}

/// VStackLayout's own methods, 2 points apart
struct Delegating: Layout {
    let v = VStackLayout(alignment: .leading, spacing: 2)
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        var c = v.makeCache(subviews: subviews)
        return v.sizeThatFits(proposal: proposal, subviews: subviews, cache: &c)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var c = v.makeCache(subviews: subviews)
        v.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &c)
    }
}

struct Content: View {
    @ObservedObject var model = Model.shared
    var body: some View {
        let layout = model.vertical ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 12) {
            Diagonal { Text("D1"); Text("D2"); Text("D3") }
            Flow {
                ForEach(1..<5) { Text("F\($0)").frame(width: 50, height: 12, alignment: .leading) }
            }
            .frame(width: 120, alignment: .leading)
            Ranked {
                Text("R1").layoutValue(key: Rank.self, value: 1)
                Text("R2").layoutValue(key: Rank.self, value: 3)
                Text("R3").layoutValue(key: Rank.self, value: 2)
            }
            Delegating { Text("V1"); Text("V2") }
            layout { Text("A1"); Text("A2") }
            ZStack(alignment: .topLeading) { Text("P0"); Text("P1").position(x: 60, y: 30) }
                .frame(width: 120, height: 60, alignment: .topLeading)
        }
        .padding()
        .frame(width: 400, height: 400, alignment: .topLeading)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() } }
    }
}

enum Test {
    static var failures: [String] = []
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func near(_ a: Int, _ b: Int) -> Bool { abs(a - b) <= 1 }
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

        let d1 = f("D1"), d2 = f("D2"), d3 = f("D3")
        ok(near(d2[0], d1[0] + 20) && near(d2[1], d1[1] + 20) && near(d3[0], d1[0] + 40) && near(d3[1], d1[1] + 40), "a diagonal (\(d1) \(d2) \(d3))")

        let f1 = f("F1"), f2 = f("F2"), f3 = f("F3"), f4 = f("F4")
        ok(f2[1] == f1[1] && near(f2[0], f1[0] + 55), "a flow: two in the first row (\(f1) \(f2))")
        ok(f3[0] == f1[0] && near(f3[1], f1[1] + 17) && f4[1] == f3[1], "a flow wraps at the proposed width (\(f3) \(f4))")

        let r1 = f("R1"), r2 = f("R2"), r3 = f("R3")
        ok(r2[0] < r3[0] && r3[0] < r1[0] && r1[1] == r2[1], "subviews ordered by their layoutValue (\(r2[0]) \(r3[0]) \(r1[0]))")
        ok(near(r3[0], r2[0] + r2[2] + 10), "the custom layout's spacing")
        ok(cachesMade >= 1, "the layout's cache is made")

        let v1 = f("V1"), v2 = f("V2")
        ok(v2[0] == v1[0] && near(v2[1], v1[1] + v1[3] + 2), "VStackLayout's methods in a layout (\(v1) \(v2))")

        let p0 = f("P0"), p1 = f("P1")
        ok(near(p1[0] + p1[2] / 2, p0[0] + 60) && near(p1[1] + p1[3] / 2, p0[1] + 30), "position(x:y:) centres the view there (\(p0) \(p1))")

        var a1 = f("A1"), a2 = f("A2")
        ok(a2[1] == a1[1] && a2[0] > a1[0], "AnyLayout as HStackLayout (\(a1) \(a2))")
        Model.shared.vertical = true
        pause()
        t = _mwTestDump(v)
        a1 = f("A1"); a2 = f("A2")
        ok(a2[0] == a1[0] && a2[1] > a1[1], "AnyLayout switched to VStackLayout (\(a1) \(a2))")

        if let e = getenv("SWIFTUI_WAIT"), let s = Double(String(cString: e)) { pause(s) }   // for screenshots
        print(failures.isEmpty ? "LAYOUT OK" : "LAYOUT: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
}

@main
struct TestApp: App {
    var body: some Scene {
        WindowGroup("Layout test") { Content() }
    }
}
