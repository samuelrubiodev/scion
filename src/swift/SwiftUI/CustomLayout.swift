// The Layout protocol (macOS 13): an app's own layouts, HStackLayout / VStackLayout / ZStackLayout, AnyLayout and
// layoutValue(key:value:), with the declarations of Apple's SwiftUI. A layout applied to views (`MyLayout { ... }`)
// becomes a node that asks the layout for its size and lets it place the subviews (_MWLayoutNode); the stack layouts
// become the engine's own stacks.
// ponytail: a subview's dimensions have no explicit alignment guides; GridLayout is not a Layout yet.
import Foundation
import AppKit

// MARK: - the protocol

public struct LayoutProperties: Sendable {
    public init() {}
    public var stackOrientation: Axis?
}

/// the room a view wants around it (the same on all sides for every view here: 8 points, none for spacers)
public struct ViewSpacing: Sendable {
    var top: CGFloat = 8, leading: CGFloat = 8, bottom: CGFloat = 8, trailing: CGFloat = 8
    public static let zero = ViewSpacing(top: 0, leading: 0, bottom: 0, trailing: 0)
    public init() {}
    init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {
        self.top = top; self.leading = leading; self.bottom = bottom; self.trailing = trailing
    }
    public mutating func formUnion(_ other: ViewSpacing, edges: Edge.Set = .all) {
        if edges.contains(.top) { top = max(top, other.top) }
        if edges.contains(.leading) { leading = max(leading, other.leading) }
        if edges.contains(.bottom) { bottom = max(bottom, other.bottom) }
        if edges.contains(.trailing) { trailing = max(trailing, other.trailing) }
    }
    public func union(_ other: ViewSpacing, edges: Edge.Set = .all) -> ViewSpacing { var s = self; s.formUnion(other, edges: edges); return s }
    public func distance(to next: ViewSpacing, along axis: Axis) -> CGFloat {
        axis == .horizontal ? max(trailing, next.leading) : max(bottom, next.top)
    }
}

public protocol Layout: Animatable {
    static var layoutProperties: LayoutProperties { get }
    associatedtype Cache = Void
    typealias Subviews = LayoutSubviews
    func makeCache(subviews: Self.Subviews) -> Self.Cache
    func updateCache(_ cache: inout Self.Cache, subviews: Self.Subviews)
    func spacing(subviews: Self.Subviews, cache: inout Self.Cache) -> ViewSpacing
    func sizeThatFits(proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache) -> CGSize
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache)
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache) -> CGFloat?
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache) -> CGFloat?
    static func _makeLayoutView(root: _GraphValue<Self>, inputs: _ViewInputs, body: (_Graph, _ViewInputs) -> _ViewListOutputs) -> _ViewOutputs
}
extension Layout {
    public static func _makeLayoutView(root: _GraphValue<Self>, inputs: _ViewInputs, body: (_Graph, _ViewInputs) -> _ViewListOutputs) -> _ViewOutputs { _ViewOutputs() }
    public static var layoutProperties: LayoutProperties { LayoutProperties() }
    public func updateCache(_ cache: inout Self.Cache, subviews: Self.Subviews) { cache = makeCache(subviews: subviews) }
    public func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache) -> CGFloat? { nil }
    public func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache) -> CGFloat? { nil }
    /// the union of the subviews' spacing (the edges along the layout's orientation from its first and last subview)
    public func spacing(subviews: Self.Subviews, cache: inout Self.Cache) -> ViewSpacing {
        var s = ViewSpacing.zero
        for v in subviews { s.formUnion(v.spacing) }
        return s
    }
}
extension Layout where Self.Cache == () {
    public func makeCache(subviews: Self.Subviews) -> Self.Cache { () }
}
extension Layout {
    @_alwaysEmitIntoClient @_disfavoredOverload public func callAsFunction<V>(@ViewBuilder _ content: () -> V) -> some View where V: View {
        return _VariadicView.Tree(root: _LayoutRoot(self), content: content())
    }
}
@frozen public struct _LayoutRoot<L>: _VariadicView_UnaryViewRoot where L: Layout {
    @usableFromInline internal var layout: L
    @inlinable internal init(_ layout: L) { self.layout = layout }
    public typealias Body = Never
}

