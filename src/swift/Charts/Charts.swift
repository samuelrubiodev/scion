// Charts (macOS 13): Swift Charts with Apple's names. A Chart draws line and point marks over x and y axes (numbers,
// dates or categories), with series, colors, symbols, line styles, the app's own axis marks (grid lines, ticks,
// value labels) and scale domains.
// ponytail: no bar, area, rule, rectangle or sector marks yet, no legends, no chart selection or scrolling, and no
// log or other scale types (the scale type is accepted). Axes take at most 6 automatic values.
import Foundation
import SwiftUI
@_spi(Scion) import SwiftUI

// MARK: - plottable values

public protocol Plottable {
    associatedtype PrimitivePlottable
    var primitivePlottable: Self.PrimitivePlottable { get }
    init?(primitivePlottable: Self.PrimitivePlottable)
}
extension Int: Plottable {
    public var primitivePlottable: Int { self }
    public init?(primitivePlottable: Int) { self = primitivePlottable }
}
extension Double: Plottable {
    public var primitivePlottable: Double { self }
    public init?(primitivePlottable: Double) { self = primitivePlottable }
}
extension Float: Plottable {
    public var primitivePlottable: Float { self }
    public init?(primitivePlottable: Float) { self = primitivePlottable }
}
extension CGFloat: Plottable {
    public var primitivePlottable: CGFloat { self }
    public init?(primitivePlottable: CGFloat) { self = primitivePlottable }
}
extension String: Plottable {
    public var primitivePlottable: String { self }
    public init?(primitivePlottable: String) { self = primitivePlottable }
}
extension Date: Plottable {
    public var primitivePlottable: Date { self }
    public init?(primitivePlottable: Date) { self = primitivePlottable }
}

/// a value on an axis, as the chart places it: a number (dates as seconds) or a category
enum _MWPlot: Hashable {
    case number(Double), date(Double), category(String)
    init(_ v: Any) {
        switch v {
        case let d as Date: self = .date(d.timeIntervalSinceReferenceDate)
        case let i as Int: self = .number(Double(i))
        case let d as Double: self = .number(d)
        case let f as Float: self = .number(Double(f))
        case let c as CGFloat: self = .number(Double(c))
        case let s as String: self = .category(s)
        default: self = .category(String(describing: v))
        }
    }
    var number: Double? { switch self { case .number(let d), .date(let d): return d; case .category: return nil } }
}

public struct PlottableValue<Value: Plottable> {
    let label: String, value: Value
    public static func value(_ label: LocalizedStringKey, _ value: Value) -> PlottableValue<Value> { PlottableValue(label: "\(label)", value: value) }
    @_disfavoredOverload public static func value<S: StringProtocol>(_ label: S, _ value: Value) -> PlottableValue<Value> { PlottableValue(label: String(label), value: value) }
    public static func value(_ label: Text, _ value: Value) -> PlottableValue<Value> { PlottableValue(label: "", value: value) }
}

// MARK: - chart content

public protocol ChartContent {
    associatedtype Body: ChartContent
    @ChartContentBuilder var body: Self.Body { get }
}
extension Never: ChartContent {}   // (body: SwiftUI's, of Never: View)
private let _mwConformanceMarker: UInt8 = 0
extension ChartContent {
    public static var conformanceToChartContent: UnsafeRawPointer { withUnsafePointer(to: _mwConformanceMarker) { UnsafeRawPointer($0) } }
}

/// what a mark looks like: its modifiers, from the outermost
struct _MWMarkStyle {
    var color: Color? = nil, symbol: BasicChartSymbolShape? = nil, symbolSize: CGFloat? = nil, line: StrokeStyle? = nil
}
/// a mark, as the chart draws it
struct _MWMark {
    enum Kind { case line, point }
    let kind: Kind, x: _MWPlot, y: _MWPlot, series: String?, style: _MWMarkStyle
}
protocol _MWChartContent { func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) }
func _mwCollect(_ c: Any, _ into: inout [_MWMark], _ style: _MWMarkStyle) {
    if let m = c as? _MWChartContent { m._mwMarks(&into, style); return }
    if let cc = c as? any ChartContent { _mwCollectBody(cc, &into, style) }
}
private func _mwCollectBody<C: ChartContent>(_ c: C, _ into: inout [_MWMark], _ style: _MWMarkStyle) {
    if C.Body.self != Never.self { _mwCollect(c.body, &into, style) }
}

