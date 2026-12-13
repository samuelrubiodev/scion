// tables.swift: a SwiftUI Table with sortable columns and a selection, a text field with a format style, and the
// Foundation, os, UniformTypeIdentifiers and Symbols APIs of macOS 12-14 that real apps use (Whisky): sort comparators,
// FloatingPointFormatStyle, Date.ISO8601FormatStyle, URL(filePath:) and appending(path:), String(localized:),
// URLRequest, key-path KVO, Logger, UTType; and what PureMac adds: Date.FormatStyle, percent and integer formats,
// interpolated localized strings, Locale.Language, UTType bridging, CryptoKit's SHA256. Prints "TABLES OK" when
// everything matches.
import SwiftUI
@_spi(ScionTest) import SwiftUI
import AppKit
import os
import UniformTypeIdentifiers
import Symbols
import CryptoKit

struct Bottle: Identifiable {
    let id: Int
    let name: String
    let size: Double
}
final class Model: ObservableObject {
    static let shared = Model()
    @Published var bottles = [Bottle(id: 1, name: "Steam", size: 2.5), Bottle(id: 2, name: "battle.net", size: 10), Bottle(id: 3, name: "Office", size: 1)]
    @Published var selection: Bottle.ID? = nil
    @Published var order = [KeyPathComparator(\Bottle.name)]
    @Published var scale = 1.5
}
final class Watched: NSObject {
    @objc dynamic var count = 0
}

struct Root: View {
    @ObservedObject var m = Model.shared
    var body: some View {
        VStack {
            Table(m.bottles, selection: $m.selection, sortOrder: $m.order) {
                TableColumn("Name", value: \.name)
                TableColumn("Size", value: \.size) { Text("\(Int($0.size)) GB") }
            }
            .frame(height: 140)
            TextField("Scale", value: $m.scale, format: .number)
        }
        .frame(width: 360, height: 240)
        .contentTransition(.symbolEffect(.replace))
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Test.run() } }
    }
}

@main struct TablesApp: App {
    var body: some Scene { WindowGroup { Root() } }
}