// MARK: - subviews

public struct LayoutSubview: Equatable {
    let node: _MWNode
    init(_ n: _MWNode) { node = n }
    /// the node carrying the view's traits: the subview's node or the one view it wraps
    private func trait(_ key: String) -> Any? {
        var m: _MWNode? = node
        while let x = m { if let v = x.traits[key] { return v }; m = x.children.count == 1 ? x.children[0] : nil }
        return nil
    }
    public func _trait<K>(key: K.Type) -> K.Value where K: _ViewTraitKey {
        trait(String(describing: K.self)) as? K.Value ?? K.defaultValue
    }
    public subscript<K>(key: K.Type) -> K.Value where K: LayoutValueKey { _trait(key: _LayoutTrait<K>.self) }
    public var priority: Double {
        var m: _MWNode? = node, p = 0.0
        while let x = m { p = max(p, x.priority); m = x.children.count == 1 ? x.children[0] : nil }
        return p
    }
    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { node.size(_MWProposal(proposal)) }
    public func dimensions(in proposal: ProposedViewSize) -> ViewDimensions { ViewDimensions(size: sizeThatFits(proposal)) }
    public var spacing: ViewSpacing { node.isSpacer ? .zero : ViewSpacing() }
    public func place(at position: CGPoint, anchor: UnitPoint = .topLeading, proposal: ProposedViewSize) {
        let s = sizeThatFits(proposal)
        let w = s.width.isFinite ? s.width : 0, h = s.height.isFinite ? s.height : 0
        node.place(CGRect(x: position.x - anchor.x * w, y: position.y - anchor.y * h, width: w, height: h))
    }
    public static func == (a: LayoutSubview, b: LayoutSubview) -> Bool { a.node === b.node }
}

public struct LayoutSubviews: Equatable, RandomAccessCollection, @unchecked Sendable {
    public typealias SubSequence = LayoutSubviews
    public typealias Element = LayoutSubview
    public typealias Index = Int
    public typealias Indices = Range<Int>
    public typealias Iterator = IndexingIterator<LayoutSubviews>
    let items: [LayoutSubview]
    let start: Int
    init(_ items: [LayoutSubview], start: Int = 0) { self.items = items; self.start = start }
    public var layoutDirection: LayoutDirection = .leftToRight
    public var startIndex: Int { start }
    public var endIndex: Int { start + items.count }
    public subscript(index: Int) -> LayoutSubview { items[index - start] }
    public subscript(bounds: Range<Int>) -> LayoutSubviews {
        LayoutSubviews(Array(items[(bounds.lowerBound - start)..<(bounds.upperBound - start)]), start: bounds.lowerBound)
    }
    public subscript<S>(indices: S) -> LayoutSubviews where S: Sequence, S.Element == Int {
        LayoutSubviews(indices.map { self[$0] })
    }
    public static func == (lhs: LayoutSubviews, rhs: LayoutSubviews) -> Bool { lhs.start == rhs.start && lhs.items == rhs.items }
    var nodes: [_MWNode] { items.map { $0.node } }
}

public protocol LayoutValueKey {
    associatedtype Value
    static var defaultValue: Self.Value { get }
}
public struct _LayoutTrait<K>: _ViewTraitKey where K: LayoutValueKey {
    public static var defaultValue: K.Value { K.defaultValue }
    public typealias Value = K.Value
}
extension View {
    @inlinable public func layoutValue<K>(key: K.Type, value: K.Value) -> some View where K: LayoutValueKey {
        return _trait(_LayoutTrait<K>.self, value)
    }
}

extension _MWProposal {
    init(_ p: ProposedViewSize) { self.init(width: p.width, height: p.height) }
}

// MARK: - the engine

