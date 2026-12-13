// Toolbars: .toolbar { ToolbarItem / ToolbarItemGroup ... } (and a toolbar of plain views), with the declarations of
// Apple's SwiftUI. The items of every toolbar in a window's views are gathered into one bar the host draws above its
// content (scion's windows show no NSToolbar): navigation items on the leading side, principal and status ones in the
// middle, the others on the trailing side.
// ponytail: toolbar customization, visibility, backgrounds and roles are accepted and ignored.
import Foundation
import AppKit

public struct _ToolbarInputs {}
public struct _ToolbarOutputs {}
public struct _ToolbarItemList {}

public protocol ToolbarContent {
    associatedtype Body: ToolbarContent
    @ToolbarContentBuilder var body: Self.Body { get }
    static func _makeToolbar(content: _GraphValue<Self>, inputs: _ToolbarInputs) -> _ToolbarOutputs
    static func _makeContent(content: _GraphValue<Self>, inputs: _GraphInputs, resolved: inout _ToolbarItemList)
}
extension ToolbarContent {
    public static func _makeToolbar(content: _GraphValue<Self>, inputs: _ToolbarInputs) -> _ToolbarOutputs { _ToolbarOutputs() }
    public static func _makeContent(content: _GraphValue<Self>, inputs: _GraphInputs, resolved: inout _ToolbarItemList) {}
}
public protocol CustomizableToolbarContent: ToolbarContent where Self.Body: CustomizableToolbarContent {}
extension Never: ToolbarContent, CustomizableToolbarContent {}

public struct ToolbarItemPlacement {
    let kind: Int
    public static let automatic = ToolbarItemPlacement(kind: 0)
    public static let principal = ToolbarItemPlacement(kind: 1)
    public static let navigation = ToolbarItemPlacement(kind: 2)
    public static let primaryAction = ToolbarItemPlacement(kind: 3)
    public static let secondaryAction = ToolbarItemPlacement(kind: 4)
    public static let status = ToolbarItemPlacement(kind: 5)
    public static let confirmationAction = ToolbarItemPlacement(kind: 6)
    public static let cancellationAction = ToolbarItemPlacement(kind: 7)
    public static let destructiveAction = ToolbarItemPlacement(kind: 8)
    public static let keyboard = ToolbarItemPlacement(kind: 9)
    public static var topBarLeading: ToolbarItemPlacement { .navigation }
    public static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
    public static func accessoryBar<ID>(id: ID) -> ToolbarItemPlacement where ID: Hashable { .automatic }
}

public struct ToolbarItem<ID, Content>: ToolbarContent where Content: View {
    let itemID: ID
    let placement: ToolbarItemPlacement
    let content: Content
    public typealias Body = Never
    public var body: Never { return _primitive("ToolbarItem") }
}
extension ToolbarItem where ID == () {
    public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
        itemID = (); self.placement = placement; self.content = content()
    }
}
extension ToolbarItem: CustomizableToolbarContent where ID == String {
    @_alwaysEmitIntoClient public init(id: String, placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
        self.init(id: id, placement: placement, showsByDefault: true, content: content)
    }
    public init(id: String, placement: ToolbarItemPlacement = .automatic, showsByDefault: Bool, @ViewBuilder content: () -> Content) {
        itemID = id; self.placement = placement; self.content = content()
    }
}
extension ToolbarItem: Identifiable where ID: Hashable {
    public var id: ID { itemID }
}

public struct ToolbarItemGroup<Content>: ToolbarContent where Content: View {
    let placement: ToolbarItemPlacement
    let content: Content
    public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
        self.placement = placement; self.content = content()
    }
    public typealias Body = Never
    public var body: Never { return _primitive("ToolbarItemGroup") }
}
extension ToolbarItemGroup {
    public init<C, L>(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> C, @ViewBuilder label: () -> L)
        where Content == LabeledToolbarItemGroupContent<C, L>, C: View, L: View {
        self.placement = placement; self.content = LabeledToolbarItemGroupContent(content: content(), label: label())
    }
}
public struct LabeledToolbarItemGroupContent<Content, Label>: View where Content: View, Label: View {
    let content: Content
    let label: Label
    public var body: some View { content }
}

