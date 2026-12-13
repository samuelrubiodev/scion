// charts.swift: Swift Charts: a line chart of dates with two series and points, a chart of categories, the app's own
// axis marks (grid lines, ticks, value labels with its views) and a scale domain. Checks where the labels and marks go.
// Prints "CHARTS OK" when everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import Charts
import AppKit

struct Sample: Identifiable {
    let id: Int
    let day: Date
    let gigabytes: Double
    let disk: String
}
let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
let samples: [Sample] = (0..<6).flatMap { (i: Int) -> [Sample] in
    let day = start.addingTimeInterval(Double(i) * 86400)
    return [Sample(id: i, day: day, gigabytes: Double(10 + i * 2), disk: "Main"), Sample(id: 100 + i, day: day, gigabytes: Double(30 - i), disk: "Backup")]
}
struct Category: Identifiable { let id: String; let count: Int }

struct Root: View {
    var body: some View {
        VStack(spacing: 10) {
            Chart(samples) { (s: Sample) in
                LineMark(x: .value("Day", s.day), y: .value("Size", s.gigabytes), series: .value("Disk", s.disk))
                    .foregroundStyle(s.disk == "Main" ? Color.blue : Color.green)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .symbol(BasicChartSymbolShape.diamond)
                    .symbolSize(40)
            }
            .chartYScale(domain: 0...40)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 20, 40]) { v in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel { Text("\(v.as(Int.self) ?? -1) GB") }
                }
            }
            .frame(height: 160)
            Chart([Category(id: "Apps", count: 3), Category(id: "Logs", count: 7)]) { c in
                PointMark(x: .value("Kind", c.id), y: .value("Count", c.count))
            }
            .frame(height: 120)
        }
        .frame(width: 400, height: 300)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() } }
    }
}

@main struct ChartsApp: App {
    var body: some Scene { WindowGroup { Root() } }
}

enum Test {
    static var failures: [String] = []
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func frame(_ tree: String, _ text: String) -> [Int] {
        guard let l = tree.split(separator: "\n").first(where: { $0.hasSuffix("\"\(text)\"") }) else { return [-999, -999, 0, 0] }
        let parts = l.split(separator: " ").filter { !$0.isEmpty }
        let xy = parts[1].split(separator: ",").compactMap { Int($0) }, wh = parts[2].split(separator: "x").compactMap { Int($0) }
        return xy.count == 2 && wh.count == 2 ? xy + wh : [-999, -999, 0, 0]
    }
    static func run() {
        guard let w = NSApplication.shared.windows.first, let v = w.contentView else { print("FAIL: no window"); exit(1) }
        let t = _mwTestDump(v)
        if ProcessInfo.processInfo.environment["SCION_SWIFTUI_DUMP"] != nil { print(t) }
        let g0 = frame(t, "0 GB"), g20 = frame(t, "20 GB"), g40 = frame(t, "40 GB")
        ok(g0[0] != -999 && g20[0] != -999 && g40[0] != -999, "the app's y axis labels show")
        ok(g40[1] < g20[1] && g20[1] < g0[1], "y labels from the top: 40, 20, 0 (\(g40[1]) \(g20[1]) \(g0[1]))")
        ok(abs((g0[1] - g20[1]) - (g20[1] - g40[1])) <= 2, "evenly spaced on the y scale's domain")
        let apps = frame(t, "Apps"), logs = frame(t, "Logs")
        ok(apps[0] != -999 && logs[0] != -999 && apps[0] < logs[0], "categories along x in their order")
        ok(apps[1] > g0[1], "the second chart below the first")
        ok(t.contains("ShapeNode") || t.contains("Shape"), "lines and points drawn as shapes")
        let shapes = t.split(separator: "\n").filter { $0.contains("Shape") }.count
        ok(shapes >= 2 + 12 + 2, "two lines, twelve points and two category points at least (\(shapes) shapes)")
        print(failures.isEmpty ? "CHARTS OK" : "CHARTS: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
}