/// an app's layout over its subviews
final class _MWLayoutNode<L: Layout>: _MWNode {
    let layout: L
    private var cache: L.Cache?
    init(_ layout: L, _ nodes: [_MWNode]) { self.layout = layout; super.init(nodes) }
    private var subviews: LayoutSubviews { LayoutSubviews(children.filter { !$0.isHidden }.map(LayoutSubview.init)) }
    private func withCache<R>(_ s: LayoutSubviews, _ f: (inout L.Cache) -> R) -> R {
        var c: L.Cache
        if let old = cache { c = old; layout.updateCache(&c, subviews: s) } else { c = layout.makeCache(subviews: s) }
        let r = f(&c)
        cache = c
        return r
    }
    override func size(_ p: _MWProposal) -> CGSize {
        let s = subviews
        return withCache(s) { layout.sizeThatFits(proposal: ProposedViewSize(width: p.width, height: p.height), subviews: s, cache: &$0) }
    }
    override func place(_ r: CGRect) {
        frame = r
        let s = subviews
        for n in s.nodes { n.frame = .null }
        withCache(s) { layout.placeSubviews(in: r, proposal: ProposedViewSize(r.size), subviews: s, cache: &$0) }
        // (a subview the layout did not place goes in the middle, at its ideal size)
        for n in s.nodes where n.frame.isNull { n.place(_mwAlign(n.size(.ideal), in: r, .center)) }
    }
}

/// a layout's node over `nodes`: the engine's own for the stack layouts
func _mwLayoutNode<L: Layout>(_ l: L, _ nodes: [_MWNode]) -> _MWNode {
    if let n = (l as? _MWNativeLayout)?._mwNode(nodes) { return n }
    return _MWLayoutNode(l, nodes)
}
protocol _MWNativeLayout { func _mwNode(_ nodes: [_MWNode]) -> _MWNode }

/// the root of a variadic view (Layout.callAsFunction, `_VariadicView.Tree(HStackLayout()) { ... }`): its node
protocol _MWTreeRoot { func _mwNodes(_ nodes: [_MWNode]) -> [_MWNode] }
extension _LayoutRoot: _MWTreeRoot {
    func _mwNodes(_ nodes: [_MWNode]) -> [_MWNode] { [_mwLayoutNode(layout, nodes)] }
}
extension _HStackLayout: _MWTreeRoot, _MWNativeLayout {
    func _mwNodes(_ nodes: [_MWNode]) -> [_MWNode] { [_mwNode(nodes)] }
    func _mwNode(_ nodes: [_MWNode]) -> _MWNode { _MWStackNode(.horizontal, spacing: spacing, cross: Alignment(horizontal: .center, vertical: alignment), nodes) }
}
extension _VStackLayout: _MWTreeRoot, _MWNativeLayout {
    func _mwNodes(_ nodes: [_MWNode]) -> [_MWNode] { [_mwNode(nodes)] }
    func _mwNode(_ nodes: [_MWNode]) -> _MWNode { _MWStackNode(.vertical, spacing: spacing, cross: Alignment(horizontal: alignment, vertical: .center), nodes) }
}
extension _ZStackLayout: _MWTreeRoot, _MWNativeLayout {
    func _mwNodes(_ nodes: [_MWNode]) -> [_MWNode] { [_mwNode(nodes)] }
    func _mwNode(_ nodes: [_MWNode]) -> _MWNode { _MWZStackNode(alignment, nodes) }
}
extension _VariadicView.Tree: View where Root: _VariadicView_ViewRoot, Content: View {
    public typealias Body = Never
    public var body: Never { _primitive("_VariadicView.Tree") }
}
extension _VariadicView.Tree: _MWResolvable where Root: _VariadicView_ViewRoot, Content: View {
    func _mwNodes(_ c: _MWContext) -> [_MWNode] {
        let nodes = _mwResolve(content, c.child("t"))
        return (root as? _MWTreeRoot)?._mwNodes(nodes) ?? [_MWZStackNode(.center, nodes)]
    }
}