@usableFromInline internal struct TupleToolbarContent<T>: ToolbarContent, CustomizableToolbarContent {
    @usableFromInline internal var value: T
    @usableFromInline internal init(_ value: T) { self.value = value }
    @usableFromInline internal var body: Never { return _primitive("TupleToolbarContent") }
    @usableFromInline internal typealias Body = Never
}
extension Group: ToolbarContent where Content: ToolbarContent {
    public init(@ToolbarContentBuilder content: () -> Content) { self.content = content() }
    public var body: Never { return _primitive("Group") }
}
extension Group: CustomizableToolbarContent where Content: CustomizableToolbarContent {}
extension _ConditionalContent: ToolbarContent where TrueContent: ToolbarContent, FalseContent: ToolbarContent {
    public var body: Never { return _primitive("_ConditionalContent") }
}
extension _ConditionalContent: CustomizableToolbarContent where TrueContent: CustomizableToolbarContent, FalseContent: CustomizableToolbarContent {}
extension Optional: ToolbarContent where Wrapped: ToolbarContent {
    public var body: Never { return _primitive("Optional") }
}
extension Optional: CustomizableToolbarContent where Wrapped: CustomizableToolbarContent {}

@resultBuilder public struct ToolbarContentBuilder {
    @_alwaysEmitIntoClient public static func buildExpression<Content>(_ content: Content) -> Content where Content: ToolbarContent { content }
    public static func buildBlock<Content>(_ content: Content) -> some ToolbarContent where Content: ToolbarContent { content }
    @_alwaysEmitIntoClient public static func buildExpression<Content>(_ content: Content) -> Content where Content: CustomizableToolbarContent { content }
    public static func buildBlock<Content>(_ content: Content) -> some CustomizableToolbarContent where Content: CustomizableToolbarContent { content }
}
extension ToolbarContentBuilder {
    public static func buildIf<Content>(_ content: Content?) -> Content? where Content: ToolbarContent { content }
    public static func buildIf<Content>(_ content: Content?) -> Content? where Content: CustomizableToolbarContent { content }
    public static func buildEither<TrueContent, FalseContent>(first: TrueContent) -> _ConditionalContent<TrueContent, FalseContent> where TrueContent: ToolbarContent, FalseContent: ToolbarContent {
        _ConditionalContent(_mwStorage: .trueContent(first))
    }
    public static func buildEither<TrueContent, FalseContent>(first: TrueContent) -> _ConditionalContent<TrueContent, FalseContent> where TrueContent: CustomizableToolbarContent, FalseContent: CustomizableToolbarContent {
        _ConditionalContent(_mwStorage: .trueContent(first))
    }
    public static func buildEither<TrueContent, FalseContent>(second: FalseContent) -> _ConditionalContent<TrueContent, FalseContent> where TrueContent: ToolbarContent, FalseContent: ToolbarContent {
        _ConditionalContent(_mwStorage: .falseContent(second))
    }
    public static func buildEither<TrueContent, FalseContent>(second: FalseContent) -> _ConditionalContent<TrueContent, FalseContent> where TrueContent: CustomizableToolbarContent, FalseContent: CustomizableToolbarContent {
        _ConditionalContent(_mwStorage: .falseContent(second))
    }
    @_alwaysEmitIntoClient public static func buildLimitedAvailability<Content>(_ content: Content) -> some ToolbarContent where Content: ToolbarContent { content }
    @_alwaysEmitIntoClient public static func buildLimitedAvailability<Content>(_ content: Content) -> some CustomizableToolbarContent where Content: CustomizableToolbarContent { content }
}
extension ToolbarContentBuilder {
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1>(_ c0: C0, _ c1: C1) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent {
        TupleToolbarContent<(C0, C1)>((c0, c1))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1>(_ c0: C0, _ c1: C1) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1)>((c0, c1))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2>(_ c0: C0, _ c1: C1, _ c2: C2) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent {
        TupleToolbarContent<(C0, C1, C2)>((c0, c1, c2))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2>(_ c0: C0, _ c1: C1, _ c2: C2) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1, C2)>((c0, c1, c2))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3)>((c0, c1, c2, c3))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3)>((c0, c1, c2, c3))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4)>((c0, c1, c2, c3, c4))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4)>((c0, c1, c2, c3, c4))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5)>((c0, c1, c2, c3, c4, c5))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5)>((c0, c1, c2, c3, c4, c5))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5, C6>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent, C6: ToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5, C6)>((c0, c1, c2, c3, c4, c5, c6))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5, C6>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent, C6: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5, C6)>((c0, c1, c2, c3, c4, c5, c6))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5, C6, C7>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent, C6: ToolbarContent, C7: ToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5, C6, C7)>((c0, c1, c2, c3, c4, c5, c6, c7))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5, C6, C7>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent, C6: CustomizableToolbarContent, C7: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5, C6, C7)>((c0, c1, c2, c3, c4, c5, c6, c7))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5, C6, C7, C8>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent, C6: ToolbarContent, C7: ToolbarContent, C8: ToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5, C6, C7, C8)>((c0, c1, c2, c3, c4, c5, c6, c7, c8))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5, C6, C7, C8>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent, C6: CustomizableToolbarContent, C7: CustomizableToolbarContent, C8: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5, C6, C7, C8)>((c0, c1, c2, c3, c4, c5, c6, c7, c8))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5, C6, C7, C8, C9>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8, _ c9: C9) -> some ToolbarContent where C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent, C6: ToolbarContent, C7: ToolbarContent, C8: ToolbarContent, C9: ToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5, C6, C7, C8, C9)>((c0, c1, c2, c3, c4, c5, c6, c7, c8, c9))
    }
    @_alwaysEmitIntoClient public static func buildBlock<C0, C1, C2, C3, C4, C5, C6, C7, C8, C9>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8, _ c9: C9) -> some CustomizableToolbarContent where C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent, C6: CustomizableToolbarContent, C7: CustomizableToolbarContent, C8: CustomizableToolbarContent, C9: CustomizableToolbarContent {
        TupleToolbarContent<(C0, C1, C2, C3, C4, C5, C6, C7, C8, C9)>((c0, c1, c2, c3, c4, c5, c6, c7, c8, c9))
    }
}