public struct LineMark: ChartContent {
    public typealias Body = Never
    public var body: Never { fatalError() }
    let x: _MWPlot, y: _MWPlot, series: String?
    public init<X: Plottable, Y: Plottable>(x: PlottableValue<X>, y: PlottableValue<Y>) {
        self.x = _MWPlot(x.value); self.y = _MWPlot(y.value); series = nil
    }
    public init<X: Plottable, Y: Plottable, S: Plottable>(x: PlottableValue<X>, y: PlottableValue<Y>, series: PlottableValue<S>) {
        self.x = _MWPlot(x.value); self.y = _MWPlot(y.value); self.series = "\(series.value)"
    }
}
extension LineMark: _MWChartContent {
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) { into.append(_MWMark(kind: .line, x: x, y: y, series: series, style: style)) }
}
public struct PointMark: ChartContent {
    public typealias Body = Never
    public var body: Never { fatalError() }
    let x: _MWPlot, y: _MWPlot
    public init<X: Plottable, Y: Plottable>(x: PlottableValue<X>, y: PlottableValue<Y>) { self.x = _MWPlot(x.value); self.y = _MWPlot(y.value) }
}
extension PointMark: _MWChartContent {
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) { into.append(_MWMark(kind: .point, x: x, y: y, series: nil, style: style)) }
}

/// chart content with a modifier (ponytail: one type for all of them; Apple has one per modifier)
public struct _ChartContentModifier<Content: ChartContent>: ChartContent, _MWChartContent {
    public typealias Body = Never
    public var body: Never { fatalError() }
    let content: Content, apply: (inout _MWMarkStyle) -> Void
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) {
        var s = style
        apply(&s)
        _mwCollect(content, &into, s)
    }
}
extension ChartContent {
    func _mwModified(_ f: @escaping (inout _MWMarkStyle) -> Void) -> _ChartContentModifier<Self> { _ChartContentModifier(content: self, apply: f) }
    public func foregroundStyle<S: ShapeStyle>(_ style: S) -> some ChartContent {
        let c = style as? Color
        return _mwModified { if $0.color == nil { $0.color = c } }
    }
    public func symbol<S: ChartSymbolShape>(_ symbol: S) -> some ChartContent {
        let b = symbol as? BasicChartSymbolShape
        return _mwModified { if $0.symbol == nil { $0.symbol = b } }
    }
    public func symbolSize(_ size: CGFloat) -> some ChartContent { _mwModified { if $0.symbolSize == nil { $0.symbolSize = size } } }
    public func lineStyle(_ style: StrokeStyle) -> some ChartContent { _mwModified { if $0.line == nil { $0.line = style } } }
}

// MARK: - symbols

public protocol ChartSymbolShape: Shape {}
public struct BasicChartSymbolShape: ChartSymbolShape {
    enum Kind { case circle, square, triangle, diamond, pentagon, plus, cross, asterisk }
    let kind: Kind
    public func path(in r: CGRect) -> Path {
        var p = Path()
        switch kind {
        case .square: p.addRect(r)
        case .diamond, .triangle, .pentagon, .plus, .cross, .asterisk:
            p.addLines([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)])
            p.closeSubpath()
        case .circle: p.addEllipse(in: r)
        }
        return p
    }
}
extension ChartSymbolShape where Self == BasicChartSymbolShape {
    public static var circle: BasicChartSymbolShape { BasicChartSymbolShape(kind: .circle) }
    public static var square: BasicChartSymbolShape { BasicChartSymbolShape(kind: .square) }
    public static var triangle: BasicChartSymbolShape { BasicChartSymbolShape(kind: .triangle) }
    public static var diamond: BasicChartSymbolShape { BasicChartSymbolShape(kind: .diamond) }
    public static var pentagon: BasicChartSymbolShape { BasicChartSymbolShape(kind: .pentagon) }
    public static var plus: BasicChartSymbolShape { BasicChartSymbolShape(kind: .plus) }
    public static var cross: BasicChartSymbolShape { BasicChartSymbolShape(kind: .cross) }
    public static var asterisk: BasicChartSymbolShape { BasicChartSymbolShape(kind: .asterisk) }
}

// MARK: - builders

