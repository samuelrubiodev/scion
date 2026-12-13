// FoundationModern.swift: Foundation's Swift APIs of macOS 12-14 that real apps use (Whisky 2.3.5), with Apple's names:
// sort comparators, format and parse styles, Date.ISO8601FormatStyle, URL.DirectoryHint and the file path APIs,
// String.LocalizationValue, URLRequest, and the throwing FileHandle and FileManager methods.
// ponytail: formats are not localized (no ICU): numbers print as Swift prints them, dates in ISO 8601.

// MARK: - sorting

public protocol SortComparator<Compared>: Hashable, Sendable {
    associatedtype Compared
    func compare(_ lhs: Compared, _ rhs: Compared) -> ComparisonResult
    var order: SortOrder { get set }
}
@frozen public enum SortOrder: Hashable, Sendable, Codable {
    case forward
    case reverse
}
extension ComparisonResult {
    func _withOrder(_ order: SortOrder) -> ComparisonResult {
        guard order == .reverse else { return self }
        return self == .orderedAscending ? .orderedDescending : self == .orderedDescending ? .orderedAscending : self
    }
}
public struct ComparableComparator<Compared: Comparable>: SortComparator, Sendable {
    public var order: SortOrder
    public init(order: SortOrder = .forward) { self.order = order }
    public func compare(_ lhs: Compared, _ rhs: Compared) -> ComparisonResult {
        (lhs < rhs ? ComparisonResult.orderedAscending : lhs > rhs ? .orderedDescending : .orderedSame)._withOrder(order)
    }
}
extension Never: SortComparator {
    public typealias Compared = Never
    public func compare(_ lhs: Never, _ rhs: Never) -> ComparisonResult {}
    public var order: SortOrder {
        get { switch self {} }
        set { switch self {} }
    }
}
extension Sequence {
    @inlinable public func sorted<Comparator: SortComparator>(using comparator: Comparator) -> [Element] where Comparator.Compared == Element {
        sorted { comparator.compare($0, $1) == .orderedAscending }
    }
    @inlinable public func sorted<S: Sequence, Comparator: SortComparator>(using comparators: S) -> [Element] where S.Element == Comparator, Element == Comparator.Compared {
        sorted { l, r in
            for c in comparators { let o = c.compare(l, r); if o != .orderedSame { return o == .orderedAscending } }
            return false
        }
    }
}
extension MutableCollection where Self: RandomAccessCollection {
    @inlinable public mutating func sort<Comparator: SortComparator>(using comparator: Comparator) where Comparator.Compared == Element {
        sort { comparator.compare($0, $1) == .orderedAscending }
    }
}
extension String {
    public struct StandardComparator: SortComparator, Sendable {
        public typealias Compared = String
        let options: String.CompareOptions, localized: Bool
        public var order: SortOrder
        init(options: String.CompareOptions, localized: Bool, order: SortOrder = .forward) {
            self.options = options; self.localized = localized; self.order = order
        }
        public static let localizedStandard = StandardComparator(options: [.caseInsensitive, .numeric], localized: true)
        public static let localized = StandardComparator(options: [], localized: true)
        public static let lexical = StandardComparator(options: [], localized: false)
        public init(_ base: StandardComparator, order: SortOrder = .forward) { self.init(options: base.options, localized: base.localized, order: order) }
        public func compare(_ lhs: String, _ rhs: String) -> ComparisonResult { lhs.compare(rhs, options: options)._withOrder(order) }
        public func hash(into hasher: inout Hasher) { hasher.combine(options.rawValue); hasher.combine(localized); hasher.combine(order) }
        public static func == (a: StandardComparator, b: StandardComparator) -> Bool { a.options == b.options && a.localized == b.localized && a.order == b.order }
    }
}
/// compares values by one of their properties
public struct KeyPathComparator<Compared>: SortComparator {
    public let keyPath: PartialKeyPath<Compared>
    let base: _AnySortComparator
    public var order: SortOrder
    public init<Value: Comparable>(_ keyPath: KeyPath<Compared, Value>, order: SortOrder = .forward) {
        self.keyPath = keyPath; self.order = order
        if Value.self == String.self {
            base = _AnySortComparator(String.StandardComparator.localizedStandard) { ($0 as! Compared)[keyPath: keyPath] }
        } else {
            base = _AnySortComparator(ComparableComparator<Value>()) { ($0 as! Compared)[keyPath: keyPath] }
        }
    }
    public init<Value: Comparable>(_ keyPath: KeyPath<Compared, Value?>, order: SortOrder = .forward) {
        self.keyPath = keyPath; self.order = order
        base = _AnySortComparator(_MWOptionalComparator(ComparableComparator<Value>())) { ($0 as! Compared)[keyPath: keyPath] }
    }
    public init<Value, Comparator: SortComparator>(_ keyPath: KeyPath<Compared, Value>, comparator: Comparator) where Comparator.Compared == Value {
        self.init(keyPath, comparator: comparator, order: comparator.order)
    }
    public init<Value, Comparator: SortComparator>(_ keyPath: KeyPath<Compared, Value>, comparator: Comparator, order: SortOrder) where Comparator.Compared == Value {
        self.keyPath = keyPath; self.order = order
        base = _AnySortComparator(comparator) { ($0 as! Compared)[keyPath: keyPath] }
    }
    public func compare(_ lhs: Compared, _ rhs: Compared) -> ComparisonResult { base.compare(lhs, rhs)._withOrder(order) }
    public func hash(into hasher: inout Hasher) { hasher.combine(keyPath); hasher.combine(order) }
    public static func == (a: KeyPathComparator, b: KeyPathComparator) -> Bool { a.keyPath == b.keyPath && a.order == b.order }
}
extension KeyPathComparator: @unchecked Sendable {}
/// a comparator of any type, in forward order, comparing a value it gets from each side
final class _AnySortComparator: @unchecked Sendable {
    let get: (Any) -> Any, cmp: (Any, Any) -> ComparisonResult
    init<C: SortComparator>(_ c: C, _ get: @escaping (Any) -> Any) {
        var forward = c
        forward.order = .forward
        self.get = get
        cmp = { forward.compare($0 as! C.Compared, $1 as! C.Compared) }
    }
    func compare(_ l: Any, _ r: Any) -> ComparisonResult { cmp(get(l), get(r)) }
}
struct _MWOptionalComparator<Base: SortComparator>: SortComparator {
    var base: Base
    init(_ base: Base) { self.base = base }
    var order: SortOrder { get { base.order } set { base.order = newValue } }
    func compare(_ l: Base.Compared?, _ r: Base.Compared?) -> ComparisonResult {
        guard let l else { return r == nil ? .orderedSame : ComparisonResult.orderedAscending._withOrder(order) }
        guard let r else { return ComparisonResult.orderedDescending._withOrder(order) }
        return base.compare(l, r)
    }
}