public struct ToolbarPlacement {
    let kind: Int
    public static var automatic: ToolbarPlacement { ToolbarPlacement(kind: 0) }
    public static var windowToolbar: ToolbarPlacement { ToolbarPlacement(kind: 1) }
}
public struct ToolbarRole: Sendable {
    let kind: Int
    public static var automatic: ToolbarRole { ToolbarRole(kind: 0) }
    public static var navigationStack: ToolbarRole { ToolbarRole(kind: 1) }
    public static var browser: ToolbarRole { ToolbarRole(kind: 2) }
    public static var editor: ToolbarRole { ToolbarRole(kind: 3) }
}

extension View {
    public func toolbar<Content>(@ViewBuilder content: () -> Content) -> some View where Content: View {
        let v = content()
        return modifier(_MWToolbarModifier { c in [_MWToolbarItem(placement: 0, nodes: _mwResolve(v, c))] })
    }
    public func toolbar<Content>(@ToolbarContentBuilder content: () -> Content) -> some View where Content: ToolbarContent {
        let t = content()
        return modifier(_MWToolbarModifier { c in _mwToolbarItems(t, c) })
    }
    public func toolbar<Content>(id: String, @ToolbarContentBuilder content: () -> Content) -> some View where Content: CustomizableToolbarContent {
        let t = content()
        return modifier(_MWToolbarModifier { c in _mwToolbarItems(t, c) })
    }
    public func toolbar(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View { self }
    public func toolbarBackground(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View { self }
    public func toolbarRole(_ role: ToolbarRole) -> some View { self }
}

// MARK: - the engine

/// a toolbar item's views and where they go (ToolbarItemPlacement.kind)
struct _MWToolbarItem {
    let placement: Int
    let nodes: [_MWNode]
}
protocol _MWToolbarItems { func _mwItems(_ c: _MWContext) -> [_MWToolbarItem] }
/// the items of some toolbar content
func _mwToolbarItems<T: ToolbarContent>(_ t: T, _ c: _MWContext) -> [_MWToolbarItem] {
    if let r = t as? _MWToolbarItems { return r._mwItems(c) }
    if T.Body.self == Never.self { return [] }
    return _mwToolbarItems(t.body, c.child("b"))
}
func _mwToolbarItemsAny(_ x: Any, _ c: _MWContext) -> [_MWToolbarItem] {
    guard let t = x as? any ToolbarContent else { return [] }
    return _mwToolbarItems(t, c)
}
extension ToolbarItem: _MWToolbarItems {
    func _mwItems(_ c: _MWContext) -> [_MWToolbarItem] { [_MWToolbarItem(placement: placement.kind, nodes: _mwResolve(content, c))] }
}
extension ToolbarItemGroup: _MWToolbarItems {
    func _mwItems(_ c: _MWContext) -> [_MWToolbarItem] { [_MWToolbarItem(placement: placement.kind, nodes: _mwResolve(content, c))] }
}
extension TupleToolbarContent: _MWToolbarItems {
    func _mwItems(_ c: _MWContext) -> [_MWToolbarItem] {
        let m = Mirror(reflecting: value)
        guard m.displayStyle == .tuple else { return _mwToolbarItemsAny(value, c.child("0")) }
        return m.children.enumerated().flatMap { _mwToolbarItemsAny($1.value, c.child("\($0)")) }
    }
}
extension Group: _MWToolbarItems where Content: ToolbarContent {
    func _mwItems(_ c: _MWContext) -> [_MWToolbarItem] { _mwToolbarItems(content, c.child("g")) }
}
extension _ConditionalContent: _MWToolbarItems where TrueContent: ToolbarContent, FalseContent: ToolbarContent {
    func _mwItems(_ c: _MWContext) -> [_MWToolbarItem] {
        switch storage {
        case .trueContent(let t): return _mwToolbarItems(t, c.child("t"))
        case .falseContent(let f): return _mwToolbarItems(f, c.child("f"))
        }
    }
}
extension Optional: _MWToolbarItems where Wrapped: ToolbarContent {
    func _mwItems(_ c: _MWContext) -> [_MWToolbarItem] { map { _mwToolbarItems($0, c.child("s")) } ?? [] }
}

/// .toolbar: its items go on the node of the view, for the host to gather
struct _MWToolbarModifier: ViewModifier, _MWModifier {
    let items: (_MWContext) -> [_MWToolbarItem]
    typealias Body = Never
    func _mwModify(_ c: _MWContext, _ content: @escaping (_MWContext) -> [_MWNode]) -> [_MWNode] {
        let nodes = content(c)
        if let n = nodes.first { n.traits["toolbar"] = (n.traits["toolbar"] as? [_MWToolbarItem] ?? []) + items(c.child("toolbar")) }
        return nodes
    }
}

/// a resolved node as a view (to put nodes in a layout written as views)
struct _MWNodesView: View, _MWResolvable {
    let nodes: [_MWNode]
    typealias Body = Never
    var body: Never { return _primitive("_MWNodesView") }
    func _mwNodes(_ c: _MWContext) -> [_MWNode] { nodes }
}

/// the tree under the bar of the toolbars in it (if any)
func _mwWithToolbar(_ root: _MWNode, _ c: _MWContext) -> _MWNode {
    var items: [_MWToolbarItem] = []
    root.all { n in if let t = n.traits["toolbar"] as? [_MWToolbarItem] { items += t } }
    guard !items.isEmpty else { return root }
    func at(_ kinds: Set<Int>) -> [_MWNode] { items.filter { kinds.contains($0.placement) }.flatMap { $0.nodes } }
    let lead = at([2]), middle = at([1, 5]), trail = items.filter { ![1, 2, 5].contains($0.placement) }.flatMap { $0.nodes }
    let view = VStack(spacing: 0) {
        HStack(spacing: 8) {
            _MWNodesView(nodes: lead)
            Spacer(minLength: 8)
            _MWNodesView(nodes: middle)
            Spacer(minLength: 8)
            _MWNodesView(nodes: trail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        Divider()
        _MWNodesView(nodes: [root])
    }
    let nodes = _mwResolve(view, c.child("#toolbar"))
    return nodes.count == 1 ? nodes[0] : _MWStackNode(.vertical, spacing: 0, cross: .center, nodes)
}