@frozen public struct BuilderPair<First, Second> {
    @usableFromInline var first: First
    @usableFromInline var second: Second
    @inlinable init(first: First, second: Second) { self.first = first; self.second = second }
}
extension BuilderPair: ChartContent, _MWChartContent where First: ChartContent, Second: ChartContent {
    public var body: Never { fatalError() }
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) { _mwCollect(first, &into, style); _mwCollect(second, &into, style) }
}
@frozen public enum BuilderConditional<TrueContent, FalseContent> {
    case trueContent(TrueContent)
    case falseContent(FalseContent)
}
extension BuilderConditional: ChartContent, _MWChartContent where TrueContent: ChartContent, FalseContent: ChartContent {
    public var body: Never { fatalError() }
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) {
        switch self { case .trueContent(let t): _mwCollect(t, &into, style); case .falseContent(let f): _mwCollect(f, &into, style) }
    }
}
extension Optional: ChartContent, _MWChartContent where Wrapped: ChartContent {
    public var body: Never { fatalError() }
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) { if let w = self { _mwCollect(w, &into, style) } }
}
extension ForEach: ChartContent, _MWChartContent where Content: ChartContent {
    public var body: Never { fatalError() }
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) { for e in data { _mwCollect(content(e), &into, style) } }
}
extension ForEach where Content: ChartContent {
    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ChartContentBuilder content: @escaping (Data.Element) -> Content) {
        self.init(_mwData: data, id: { $0[keyPath: id] }, content: content)
    }
}
extension ForEach where ID == Data.Element.ID, Content: ChartContent, Data.Element: Identifiable {
    public init(_ data: Data, @ChartContentBuilder content: @escaping (Data.Element) -> Content) {
        self.init(_mwData: data, id: { $0.id }, content: content)
    }
}
@resultBuilder public struct ChartContentBuilder {
    @_alwaysEmitIntoClient public static func buildExpression<C: ChartContent>(_ content: C) -> C { content }
    @_alwaysEmitIntoClient public static func buildBlock() -> EmptyChartContent { EmptyChartContent() }
    @_alwaysEmitIntoClient public static func buildPartialBlock<C: ChartContent>(first content: C) -> C { content }
    @_alwaysEmitIntoClient public static func buildPartialBlock<C0: ChartContent, C1: ChartContent>(accumulated: C0, next: C1) -> BuilderPair<C0, C1> {
        BuilderPair(first: accumulated, second: next)
    }
    @_alwaysEmitIntoClient public static func buildIf<C: ChartContent>(_ content: C?) -> C? { content }
    @_alwaysEmitIntoClient public static func buildEither<T: ChartContent, F: ChartContent>(first: T) -> BuilderConditional<T, F> { .trueContent(first) }
    @_alwaysEmitIntoClient public static func buildEither<T: ChartContent, F: ChartContent>(second: F) -> BuilderConditional<T, F> { .falseContent(second) }
    @_alwaysEmitIntoClient public static func buildLimitedAvailability<C: ChartContent>(_ content: C) -> AnyChartContent { AnyChartContent(content) }
}
public struct EmptyChartContent: ChartContent, _MWChartContent {
    public typealias Body = Never
    public var body: Never { fatalError() }
    public init() {}
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) {}
}
public struct AnyChartContent: ChartContent, _MWChartContent {
    public typealias Body = Never
    public var body: Never { fatalError() }
    let content: Any
    public init<C: ChartContent>(_ content: C) { self.content = content }
    func _mwMarks(_ into: inout [_MWMark], _ style: _MWMarkStyle) { _mwCollect(content, &into, style) }
}

// MARK: - axes

public struct AxisValue {
    let value: Any
    public let index: Int
    public let count: Int
    public func `as`<P: Plottable>(_ type: P.Type) -> P? { value as? P }
}
public protocol AxisMark {
    associatedtype Body: AxisMark
    @AxisMarkBuilder var body: Self.Body { get }
}
extension Never: AxisMark {}
extension AxisMark {
    public static var conformanceToAxisMark: UnsafeRawPointer { withUnsafePointer(to: _mwConformanceMarker) { UnsafeRawPointer($0) } }
}
/// an axis mark, as the chart draws it
enum _MWAxisMark {
    case grid(StrokeStyle?), tick(StrokeStyle?), label(AnyView?)
}
protocol _MWAxisMarks { func _mwAxisMarks(_ into: inout [_MWAxisMark]) }
func _mwCollectAxis(_ m: Any, _ into: inout [_MWAxisMark]) { (m as? _MWAxisMarks)?._mwAxisMarks(&into) }