// MARK: - format and parse styles

public protocol FormatStyle<FormatInput, FormatOutput>: Codable, Hashable {
    associatedtype FormatInput
    associatedtype FormatOutput
    func format(_ value: FormatInput) -> FormatOutput
    func locale(_ locale: Locale) -> Self
}
extension FormatStyle {
    public func locale(_ locale: Locale) -> Self { self }
}
public protocol ParseStrategy: Codable, Hashable {
    associatedtype ParseInput
    associatedtype ParseOutput
    func parse(_ value: ParseInput) throws -> ParseOutput
}
public protocol ParseableFormatStyle: FormatStyle {
    associatedtype Strategy: ParseStrategy where Strategy.ParseInput == FormatOutput, Strategy.ParseOutput == FormatInput
    var parseStrategy: Strategy { get }
}
struct _MWParseError: Error {}
public struct FloatingPointFormatStyle<Value: BinaryFloatingPoint>: Codable, Hashable, Sendable {
    public var locale: Locale
    public init(locale: Locale = .autoupdatingCurrent) { self.locale = locale }
}
extension FloatingPointFormatStyle: FormatStyle {
    public func format(_ value: Value) -> String {
        let d = Double(value)
        return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
    }
    public func locale(_ locale: Locale) -> FloatingPointFormatStyle { FloatingPointFormatStyle(locale: locale) }
}
extension FloatingPointFormatStyle: ParseableFormatStyle {
    public var parseStrategy: FloatingPointParseStrategy<FloatingPointFormatStyle<Value>> { FloatingPointParseStrategy(format: self) }
}
public struct FloatingPointParseStrategy<Format>: Codable, Hashable where Format: FormatStyle, Format.FormatInput: BinaryFloatingPoint {
    public var formatStyle: Format
    public var lenient: Bool
    public init(format: Format, lenient: Bool = true) { formatStyle = format; self.lenient = lenient }
}
extension FloatingPointParseStrategy: ParseStrategy {
    public func parse(_ value: String) throws -> Format.FormatInput {
        guard let d = Double(value.trimmingCharacters(in: .whitespaces)) else { throw _MWParseError() }
        return Format.FormatInput(d)
    }
}
extension FormatStyle where Self == FloatingPointFormatStyle<Double> {
    public static var number: FloatingPointFormatStyle<Double> { .init() }
}
public enum NumberFormatStyleConfiguration {
    public struct Precision: Codable, Hashable, Sendable {
        let fraction: ClosedRange<Int>
        public static func fractionLength(_ val: Int) -> Precision { Precision(fraction: val...val) }
        public static func fractionLength<R>(_ limits: R) -> Precision where R: RangeExpression, R.Bound == Int {
            let r = limits.relative(to: 0..<100)
            return Precision(fraction: r.lowerBound...Swift.max(r.lowerBound, r.upperBound - 1))
        }
    }
}
extension FloatingPointFormatStyle {
    public struct Percent: Codable, Hashable, Sendable {
        public var locale: Locale
        var fraction: ClosedRange<Int> = 0...2
        public init(locale: Locale = .autoupdatingCurrent) { self.locale = locale }
        public func precision(_ p: NumberFormatStyleConfiguration.Precision) -> FloatingPointFormatStyle<Value>.Percent {
            var s = self; s.fraction = p.fraction; return s
        }
    }
}
extension FloatingPointFormatStyle.Percent: FormatStyle {
    /// ponytail: '.' as the decimal separator whatever the locale
    public func format(_ value: Value) -> String {
        var s = String(format: "%.\(fraction.upperBound)f", Double(value) * 100)
        if s.contains(".") {   // drop trailing zeros down to the minimum length
            while s.hasSuffix("0"), s.count - 1 - (s.firstIndex(of: ".").map { s.distance(from: s.startIndex, to: $0) } ?? 0) > fraction.lowerBound { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s + "%"
    }
}
extension FormatStyle where Self == FloatingPointFormatStyle<Double>.Percent {
    public static var percent: FloatingPointFormatStyle<Double>.Percent { .init() }
}
extension BinaryInteger {
    /// the number with grouping separators, as Apple's default integer format (ponytail: ',' whatever the locale)
    public func formatted() -> String {
        let d = String(self.magnitude), neg = self < 0
        var out = ""
        for (i, ch) in d.enumerated() { if i > 0 && (d.count - i) % 3 == 0 { out.append(",") }; out.append(ch) }
        return neg ? "-" + out : out
    }
}
extension FormatStyle where Self == FloatingPointFormatStyle<Float> {
    public static var number: FloatingPointFormatStyle<Float> { .init() }
}
extension BinaryFloatingPoint {
    public func formatted() -> String { FloatingPointFormatStyle<Self>().format(self) }
    public func formatted<S>(_ format: S) -> S.FormatOutput where S: FormatStyle, S.FormatInput == Self { format.format(self) }
}

// MARK: - dates

extension Date {
    public static var now: Date { Date() }
    public func ISO8601Format(_ style: ISO8601FormatStyle = .init()) -> String { style.format(self) }
    public struct ISO8601FormatStyle: Sendable, Codable, Hashable {
        public enum TimeZoneSeparator: String, Sendable, Codable {
            case colon = ":"
            case omitted = ""
        }
        public enum DateSeparator: String, Sendable, Codable {
            case dash = "-"
            case omitted = ""
        }
        public enum TimeSeparator: String, Sendable, Codable {
            case colon = ":"
            case omitted = ""
        }
        public enum DateTimeSeparator: String, Sendable, Codable {
            case space = " "
            case standard = "'T'"
        }
        public private(set) var timeSeparator: TimeSeparator
        public private(set) var includingFractionalSeconds: Bool
        public private(set) var timeZoneSeparator: TimeZoneSeparator
        public private(set) var dateSeparator: DateSeparator
        public private(set) var dateTimeSeparator: DateTimeSeparator
        public var timeZone: TimeZone
        public init(dateSeparator: DateSeparator = .dash, dateTimeSeparator: DateTimeSeparator = .standard, timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!) {
            self.init(dateSeparator: dateSeparator, dateTimeSeparator: dateTimeSeparator, timeSeparator: .colon, timeZoneSeparator: .omitted, includingFractionalSeconds: false, timeZone: timeZone)
        }
        public init(dateSeparator: DateSeparator = .dash, dateTimeSeparator: DateTimeSeparator = .standard, timeSeparator: TimeSeparator = .colon, timeZoneSeparator: TimeZoneSeparator = .omitted, includingFractionalSeconds: Bool = false, timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!) {
            self.dateSeparator = dateSeparator; self.dateTimeSeparator = dateTimeSeparator; self.timeSeparator = timeSeparator
            self.timeZoneSeparator = timeZoneSeparator; self.includingFractionalSeconds = includingFractionalSeconds; self.timeZone = timeZone
        }
    }
}
extension Date.ISO8601FormatStyle: Foundation.FormatStyle {
    public func format(_ value: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: value)
        func p(_ v: Int?, _ n: Int = 2) -> String { let s = String(v ?? 0); return String(repeating: "0", count: max(0, n - s.count)) + s }
        let ds = dateSeparator.rawValue, ts = timeSeparator.rawValue
        var s = p(c.year, 4) + ds + p(c.month) + ds + p(c.day) + (dateTimeSeparator == .space ? " " : "T") + p(c.hour) + ts + p(c.minute) + ts + p(c.second)
        if includingFractionalSeconds { s += "." + p((c.nanosecond ?? 0) / 1_000_000, 3) }
        let off = timeZone.secondsFromGMT(for: value)
        s += off == 0 ? "Z" : (off < 0 ? "-" : "+") + p(abs(off) / 3600) + timeZoneSeparator.rawValue + p(abs(off) % 3600 / 60)
        return s
    }
}
extension Date.ISO8601FormatStyle: ParseStrategy {
    public func parse(_ value: String) throws -> Date {
        let f = ISO8601DateFormatter()
        f.timeZone = timeZone
        if includingFractionalSeconds { f.formatOptions.insert(.withFractionalSeconds) }
        guard let d = f.date(from: value) else { throw _MWParseError() }
        return d
    }
}
extension Date.ISO8601FormatStyle: ParseableFormatStyle {
    public var parseStrategy: Date.ISO8601FormatStyle { self }
}
extension FormatStyle where Self == Date.ISO8601FormatStyle {
    @_disfavoredOverload public static var iso8601: Date.ISO8601FormatStyle { .init() }
}
extension ParseableFormatStyle where Self == Date.ISO8601FormatStyle {
    public static var iso8601: Date.ISO8601FormatStyle { .init() }
}
/// ponytail: the full date and time whichever fields are picked
extension Date.ISO8601FormatStyle {
    public func year() -> Date.ISO8601FormatStyle { self }
    public func month() -> Date.ISO8601FormatStyle { self }
    public func day() -> Date.ISO8601FormatStyle { self }
}
extension Date {
    /// a date as the user's locale writes it: a date and time style, or the fields picked (day(), hour()...)
    public struct FormatStyle: Codable, Hashable, Sendable {
        var template = ""
        var dateStyle: DateStyle?
        var timeStyle: TimeStyle?
        public var locale: Locale
        public var timeZone: TimeZone
        public var calendar: Calendar
        public init(date: DateStyle? = nil, time: TimeStyle? = nil, locale: Locale = .autoupdatingCurrent, calendar: Calendar = .autoupdatingCurrent,
                    timeZone: TimeZone = .autoupdatingCurrent) {
            dateStyle = date; timeStyle = time; self.locale = locale; self.calendar = calendar; self.timeZone = timeZone
        }
        public struct DateStyle: Codable, Hashable, Sendable {
            let style: UInt
            public static var omitted: DateStyle { DateStyle(style: 0) }
            public static var numeric: DateStyle { DateStyle(style: 1) }
            public static var abbreviated: DateStyle { DateStyle(style: 2) }
            public static var long: DateStyle { DateStyle(style: 3) }
            public static var complete: DateStyle { DateStyle(style: 4) }
        }
        public struct TimeStyle: Codable, Hashable, Sendable {
            let style: UInt
            public static var omitted: TimeStyle { TimeStyle(style: 0) }
            public static var shortened: TimeStyle { TimeStyle(style: 1) }
            public static var standard: TimeStyle { TimeStyle(style: 2) }
            public static var complete: TimeStyle { TimeStyle(style: 4) }
        }
        /// each field is a DateFormatter template piece
        public struct Symbol: Hashable, Sendable {
            public struct Year: Codable, Hashable, Sendable {
                let t: String
                public static var defaultDigits: Year { Year(t: "y") }
                public static var twoDigits: Year { Year(t: "yy") }
            }
            public struct Month: Codable, Hashable, Sendable {
                let t: String
                public static var defaultDigits: Month { Month(t: "M") }
                public static var twoDigits: Month { Month(t: "MM") }
                public static var abbreviated: Month { Month(t: "MMM") }
                public static var wide: Month { Month(t: "MMMM") }
                public static var narrow: Month { Month(t: "MMMMM") }
            }
            public struct Day: Codable, Hashable, Sendable {
                let t: String
                public static var defaultDigits: Day { Day(t: "d") }
                public static var twoDigits: Day { Day(t: "dd") }
            }
            public struct Weekday: Codable, Hashable, Sendable {
                let t: String
                public static var abbreviated: Weekday { Weekday(t: "EEE") }
                public static var wide: Weekday { Weekday(t: "EEEE") }
            }
            public struct Hour: Codable, Hashable, Sendable {
                let t: String
                public struct AMPMStyle: Codable, Hashable, Sendable {
                    let shown: Bool
                    public static var omitted: AMPMStyle { AMPMStyle(shown: false) }
                    public static var narrow: AMPMStyle { AMPMStyle(shown: true) }
                    public static var abbreviated: AMPMStyle { AMPMStyle(shown: true) }
                    public static var wide: AMPMStyle { AMPMStyle(shown: true) }
                }
                public static func defaultDigits(amPM: AMPMStyle) -> Hour { Hour(t: amPM.shown ? "j" : "H") }
                public static func twoDigits(amPM: AMPMStyle) -> Hour { Hour(t: amPM.shown ? "jj" : "HH") }
            }
            public struct Minute: Codable, Hashable, Sendable {
                let t: String
                public static var defaultDigits: Minute { Minute(t: "m") }
                public static var twoDigits: Minute { Minute(t: "mm") }
            }
            public struct Second: Codable, Hashable, Sendable {
                let t: String
                public static var defaultDigits: Second { Second(t: "s") }
                public static var twoDigits: Second { Second(t: "ss") }
            }
        }
        func adding(_ t: String) -> FormatStyle { var s = self; s.template += t; return s }
        public func year(_ format: Symbol.Year = .defaultDigits) -> FormatStyle { adding(format.t) }
        public func month(_ format: Symbol.Month = .defaultDigits) -> FormatStyle { adding(format.t) }
        public func day(_ format: Symbol.Day = .defaultDigits) -> FormatStyle { adding(format.t) }
        public func weekday(_ format: Symbol.Weekday = .abbreviated) -> FormatStyle { adding(format.t) }
        public func hour(_ format: Symbol.Hour = .defaultDigits(amPM: .abbreviated)) -> FormatStyle { adding(format.t) }
        public func minute(_ format: Symbol.Minute = .defaultDigits) -> FormatStyle { adding(format.t) }
        public func second(_ format: Symbol.Second = .defaultDigits) -> FormatStyle { adding(format.t) }
        public func locale(_ locale: Locale) -> FormatStyle { var s = self; s.locale = locale; return s }
    }
    public func formatted() -> String { Date.FormatStyle(date: .numeric, time: .shortened).format(self) }
    public func formatted(date: FormatStyle.DateStyle, time: FormatStyle.TimeStyle) -> String { Date.FormatStyle(date: date, time: time).format(self) }
    public func formatted<F>(_ format: F) -> F.FormatOutput where F: Foundation.FormatStyle, F.FormatInput == Date { format.format(self) }
}
extension Date.FormatStyle: Foundation.FormatStyle {
    public func format(_ value: Date) -> String {
        let f = DateFormatter()
        f.locale = locale; f.timeZone = timeZone; f.calendar = calendar
        if !template.isEmpty {
            f.dateFormat = DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: locale) ?? template
        } else if dateStyle == nil && timeStyle == nil {
            f.dateStyle = .short; f.timeStyle = .short
        } else {
            f.dateStyle = DateFormatter.Style(rawValue: dateStyle?.style ?? 0) ?? .none
            f.timeStyle = DateFormatter.Style(rawValue: timeStyle?.style ?? 0) ?? .none
        }
        return f.string(from: value)
    }
}
extension FormatStyle where Self == Date.FormatStyle {
    public static var dateTime: Date.FormatStyle { Date.FormatStyle() }
}
extension Locale {
    public struct Language: Hashable, Codable, Sendable {
        let identifier: String
        public init(identifier: String) { self.identifier = identifier }
        public var minimalIdentifier: String { identifier }
        public var characterDirection: Locale.LanguageDirection { NSLocale.characterDirection(forLanguage: identifier) }
    }
}