enum Test {
    static var failures: [String] = []
    static func ok(_ c: Bool, _ what: String) { if !c { print("FAIL: \(what)"); failures.append(what) } }
    static func pause(_ s: Double = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    static func y(_ tree: String, _ text: String) -> Int {
        guard let l = tree.split(separator: "\n").first(where: { $0.hasSuffix("\"\(text)\"") }) else { return -999 }
        let parts = l.split(separator: " ").filter { !$0.isEmpty }
        return Int(parts[1].split(separator: ",")[1]) ?? -999
    }
    static func x(_ tree: String, _ text: String) -> Int {
        guard let l = tree.split(separator: "\n").first(where: { $0.hasSuffix("\"\(text)\"") }) else { return -999 }
        let parts = l.split(separator: " ").filter { !$0.isEmpty }
        return Int(parts[1].split(separator: ",")[0]) ?? -999
    }
    static func run() {
        let m = Model.shared
        guard let w = NSApplication.shared.windows.first, let v = w.contentView else { print("FAIL: no window"); exit(1) }
        var t = _mwTestDump(v)
        if ProcessInfo.processInfo.environment["SCION_SWIFTUI_DUMP"] != nil { print(t) }
        // the table: a header above the rows, one cell per column
        for s in ["Name", "Size", "Steam", "battle.net", "Office", "2 GB", "10 GB", "1 GB"] { ok(y(t, s) != -999, "\(s) shows") }
        ok(y(t, "Name") < y(t, "Steam") && y(t, "Size") == y(t, "Name"), "the header above the rows")
        ok(y(t, "Steam") == y(t, "2 GB"), "a row's cells side by side")
        ok(x(t, "Name") < x(t, "Size") && x(t, "Steam") < x(t, "10 GB"), "the columns in order")
        // sorting with the comparators the columns made
        let byName = m.bottles.sorted(using: m.order).map(\.name)
        ok(byName == ["battle.net", "Office", "Steam"], "KeyPathComparator on a string (\(byName))")
        let bySize = m.bottles.sorted(using: KeyPathComparator(\Bottle.size, order: .reverse)).map(\.id)
        ok(bySize == [2, 1, 3], "KeyPathComparator in reverse (\(bySize))")
        m.bottles.append(Bottle(id: 4, name: "Wine", size: 4))
        pause()
        t = _mwTestDump(v)
        ok(y(t, "Wine") > y(t, "Office"), "a new row shows")

        // formats
        ok(t.contains("\"1.5\"") || fields(v).contains { $0.stringValue == "1.5" }, "a text field shows its value in a format style")
        ok(FloatingPointFormatStyle<Double>().format(2) == "2" && (try? FloatingPointFormatStyle<Double>().parseStrategy.parse("2.25")) == 2.25, "FloatingPointFormatStyle")
        let d = Date(timeIntervalSince1970: 86400 * 365 + 3661)
        ok(d.ISO8601Format() == "1971-01-01T01:01:01Z", "ISO8601Format (\(d.ISO8601Format()))")
        let custom = Date.ISO8601FormatStyle(dateSeparator: .dash, dateTimeSeparator: .standard, timeSeparator: .colon, timeZoneSeparator: .omitted, includingFractionalSeconds: true, timeZone: TimeZone(secondsFromGMT: 0)!)
        ok(custom.format(d) == "1971-01-01T01:01:01.000Z", "ISO8601FormatStyle with fractional seconds (\(custom.format(d)))")
        ok(Date.now.timeIntervalSinceNow < 1, "Date.now")
        // URLs and strings
        let u = URL(filePath: "/tmp/bottles", directoryHint: .isDirectory).appending(path: "Steam")
        ok(u.path(percentEncoded: false) == "/tmp/bottles/Steam", "URL(filePath:) and appending(path:) (\(u.path))")
        ok(String(localized: "Bottles") == "Bottles", "String(localized:)")
        var r = URLRequest(url: URL(string: "https://example.com")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        r.httpMethod = "POST"
        let ns = r._bridgeToObjectiveC()
        ok(ns.httpMethod == "POST" && ns.timeoutInterval == 5 && ns.url?.host == "example.com", "URLRequest bridges")
        // KVO with a key path
        let o = Watched()
        var seen: [Int] = []
        let obs = o.observe(\.count, options: [.new]) { _, c in seen.append(c.newValue ?? -1) }
        o.count = 3
        o.count = 5
        obs.invalidate()
        o.count = 7
        ok(seen == [3, 5], "observe(_:options:changeHandler:) (\(seen))")
        // os, UniformTypeIdentifiers, Symbols
        _ = Logger(subsystem: "com.example", category: "test").logObject
        let custom2 = UTType(exportedAs: "com.example.bottle", conformingTo: .data)
        ok(custom2.identifier == "com.example.bottle" && custom2.conforms(to: .data) && UTType.exe.preferredFilenameExtension == "exe", "UTType")
        ok(UTType.applicationBundle.conforms(to: .directory) && !UTType.gzip.conforms(to: .text), "UTType conformance")
        let en = Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
        let dt = en.year().month(.abbreviated).day().format(d)
        ok(dt == "Jan 1, 1971", "Date.FormatStyle fields (\(dt))")
        let tm = en.hour().minute().format(d)
        ok(tm == "1:01 AM", "Date.FormatStyle time fields (\(tm))")
        ok(!d.formatted().isEmpty && !d.formatted(date: .abbreviated, time: .omitted).isEmpty && !d.formatted(.dateTime).isEmpty, "Date.formatted")
        let pct = (0.256).formatted(.percent.precision(.fractionLength(1)))
        ok(pct == "25.6%" && FloatingPointFormatStyle<Double>.Percent().format(0.5) == "50%", "percent format (\(pct))")
        ok((1234567).formatted() == "1,234,567" && (-5).formatted() == "-5", "BinaryInteger.formatted (\((1234567).formatted()))")
        let n = 3, who = "Wine"
        let loc = String(localized: "\(n) bottles for \(who)")
        ok(loc == "3 bottles for Wine", "String(localized:) with interpolations (\(loc))")
        ok(Locale.Language(identifier: "ar").characterDirection == .rightToLeft && Locale.Language(identifier: "en").characterDirection == .leftToRight, "Locale.Language")
        ok((UTType.plainText as AnyObject).description == "public.plain-text", "UTType bridges to Objective-C")
        let hex = SHA256.hash(data: Data("abc".utf8)).map { String(format: "%02x", $0) }.joined()
        ok(hex == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA256 (\(hex))")
        var sha = SHA256()
        for _ in 0..<1000 { sha.update(data: Data(repeating: 0x61, count: 1000)) }
        let big = sha.finalize().map { String(format: "%02x", $0) }.joined()
        ok(big == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0", "SHA256 over many blocks (\(big.prefix(16)))")
        ok(SymbolEffectOptions.default == .default && ReplaceSymbolEffect() == ReplaceSymbolEffect(), "Symbols")

        print(failures.isEmpty ? "TABLES OK" : "TABLES: \(failures.count) FAILURES: \(failures.joined(separator: "; "))")
        fflush(stdout)
        exit(failures.isEmpty ? 0 : 1)
    }
    static func fields(_ v: NSView) -> [NSTextField] {
        var r: [NSTextField] = []
        func walk(_ v: NSView) { if let f = v as? NSTextField { r.append(f) }; v.subviews.forEach(walk) }
        walk(v)
        return r
    }
}