public struct AxisGridLine: AxisMark, _MWAxisMarks {
    public typealias Body = Never
    public var body: Never { fatalError() }
    let stroke: StrokeStyle?
    public init(centered: Bool? = nil, stroke: StrokeStyle? = nil) { self.stroke = stroke }
    func _mwAxisMarks(_ into: inout [_MWAxisMark]) { into.append(.grid(stroke)) }
}
public struct AxisTick: AxisMark, _MWAxisMarks {
    public typealias Body = Never
    public var body: Never { fatalError() }
    public struct Length {
        let points: CGFloat?
        public static var automatic: AxisTick.Length { Length(points: nil) }
        public static var label: AxisTick.Length { Length(points: nil) }
        public static func longestLabel() -> AxisTick.Length { Length(points: nil) }
        public static func label(extendPastBy: CGFloat) -> AxisTick.Length { Length(points: nil) }
    }
    let stroke: StrokeStyle?
    public init(centered: Bool? = nil, length: AxisTick.Length = .automatic, stroke: StrokeStyle? = nil) { self.stroke = stroke }
    func _mwAxisMarks(_ into: inout [_MWAxisMark]) { into.append(.tick(stroke)) }
}
public struct AxisValueLabelCollisionResolution {
    public static var automatic: AxisValueLabelCollisionResolution { .init() }
    public static var greedy: AxisValueLabelCollisionResolution { .init() }
    public static var truncate: AxisValueLabelCollisionResolution { .init() }
    public static var disabled: AxisValueLabelCollisionResolution { .init() }
}
public struct AxisValueLabelOrientation {
    public static var automatic: AxisValueLabelOrientation { .init() }
    public static var horizontal: AxisValueLabelOrientation { .init() }
    public static var vertical: AxisValueLabelOrientation { .init() }
    public static var verticalReversed: AxisValueLabelOrientation { .init() }
}
public struct AxisValueLabel<Content: View>: AxisMark, _MWAxisMarks {
    public typealias Body = Never
    public var body: Never { fatalError() }
    let content: Content?
    public init(centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil,
                collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil,
                orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil,
                @ViewBuilder content: () -> Content) {
        self.content = content()
    }
    func _mwAxisMarks(_ into: inout [_MWAxisMark]) { into.append(.label(content.map { AnyView($0) })) }
}
extension AxisValueLabel where Content == Text {
    /// the value itself, formatted
    public init(centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil,
                collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil,
                orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) {
        content = nil
    }
}
extension BuilderPair: AxisMark, _MWAxisMarks where First: AxisMark, Second: AxisMark {
    public var body: Never { fatalError() }

    func _mwAxisMarks(_ into: inout [_MWAxisMark]) { _mwCollectAxis(first, &into); _mwCollectAxis(second, &into) }
}
extension BuilderConditional: AxisMark, _MWAxisMarks where TrueContent: AxisMark, FalseContent: AxisMark {
    public var body: Never { fatalError() }

    func _mwAxisMarks(_ into: inout [_MWAxisMark]) {
        switch self { case .trueContent(let t): _mwCollectAxis(t, &into); case .falseContent(let f): _mwCollectAxis(f, &into) }
    }
}
extension Optional: AxisMark, _MWAxisMarks where Wrapped: AxisMark {
    public var body: Never { fatalError() }