// MARK: - URLs

extension URL {
    public enum DirectoryHint: Sendable, Equatable, Hashable {
        case isDirectory
        case notDirectory
        case checkFileSystem
        case inferFromPath
    }
    func _isDirectory(_ path: String, _ hint: DirectoryHint) -> Bool {
        switch hint {
        case .isDirectory: return true
        case .notDirectory: return false
        case .checkFileSystem: var d: ObjCBool = false; return FileManager.default.fileExists(atPath: path, isDirectory: &d) && d.boolValue
        case .inferFromPath: return path.hasSuffix("/")
        }
    }
    public init(filePath path: String, directoryHint: DirectoryHint = .inferFromPath, relativeTo base: URL? = nil) {
        let dir = URL._isDirectoryHint(path, directoryHint)
        if let base = base { self.init(fileURLWithPath: path, isDirectory: dir, relativeTo: base) } else { self.init(fileURLWithPath: path, isDirectory: dir) }
    }
    static func _isDirectoryHint(_ path: String, _ hint: DirectoryHint) -> Bool { URL(fileURLWithPath: "/")._isDirectory(path, hint) }
    public func appending<S>(path: S, directoryHint: DirectoryHint = .inferFromPath) -> URL where S: StringProtocol {
        let p = String(path)
        return appendingPathComponent(p, isDirectory: _isDirectory(isFileURL ? self.path + "/" + p : p, directoryHint))
    }
    public func appending<S>(component: S, directoryHint: DirectoryHint = .inferFromPath) -> URL where S: StringProtocol {
        appending(path: component, directoryHint: directoryHint)
    }
    public mutating func append<S>(path: S, directoryHint: DirectoryHint = .inferFromPath) where S: StringProtocol {
        self = appending(path: path, directoryHint: directoryHint)
    }
    public func path(percentEncoded: Bool = true) -> String {
        let p = path
        return percentEncoded ? (p.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p) : p
    }
}