// MARK: - stack layouts

public struct _StackLayoutCache {}

/// Layout's methods for the stack layouts: those of the engine's stack over the subviews
extension _MWNativeLayout {
    func _mwFit(_ p: ProposedViewSize, _ s: LayoutSubviews) -> CGSize { _mwNode(s.nodes).size(_MWProposal(p)) }
    func _mwPlace(_ r: CGRect, _ s: LayoutSubviews) { _mwNode(s.nodes).place(r) }
}

extension _HStackLayout: Layout {
    public typealias Cache = _StackLayoutCache
    public typealias AnimatableData = EmptyAnimatableData
    public static var layoutProperties: LayoutProperties { var p = LayoutProperties(); p.stackOrientation = .horizontal; return p }
    public func makeCache(subviews: Subviews) -> Cache { Cache() }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize { _mwFit(proposal, subviews) }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) { _mwPlace(bounds, subviews) }
}
extension _VStackLayout: Layout {
    public typealias Cache = _StackLayoutCache
    public typealias AnimatableData = EmptyAnimatableData
    public static var layoutProperties: LayoutProperties { var p = LayoutProperties(); p.stackOrientation = .vertical; return p }
    public func makeCache(subviews: Subviews) -> Cache { Cache() }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize { _mwFit(proposal, subviews) }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) { _mwPlace(bounds, subviews) }
}
extension _ZStackLayout: Layout {
    public typealias Cache = Void
    public typealias AnimatableData = EmptyAnimatableData
    public static var layoutProperties: LayoutProperties { LayoutProperties() }
    public func spacing(subviews: Subviews, cache: inout Void) -> ViewSpacing {
        var s = ViewSpacing.zero
        for v in subviews { s.formUnion(v.spacing) }
        return s
    }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize { _mwFit(proposal, subviews) }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) { _mwPlace(bounds, subviews) }
}

@frozen public struct HStackLayout: Layout {
    public var alignment: VerticalAlignment
    public var spacing: CGFloat?
    @inlinable public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) { self.alignment = alignment; self.spacing = spacing }
    public typealias AnimatableData = EmptyAnimatableData
    public typealias Cache = _HStackLayout.Cache
}
@frozen public struct VStackLayout: Layout {
    public var alignment: HorizontalAlignment
    public var spacing: CGFloat?
    @inlinable public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) { self.alignment = alignment; self.spacing = spacing }
    public typealias AnimatableData = EmptyAnimatableData
    public typealias Cache = _VStackLayout.Cache
}
@frozen public struct ZStackLayout: Layout {
    public var alignment: Alignment
    @inlinable public init(alignment: Alignment = .center) { self.alignment = alignment }
    public typealias AnimatableData = EmptyAnimatableData
    public typealias Cache = Void
}
extension HStackLayout: _MWNativeLayout {
    func _mwNode(_ nodes: [_MWNode]) -> _MWNode { _HStackLayout(alignment: alignment, spacing: spacing)._mwNode(nodes) }
    public static var layoutProperties: LayoutProperties { _HStackLayout.layoutProperties }
    public func makeCache(subviews: Subviews) -> Cache { Cache() }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize { _mwFit(proposal, subviews) }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) { _mwPlace(bounds, subviews) }
}
extension VStackLayout: _MWNativeLayout {
    func _mwNode(_ nodes: [_MWNode]) -> _MWNode { _VStackLayout(alignment: alignment, spacing: spacing)._mwNode(nodes) }
    public static var layoutProperties: LayoutProperties { _VStackLayout.layoutProperties }
    public func makeCache(subviews: Subviews) -> Cache { Cache() }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize { _mwFit(proposal, subviews) }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) { _mwPlace(bounds, subviews) }
}
extension ZStackLayout: _MWNativeLayout {
    func _mwNode(_ nodes: [_MWNode]) -> _MWNode { _ZStackLayout(alignment: alignment)._mwNode(nodes) }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize { _mwFit(proposal, subviews) }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) { _mwPlace(bounds, subviews) }
}