    func _mwAxisMarks(_ into: inout [_MWAxisMark]) { if let w = self { _mwCollectAxis(w, &into) } }
}
public struct EmptyAxisMark: AxisMark, _MWAxisMarks {
    public typealias Body = Never
    public var body: Never { fatalError() }
    public init() {}
    func _mwAxisMarks(_ into: inout [_MWAxisMark]) {}
}
@resultBuilder public struct AxisMarkBuilder {
    @_alwaysEmitIntoClient public static func buildExpression<M: AxisMark>(_ mark: M) -> M { mark }
    @_alwaysEmitIntoClient public static func buildBlock() -> EmptyAxisMark { EmptyAxisMark() }
    @_alwaysEmitIntoClient public static func buildPartialBlock<M: AxisMark>(first mark: M) -> M { mark }
    @_alwaysEmitIntoClient public static func buildPartialBlock<M0: AxisMark, M1: AxisMark>(accumulated: M0, next: M1) -> BuilderPair<M0, M1> {
        BuilderPair(first: accumulated, second: next)
    }
    @_alwaysEmitIntoClient public static func buildIf<M: AxisMark>(_ mark: M?) -> M? { mark }
    @_alwaysEmitIntoClient public static func buildEither<T: AxisMark, F: AxisMark>(first: T) -> BuilderConditional<T, F> { .trueContent(first) }
    @_alwaysEmitIntoClient public static func buildEither<T: AxisMark, F: AxisMark>(second: F) -> BuilderConditional<T, F> { .falseContent(second) }
}

public struct AxisMarkPreset {
    public static var automatic: AxisMarkPreset { .init() }
    public static var extended: AxisMarkPreset { .init() }
    public static var aligned: AxisMarkPreset { .init() }
    public static var inset: AxisMarkPreset { .init() }
}
public struct AxisMarkPosition {
    let kind: Int
    public static var automatic: AxisMarkPosition { .init(kind: 0) }
    public static var leading: AxisMarkPosition { .init(kind: 1) }
    public static var trailing: AxisMarkPosition { .init(kind: 2) }
    public static var top: AxisMarkPosition { .init(kind: 3) }
    public static var bottom: AxisMarkPosition { .init(kind: 4) }
}
public protocol AxisContent {
    associatedtype Body: AxisContent
    @AxisContentBuilder var body: Self.Body { get }
}
extension Never: AxisContent {}
/// an axis, as the chart draws it: the values to mark (nil: automatic), and what to draw at each
struct _MWAxis {
    let values: [Any]?, marks: (AxisValue) -> [_MWAxisMark]
}
protocol _MWAxisContent { func _mwAxes(_ into: inout [_MWAxis]) }
public struct AxisMarks<Content: AxisMark>: AxisContent, _MWAxisContent {
    public typealias Body = Never
    public var body: Never { fatalError() }
    let values: [Any]?, content: (AxisValue) -> Content
    public init<Values: Plottable>(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [Values],
                                   @AxisMarkBuilder content: @escaping (AxisValue) -> Content) {
        self.values = values; self.content = content
    }
    public init(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, @AxisMarkBuilder content: @escaping (AxisValue) -> Content) {
        values = nil; self.content = content
    }
    func _mwAxes(_ into: inout [_MWAxis]) {
        let content = content
        into.append(_MWAxis(values: values) { v in var r: [_MWAxisMark] = []; _mwCollectAxis(content(v), &r); return r })
    }
}
extension AxisMarks where Content == BuilderPair<BuilderPair<AxisGridLine, AxisTick>, AxisValueLabel<Text>> {
    public init(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic) {
        self.init(preset: preset, position: position) { _ in
            BuilderPair(first: BuilderPair(first: AxisGridLine(), second: AxisTick()), second: AxisValueLabel())
        }
    }
}
extension BuilderPair: AxisContent, _MWAxisContent where First: AxisContent, Second: AxisContent {
    public var body: Never { fatalError() }

    func _mwAxes(_ into: inout [_MWAxis]) { (first as? _MWAxisContent)?._mwAxes(&into); (second as? _MWAxisContent)?._mwAxes(&into) }
}
public struct EmptyAxisContent: AxisContent, _MWAxisContent {
    public typealias Body = Never
    public var body: Never { fatalError() }
    public init() {}
    func _mwAxes(_ into: inout [_MWAxis]) {}
}
@resultBuilder public struct AxisContentBuilder {
    @_alwaysEmitIntoClient public static func buildExpression<C: AxisContent>(_ content: C) -> C { content }
    @_alwaysEmitIntoClient public static func buildBlock() -> EmptyAxisContent { EmptyAxisContent() }
    @_alwaysEmitIntoClient public static func buildPartialBlock<C: AxisContent>(first content: C) -> C { content }
    @_alwaysEmitIntoClient public static func buildPartialBlock<C0: AxisContent, C1: AxisContent>(accumulated: C0, next: C1) -> BuilderPair<C0, C1> {
        BuilderPair(first: accumulated, second: next)
    }
}