// MARK: - localized strings

extension String {
    /// a string to look up in a bundle's tables: interpolations become format specifiers in the key ("%lld", "%@"),
    /// filled in after the lookup
    public struct LocalizationValue: Equatable, Hashable, Sendable, Codable, ExpressibleByStringInterpolation {
        let key: String
        var values: [String] = []
        public init(_ value: String) { key = value }
        public init(stringLiteral value: String) { key = value }
        public init(stringInterpolation: StringInterpolation) { key = stringInterpolation.key; values = stringInterpolation.values }
        public struct StringInterpolation: StringInterpolationProtocol, Sendable {
            var key = "", values: [String] = []
            public init(literalCapacity: Int, interpolationCount: Int) {}
            public mutating func appendLiteral(_ literal: String) { key += literal.replacingOccurrences(of: "%", with: "%%") }
            public mutating func appendInterpolation(_ string: String) { key += "%@"; values.append(string) }
            public mutating func appendInterpolation<T>(_ value: T, specifier: String) where T: _FormatSpecifiable {
                key += specifier; values.append(String(format: specifier, value._arg))
            }
            public mutating func appendInterpolation<T>(_ value: T) where T: _FormatSpecifiable { appendInterpolation(value, specifier: value._specifier) }
            @_disfavoredOverload public mutating func appendInterpolation<T>(_ value: T) { appendInterpolation(String(describing: value)) }
        }
        /// the looked-up format with the interpolated values in place of its specifiers, in order
        func filled(_ format: String) -> String {
            if values.isEmpty { return format }
            var out = "", i = format.startIndex, k = 0
            while i < format.endIndex {
                let ch = format[i]; i = format.index(after: i)
                guard ch == "%", i < format.endIndex else { out.append(ch); continue }
                if format[i] == "%" { out.append("%"); i = format.index(after: i); continue }
                while i < format.endIndex, "0123456789$.-+ #lhqLzjt".contains(format[i]) { i = format.index(after: i) }
                if i < format.endIndex { i = format.index(after: i) }
                out += k < values.count ? values[k] : ""; k += 1
            }
            return out
        }
    }
    public init(localized keyAndValue: String.LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = keyAndValue.filled((bundle ?? .main).localizedString(forKey: keyAndValue.key, value: keyAndValue.key, table: table))
    }
    public init(localized key: StaticString, defaultValue: String.LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = defaultValue.filled((bundle ?? .main).localizedString(forKey: "\(key)", value: defaultValue.key, table: table))
    }
    public func localized(table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) -> String {
        (bundle ?? .main).localizedString(forKey: self, value: self, table: table)
    }
}