// MARK: - AnyLayout

/// a layout of any type (to switch layouts and keep the subviews)
@frozen public struct AnyLayout: Layout {
    internal var storage: AnyLayoutBox
    public init<L>(_ layout: L) where L: Layout { storage = _MWAnyLayoutBox(layout) }
    public struct Cache { var value: Any? }
    public typealias AnimatableData = _AnyAnimatableData
    public func makeCache(subviews: Subviews) -> Cache { Cache(value: storage.makeCache(subviews)) }
    public func updateCache(_ cache: inout Cache, subviews: Subviews) { cache.value = storage.makeCache(subviews) }
    public func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing { storage.spacing(subviews, &cache.value) }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize { storage.size(proposal, subviews, &cache.value) }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) { storage.place(bounds, proposal, subviews, &cache.value) }
    public func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
    public func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
    public var animatableData: AnimatableData { get { .zero } set {} }
}
extension AnyLayout: _MWNativeLayout {
    func _mwNode(_ nodes: [_MWNode]) -> _MWNode { storage.node(nodes) }
}
@usableFromInline internal class AnyLayoutBox {
    func makeCache(_ s: LayoutSubviews) -> Any? { nil }
    func spacing(_ s: LayoutSubviews, _ c: inout Any?) -> ViewSpacing { ViewSpacing() }
    func size(_ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any?) -> CGSize { .zero }
    func place(_ r: CGRect, _ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any?) {}
    func node(_ nodes: [_MWNode]) -> _MWNode { _MWNode(nodes) }
}
final class _MWAnyLayoutBox<L: Layout>: AnyLayoutBox {
    let layout: L
    init(_ l: L) { layout = l }
    private func with<R>(_ s: LayoutSubviews, _ c: inout Any?, _ f: (inout L.Cache) -> R) -> R {
        var lc = c as? L.Cache ?? layout.makeCache(subviews: s)
        let r = f(&lc)
        c = lc
        return r
    }
    override func makeCache(_ s: LayoutSubviews) -> Any? { layout.makeCache(subviews: s) }
    override func spacing(_ s: LayoutSubviews, _ c: inout Any?) -> ViewSpacing { with(s, &c) { layout.spacing(subviews: s, cache: &$0) } }
    override func size(_ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any?) -> CGSize { with(s, &c) { layout.sizeThatFits(proposal: p, subviews: s, cache: &$0) } }
    override func place(_ r: CGRect, _ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any?) { with(s, &c) { layout.placeSubviews(in: r, proposal: p, subviews: s, cache: &$0) } }
    override func node(_ nodes: [_MWNode]) -> _MWNode { _mwLayoutNode(layout, nodes) }
}

/// AnyLayout's animatable data (ponytail: nothing in it animates)
@usableFromInline internal class _AnyAnimatableDataVTable {}
@frozen public struct _AnyAnimatableData: VectorArithmetic {
    internal var vtable: _AnyAnimatableDataVTable.Type
    internal var value: Any
    public static var zero: _AnyAnimatableData { _AnyAnimatableData(vtable: _AnyAnimatableDataVTable.self, value: ()) }
    public static func == (lhs: _AnyAnimatableData, rhs: _AnyAnimatableData) -> Bool { true }
    public static func += (lhs: inout _AnyAnimatableData, rhs: _AnyAnimatableData) {}
    public static func -= (lhs: inout _AnyAnimatableData, rhs: _AnyAnimatableData) {}
    @_transparent public static func + (lhs: _AnyAnimatableData, rhs: _AnyAnimatableData) -> _AnyAnimatableData { var ret = lhs; ret += rhs; return ret }
    @_transparent public static func - (lhs: _AnyAnimatableData, rhs: _AnyAnimatableData) -> _AnyAnimatableData { var ret = lhs; ret -= rhs; return ret }
    public mutating func scale(by rhs: Double) {}
    public var magnitudeSquared: Double { 0 }
}
