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
extension Date.ISO8601FormatStyle: FormatStyle {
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
    public static var iso8601: Date.ISO8601FormatStyle { .init() }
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
    /// a string to look up in a bundle's tables (ponytail: interpolations become part of the key, as text)
    public struct LocalizationValue: Equatable, Hashable, Sendable, Codable, ExpressibleByStringInterpolation {
        let key: String
        public init(_ value: String) { key = value }
        public init(stringLiteral value: String) { key = value }
        public init(stringInterpolation: DefaultStringInterpolation) { key = String(stringInterpolation: stringInterpolation) }
    }
    public init(localized keyAndValue: String.LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = (bundle ?? .main).localizedString(forKey: keyAndValue.key, value: keyAndValue.key, table: table)
    }
    public init(localized key: StaticString, defaultValue: String.LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = (bundle ?? .main).localizedString(forKey: "\(key)", value: defaultValue.key, table: table)
    }
    public func localized(table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) -> String {
        (bundle ?? .main).localizedString(forKey: self, value: self, table: table)
    }
}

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
}