/// a value that can be interpolated into a localized string with a printf specifier
public protocol _FormatSpecifiable: Equatable {
    associatedtype _Arg: CVarArg
    var _arg: Self._Arg { get }
    var _specifier: String { get }
}
extension Int: _FormatSpecifiable { public var _arg: Int { self }; public var _specifier: String { "%lld" } }
extension Int32: _FormatSpecifiable { public var _arg: Int32 { self }; public var _specifier: String { "%d" } }
extension Int64: _FormatSpecifiable { public var _arg: Int64 { self }; public var _specifier: String { "%lld" } }
extension UInt: _FormatSpecifiable { public var _arg: UInt { self }; public var _specifier: String { "%llu" } }
extension Double: _FormatSpecifiable { public var _arg: Double { self }; public var _specifier: String { "%lf" } }
extension Float: _FormatSpecifiable { public var _arg: Float { self }; public var _specifier: String { "%f" } }

// MARK: - URLRequest

public struct URLRequest: ReferenceConvertible, Equatable, Hashable, CustomStringConvertible {
    public typealias ReferenceType = NSURLRequest
    public typealias CachePolicy = NSURLRequest.CachePolicy
    var _handle: NSMutableURLRequest
    public init(url: URL, cachePolicy: CachePolicy = .useProtocolCachePolicy, timeoutInterval: TimeInterval = 60.0) {
        _handle = NSMutableURLRequest(url: url, cachePolicy: cachePolicy, timeoutInterval: timeoutInterval)
    }
    init(_bridged r: NSURLRequest) { _handle = r.mutableCopy() as! NSMutableURLRequest }
    mutating func _mutate(_ f: (NSMutableURLRequest) -> Void) {
        if !isKnownUniquelyReferenced(&_handle) { _handle = _handle.mutableCopy() as! NSMutableURLRequest }
        f(_handle)
    }
    public var url: URL? {
        get { _handle.url }
        set { _mutate { $0.url = newValue } }
    }
    public var httpMethod: String? {
        get { _handle.httpMethod }
        set { _mutate { $0.httpMethod = newValue ?? "GET" } }
    }
    public var httpBody: Data? {
        get { _handle.httpBody }
        set { _mutate { $0.httpBody = newValue } }
    }
    public var timeoutInterval: TimeInterval {
        get { _handle.timeoutInterval }
        set { _mutate { $0.timeoutInterval = newValue } }
    }
    public var cachePolicy: CachePolicy {
        get { _handle.cachePolicy }
        set { _mutate { $0.cachePolicy = newValue } }
    }
    public var allHTTPHeaderFields: [String: String]? {
        get { _handle.allHTTPHeaderFields }
        set { _mutate { $0.allHTTPHeaderFields = newValue } }
    }
    public func value(forHTTPHeaderField field: String) -> String? { _handle.value(forHTTPHeaderField: field) }
    public mutating func setValue(_ value: String?, forHTTPHeaderField field: String) { _mutate { $0.setValue(value, forHTTPHeaderField: field) } }
    public mutating func addValue(_ value: String, forHTTPHeaderField field: String) { _mutate { $0.addValue(value, forHTTPHeaderField: field) } }
    public var description: String { url?.description ?? "url: nil" }
    public var debugDescription: String { description }
    public func hash(into hasher: inout Hasher) { hasher.combine(url); hasher.combine(httpMethod) }
    public static func == (a: URLRequest, b: URLRequest) -> Bool { a.url == b.url && a.httpMethod == b.httpMethod && a.httpBody == b.httpBody }
}
extension URLRequest: _ObjectiveCBridgeable {
    public static func _getObjectiveCType() -> Any.Type { NSURLRequest.self }
    public func _bridgeToObjectiveC() -> NSURLRequest { _handle.copy() as! NSURLRequest }
    public static func _forceBridgeFromObjectiveC(_ input: NSURLRequest, result: inout URLRequest?) { result = URLRequest(_bridged: input) }
    public static func _conditionallyBridgeFromObjectiveC(_ input: NSURLRequest, result: inout URLRequest?) -> Bool { result = URLRequest(_bridged: input); return true }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSURLRequest?) -> URLRequest { URLRequest(_bridged: source!) }
}