// MARK: - scales

public protocol ScaleDomain {}
extension ClosedRange: ScaleDomain where Bound: Plottable {}
extension Array: ScaleDomain where Element: Plottable {}
public struct ScaleType: Hashable {
    let kind: Int
    public static var linear: ScaleType { .init(kind: 0) }
    public static var log: ScaleType { .init(kind: 1) }
    public static var squareRoot: ScaleType { .init(kind: 2) }
    public static var date: ScaleType { .init(kind: 3) }
    public static var category: ScaleType { .init(kind: 4) }
    public static func symmetricLog(slopeAtZero: Double = 1) -> ScaleType { .init(kind: 5) }
    public static func power(exponent: Double = 1) -> ScaleType { .init(kind: 6) }
}

/// what the views around a chart set: its axes and the ranges of its scales
struct _MWChartConfig {
    var xAxis: [_MWAxis]? = nil, yAxis: [_MWAxis]? = nil
    var xDomain: ClosedRange<Double>? = nil, yDomain: ClosedRange<Double>? = nil
}
private struct _MWChartConfigKey: EnvironmentKey { static var defaultValue: _MWChartConfig { _MWChartConfig() } }
extension EnvironmentValues {
    var _mwChart: _MWChartConfig { get { self[_MWChartConfigKey.self] } set { self[_MWChartConfigKey.self] = newValue } }
}
func _mwRange<D: ScaleDomain>(_ d: D) -> ClosedRange<Double>? {
    let m = Mirror(reflecting: d)
    if let lo = m.descendant("lowerBound").flatMap({ _MWPlot($0).number }), let hi = m.descendant("upperBound").flatMap({ _MWPlot($0).number }) { return lo...hi }
    return nil
}
extension View {
    public func chartXAxis<C: AxisContent>(@AxisContentBuilder content: () -> C) -> some View {
        var axes: [_MWAxis] = []
        (content() as? _MWAxisContent)?._mwAxes(&axes)
        return transformEnvironment(\._mwChart) { $0.xAxis = axes }
    }
    public func chartYAxis<C: AxisContent>(@AxisContentBuilder content: () -> C) -> some View {
        var axes: [_MWAxis] = []
        (content() as? _MWAxisContent)?._mwAxes(&axes)
        return transformEnvironment(\._mwChart) { $0.yAxis = axes }
    }
    public func chartXAxis(_ visibility: Visibility) -> some View { transformEnvironment(\._mwChart) { if visibility == .hidden { $0.xAxis = [] } } }
    public func chartYAxis(_ visibility: Visibility) -> some View { transformEnvironment(\._mwChart) { if visibility == .hidden { $0.yAxis = [] } } }
    public func chartXScale<D: ScaleDomain>(domain: D, type: ScaleType? = nil) -> some View {
        let r = _mwRange(domain)
        return transformEnvironment(\._mwChart) { $0.xDomain = r }
    }
    public func chartYScale<D: ScaleDomain>(domain: D, type: ScaleType? = nil) -> some View {
        let r = _mwRange(domain)
        return transformEnvironment(\._mwChart) { $0.yDomain = r }
    }
}

// MARK: - the chart

public struct Chart<Content: ChartContent>: View {
    let content: Content
    @Environment(\._mwChart) var config
    public init(@ChartContentBuilder content: () -> Content) { self.content = content() }
    public init<Data, C>(_ data: Data, @ChartContentBuilder content: @escaping (Data.Element) -> C) where Content == ForEach<Data, Data.Element.ID, C>, Data: RandomAccessCollection, C: ChartContent, Data.Element: Identifiable {
        self.content = ForEach(_mwData: data, id: { $0.id }, content: content)
    }
    public init<Data, ID, C>(_ data: Data, id: KeyPath<Data.Element, ID>, @ChartContentBuilder content: @escaping (Data.Element) -> C) where Content == ForEach<Data, ID, C>, Data: RandomAccessCollection, ID: Hashable, C: ChartContent {
        self.content = ForEach(_mwData: data, id: { $0[keyPath: id] }, content: content)
    }
    public var body: some View {
        var marks: [_MWMark] = []
        _mwCollect(content, &marks, _MWMarkStyle())
        let config = config
        return GeometryReader { g in _MWChartPlot(marks: marks, config: config, size: g.size).view }
    }
}