// MARK: - files and sessions

extension FileHandle {
    public func readToEnd() throws -> Data? { let d = readDataToEndOfFile(); return d.isEmpty ? nil : d }
    public func read(upToCount count: Int) throws -> Data? { let d = readData(ofLength: count); return d.isEmpty ? nil : d }
    public func write<T: DataProtocol>(contentsOf data: T) throws { write(Data(data)) }
}
extension FileManager {
    public func enumerator(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options mask: FileManager.DirectoryEnumerationOptions = [], errorHandler handler: ((URL, Error) -> Bool)? = nil) -> FileManager.DirectoryEnumerator? {
        __enumerator(at: url, includingPropertiesForKeys: keys, options: mask, errorHandler: handler.map { h in { u, e in h(u, e) } })
    }
    /// ponytail: the original is removed and the new item moved in its place (no backup item, no options)
    public func replaceItemAt(_ originalItemURL: URL, withItemAt newItemURL: URL, backupItemName: String? = nil, options: FileManager.ItemReplacementOptions = []) throws -> URL? {
        if fileExists(atPath: originalItemURL.path) { try removeItem(at: originalItemURL) }
        try moveItem(at: newItemURL, to: originalItemURL)
        return originalItemURL
    }
}
// ponytail: no async URLSession.data(from:) / data(for:) yet: the overlays are built before _Concurrency (an app's call
// to them stops it, as any missing function does)

// MARK: - key-value observing with key paths (Publishers+KeyValueObserving.swift of the 5.4 overlay builds on it)
// ponytail: no NSKeyValueObservingCustomization (keyPathsAffectingValue, automaticallyNotifiesObservers by key path)

public protocol _KeyValueCodingAndObserving {}
extension NSObject: _KeyValueCodingAndObserving {}
public struct NSKeyValueObservedChange<Value> {
    public typealias Kind = NSKeyValueChange
    public let kind: Kind
    public let newValue: Value?
    public let oldValue: Value?
    public let indexes: IndexSet?
    public let isPrior: Bool
}
public class NSKeyValueObservation: NSObject {
    private final class Helper: NSObject {
        weak var object: NSObject?
        let path: String
        let callback: (NSObject, [NSKeyValueChangeKey: Any]) -> Void
        init(_ object: NSObject, _ path: String, _ options: NSKeyValueObservingOptions, _ callback: @escaping (NSObject, [NSKeyValueChangeKey: Any]) -> Void) {
            self.object = object; self.path = path; self.callback = callback
            super.init()
            object.addObserver(self, forKeyPath: path, options: options, context: nil)
        }
        override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
            guard let o = object as? NSObject, o === self.object else { return }
            callback(o, change ?? [:])
        }
        func invalidate() {
            object?.removeObserver(self, forKeyPath: path)
            object = nil
        }
    }
    private let helper: Helper
    fileprivate init(_ object: NSObject, _ path: String, _ options: NSKeyValueObservingOptions, _ callback: @escaping (NSObject, [NSKeyValueChangeKey: Any]) -> Void) {
        helper = Helper(object, path, options, callback)
    }
    @objc public func invalidate() { helper.invalidate() }
    deinit { helper.invalidate() }
}
extension _KeyValueCodingAndObserving {
    /// observes the property at `keyPath` (an @objc property) until the observation is invalidated or released
    public func observe<Value>(_ keyPath: KeyPath<Self, Value>, options: NSKeyValueObservingOptions = [],
                               changeHandler: @escaping (Self, NSKeyValueObservedChange<Value>) -> Void) -> NSKeyValueObservation {
        guard let path = keyPath._kvcKeyPathString else { fatalError("observe: \(keyPath) is not an @objc property") }
        return NSKeyValueObservation(self as! NSObject, path, options) { obj, c in
            func value(_ v: Any?) -> Value? { v is NSNull ? nil : v as? Value }
            let kind = NSKeyValueChange(rawValue: (c[.kindKey] as? UInt) ?? 1) ?? .setting
            changeHandler(obj as! Self, NSKeyValueObservedChange(kind: kind, newValue: value(c[.newKey]), oldValue: value(c[.oldKey]),
                                                                 indexes: c[.indexesKey] as? IndexSet, isPrior: (c[.notificationIsPriorKey] as? Bool) ?? false))
        }
    }
    public func willChangeValue<Value>(for keyPath: __owned KeyPath<Self, Value>) {
        (self as! NSObject).willChangeValue(forKey: keyPath._kvcKeyPathString!)
    }
    public func didChangeValue<Value>(for keyPath: __owned KeyPath<Self, Value>) {
        (self as! NSObject).didChangeValue(forKey: keyPath._kvcKeyPathString!)
    }
}