/// a chart laid out in a size: where each mark, line and label goes
struct _MWChartPlot {
    static let palette: [Color] = [.blue, .green, .orange, .purple, .red, .teal, .pink, .yellow]
    let marks: [_MWMark], config: _MWChartConfig, size: CGSize
    var view: some View {
        let categories = marks.compactMap { if case .category(let c) = $0.x { return c }; return nil }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        func xNumber(_ p: _MWPlot) -> Double { if case .category(let c) = p { return Double(categories.firstIndex(of: c) ?? 0) }; return p.number ?? 0 }
        let xs = marks.map { xNumber($0.x) }, ys = marks.compactMap { $0.y.number }
        let xr = config.xDomain ?? _mwPad(xs.min() ?? 0, xs.max() ?? 1, zero: false)
        let yr = config.yDomain ?? _mwPad(min(0, ys.min() ?? 0), ys.max() ?? 1, zero: true)
        let left: CGFloat = 44, bottom: CGFloat = 22, top: CGFloat = 6, right: CGFloat = 10
        let w = max(1, size.width - left - right), h = max(1, size.height - top - bottom)
        func px(_ v: Double) -> CGFloat { left + CGFloat((v - xr.lowerBound) / max(xr.upperBound - xr.lowerBound, 1e-9)) * w }
        func py(_ v: Double) -> CGFloat { top + h - CGFloat((v - yr.lowerBound) / max(yr.upperBound - yr.lowerBound, 1e-9)) * h }
        let isDate = marks.contains { if case .date = $0.x { return true }; return false }
        // the axes: the app's marks at its values, or a grid, ticks and labels at automatic ones
        func ticks(_ axis: _MWAxis?, _ r: ClosedRange<Double>, cats: [String]) -> [(Double, AxisValue)] {
            if let vs = axis?.values { return vs.enumerated().map { (xNumberOrNumber($0.element, cats), AxisValue(value: $0.element, index: $0.offset, count: vs.count)) } }
            if !cats.isEmpty { return cats.enumerated().map { (Double($0.offset), AxisValue(value: $0.element, index: $0.offset, count: cats.count)) } }
            let vs = _mwNiceTicks(r), dates = r == xr && isDate
            return vs.enumerated().map { ($0.element, AxisValue(value: dates ? Date(timeIntervalSinceReferenceDate: $0.element) as Any : $0.element, index: $0.offset, count: vs.count)) }
        }
        func xNumberOrNumber(_ v: Any, _ cats: [String]) -> Double { let p = _MWPlot(v); if case .category(let c) = p { return Double(cats.firstIndex(of: c) ?? 0) }; return p.number ?? 0 }
        func marksAt(_ axis: _MWAxis?, _ v: AxisValue) -> [_MWAxisMark] { axis.map { $0.marks(v) } ?? [.grid(nil), .tick(nil), .label(nil)] }
        func text(_ v: AxisValue, date: Bool) -> String {
            switch _MWPlot(v.value) {
            case .category(let c): return c
            case .date(let d):
                let f = DateFormatter(); f.dateFormat = "MMM d"; return f.string(from: Date(timeIntervalSinceReferenceDate: d))
            case .number(let d):
                return d == d.rounded() && abs(d) < 1e12 ? String(Int64(d)) : String(format: "%.2g", d)
            }
        }
        var grid = Path(), tickPath = Path()
        var labels: [(AnyView, CGPoint, Bool)] = []   // view, anchor point, on the x axis
        let xAxes: [_MWAxis?] = config.xAxis.map { $0.map { Optional($0) } } ?? [nil]
        let yAxes: [_MWAxis?] = config.yAxis.map { $0.map { Optional($0) } } ?? [nil]
        for axis in xAxes {
            for (v, av) in ticks(axis, xr, cats: categories) where v >= xr.lowerBound - 1e-9 && v <= xr.upperBound + 1e-9 {
                let x = px(v)
                for m in marksAt(axis, av) {
                    switch m {
                    case .grid: grid.move(to: CGPoint(x: x, y: top)); grid.addLine(to: CGPoint(x: x, y: top + h))
                    case .tick: tickPath.move(to: CGPoint(x: x, y: top + h)); tickPath.addLine(to: CGPoint(x: x, y: top + h + 4))
                    case .label(let custom): labels.append((custom ?? AnyView(Text(text(av, date: isDate))), CGPoint(x: x, y: top + h + 5), true))
                    }
                }
            }
        }
        for axis in yAxes {
            for (v, av) in ticks(axis, yr, cats: []) where v >= yr.lowerBound - 1e-9 && v <= yr.upperBound + 1e-9 {
                let y = py(v)
                for m in marksAt(axis, av) {
                    switch m {
                    case .grid: grid.move(to: CGPoint(x: left, y: y)); grid.addLine(to: CGPoint(x: left + w, y: y))
                    case .tick: tickPath.move(to: CGPoint(x: left - 4, y: y)); tickPath.addLine(to: CGPoint(x: left, y: y))
                    case .label(let custom): labels.append((custom ?? AnyView(Text(text(av, date: false))), CGPoint(x: left - 6, y: y), false))
                    }
                }
            }
        }
        // the lines, one per series, and the points
        var seriesOrder: [String] = []
        for m in marks where m.kind == .line { let s = m.series ?? ""; if !seriesOrder.contains(s) { seriesOrder.append(s) } }
        let lines: [(Path, Color, StrokeStyle)] = seriesOrder.enumerated().map { i, s in
            let ms = marks.filter { $0.kind == .line && ($0.series ?? "") == s }.sorted { xNumber($0.x) < xNumber($1.x) }
            var p = Path()
            p.addLines(ms.compactMap { m in m.y.number.map { CGPoint(x: px(xNumber(m.x)), y: py($0)) } })
            return (p, ms.first?.style.color ?? Self.palette[i % Self.palette.count], ms.first?.style.line ?? StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        let points: [(CGPoint, Color, CGFloat, BasicChartSymbolShape)] = marks.filter { $0.kind == .point || $0.style.symbol != nil }.compactMap { m in
            guard let y = m.y.number else { return nil }
            let d = sqrt(m.style.symbolSize ?? 30)
            return (CGPoint(x: px(xNumber(m.x)), y: py(y)), m.style.color ?? Self.palette[0], d, m.style.symbol ?? .circle)
        }
        return ZStack(alignment: .topLeading) {
            grid.stroke(Color.gray.opacity(0.3), lineWidth: 0.5)
            tickPath.stroke(Color.gray.opacity(0.6), lineWidth: 0.5)
            ForEach(lines.indices, id: \.self) { i in lines[i].0.stroke(lines[i].1, style: lines[i].2) }
            ForEach(points.indices, id: \.self) { i in
                points[i].3.fill(points[i].1).frame(width: points[i].2, height: points[i].2)
                    .offset(x: points[i].0.x - points[i].2 / 2, y: points[i].0.y - points[i].2 / 2)
            }
            ForEach(labels.indices, id: \.self) { i in
                let (v, p, onX) = labels[i]
                v.font(.caption).foregroundColor(.secondary).fixedSize()
                    .frame(width: onX ? 80 : 40, alignment: onX ? .center : .trailing)
                    .offset(x: onX ? p.x - 40 : p.x - 40, y: onX ? p.y : p.y - 7)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}
func _mwPad(_ lo: Double, _ hi: Double, zero: Bool) -> ClosedRange<Double> {
    if hi - lo < 1e-9 { return (lo - 1)...(hi + 1) }
    if zero { let t = _mwNiceTicks(lo...hi); return min(lo, t.first ?? lo)...max(hi, t.last ?? hi) }
    return lo...hi
}
/// about five round values covering a range
func _mwNiceTicks(_ r: ClosedRange<Double>) -> [Double] {
    let span = r.upperBound - r.lowerBound
    guard span > 0, span.isFinite else { return [r.lowerBound] }
    let raw = span / 5, mag = pow(10, floor(log10(raw)))
    let step = [1.0, 2, 2.5, 5, 10].map { $0 * mag }.first { $0 >= raw } ?? 10 * mag
    var v = ceil(r.lowerBound / step) * step, out: [Double] = []
    while v <= r.upperBound + step * 1e-6 && out.count < 7 { out.append(abs(v) < step * 1e-9 ? 0 : v); v += step }
    if out.count > 1, let lo = out.first, lo > r.lowerBound + step * 0.5 { out.insert(lo - step, at: 0) }
    return out
}
