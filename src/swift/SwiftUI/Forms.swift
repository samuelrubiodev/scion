// Forms and the small APIs of macOS 12-14 that real apps use (Whisky 2.3.5): focus state, submit actions, search
// fields, text field styles, group boxes, symbol variants and rendering modes, content transitions, namespaces and
// matched geometry, safe area insets, the new onChange, and modifiers that only change behavior Scion does not have.
import Foundation
import AppKit
import Symbols

// MARK: - focus

/// ponytail: the value is kept, but focus does not follow it (no first responder is set from it, nor it from clicks)
@frozen @propertyWrapper public struct FocusState<Value>: DynamicProperty where Value: Hashable {
    @frozen @propertyWrapper public struct Binding {
        var _binding: SwiftUI.Binding<Value>
        public var wrappedValue: Value {
            get { _binding.wrappedValue }
            nonmutating set { _binding.wrappedValue = newValue }
        }
        public var projectedValue: FocusState<Value>.Binding { self }
    }
    internal var value: Value
    internal var location: AnyLocation<Value>?
    internal var resetValue: Value
    public var wrappedValue: Value {
        get { location?.get() ?? value }
        nonmutating set { location?.set(newValue, transaction: Transaction()) }
    }
    public var projectedValue: FocusState<Value>.Binding {
        let loc = location ?? _MWConstantLocation(value)
        return Binding(_binding: SwiftUI.Binding(transaction: Transaction(), location: loc, _value: loc.get()))
    }
    public init() where Value == Bool { value = false; resetValue = false; location = nil }
    public init<T>() where Value == T?, T: Hashable { value = nil; resetValue = nil; location = nil }
}
extension FocusState: _MWDynamic {
    mutating func _mwBind(_ c: _MWContext, key: String) {
        if let l = c.host.store[key] as? _MWStoredLocation<Value> { location = l; return }
        let l = _MWStoredLocation(value, host: c.host)
        c.host.store[key] = l
        location = l
    }
}
extension View {
    public func focused<Value>(_ binding: FocusState<Value>.Binding, equals value: Value) -> some View where Value: Hashable { self }
    public func focused(_ condition: FocusState<Bool>.Binding) -> some View { self }
}

// MARK: - submit

public struct SubmitTriggers: OptionSet, Sendable {
    public typealias RawValue = Int
    public let rawValue: SubmitTriggers.RawValue
    public init(rawValue: SubmitTriggers.RawValue) { self.rawValue = rawValue }
    public static let text = SubmitTriggers(rawValue: 1)
    public static let search = SubmitTriggers(rawValue: 2)
}
private struct _MWSubmitKey: EnvironmentKey { static var defaultValue: (() -> Void)? { nil } }
private struct _MWPlainFieldKey: EnvironmentKey { static var defaultValue: Bool { false } }
extension EnvironmentValues {
    /// what a text field runs when Return is pressed in it (onSubmit)
    var _mwOnSubmit: (() -> Void)? { get { self[_MWSubmitKey.self] } set { self[_MWSubmitKey.self] = newValue } }
    /// text fields without a bezel (PlainTextFieldStyle)
    var _mwPlainField: Bool { get { self[_MWPlainFieldKey.self] } set { self[_MWPlainFieldKey.self] = newValue } }
}
extension View {
    public func onSubmit(of triggers: SubmitTriggers = .text, _ action: @escaping (() -> Void)) -> some View {
        transformEnvironment(\._mwOnSubmit) { outer in
            guard triggers.contains(.text) else { return }
            let o = outer
            outer = { action(); o?() }
        }
    }
}

// MARK: - search fields

public struct SearchFieldPlacement: Sendable {
    let kind: Int
    public enum NavigationBarDrawerDisplayMode: Sendable { case automatic, always }
    public static let automatic = SearchFieldPlacement(kind: 0)
    public static let toolbar = SearchFieldPlacement(kind: 1)
    public static let sidebar = SearchFieldPlacement(kind: 2)
    public static let navigationBarDrawer = SearchFieldPlacement(kind: 3)
    public static func navigationBarDrawer(displayMode: SearchFieldPlacement.NavigationBarDrawerDisplayMode) -> SearchFieldPlacement { .navigationBarDrawer }
}
extension View {
    /// a search field above the view (ponytail: wherever the placement asks for it)
    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil) -> some View {
        VStack(spacing: 6) {
            TextField(text: text, label: Text("Search"), prompt: prompt?._mwPlain ?? "Search", onCommit: {}, secure: false).padding(.horizontal, 8)
            self
        }
    }
    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey) -> some View {
        searchable(text: text, placement: placement, prompt: Text(prompt))
    }
}

// MARK: - text field styles and formatters

public struct _TextFieldStyleLabel: View {
    public typealias Body = Never
    public var body: Never { _primitive("_TextFieldStyleLabel") }
}
public protocol TextFieldStyle {
    associatedtype _Body: View
    @ViewBuilder func _body(configuration: TextField<Self._Label>) -> Self._Body
    typealias _Label = _TextFieldStyleLabel
}
public struct DefaultTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<DefaultTextFieldStyle._Label>) -> DefaultTextFieldStyle._Body { _Body(field: configuration) }
    public struct _Body: View {
        let field: TextField<_TextFieldStyleLabel>
        public var body: some View { field }
    }
}
public struct PlainTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<PlainTextFieldStyle._Label>) -> some View { configuration }
}
public struct RoundedBorderTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<RoundedBorderTextFieldStyle._Label>) -> some View { configuration }
}
public struct SquareBorderTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<SquareBorderTextFieldStyle._Label>) -> some View { configuration }
}
extension TextFieldStyle where Self == DefaultTextFieldStyle {
    @_alwaysEmitIntoClient public static var automatic: DefaultTextFieldStyle { .init() }
}
extension TextFieldStyle where Self == PlainTextFieldStyle {
    @_alwaysEmitIntoClient public static var plain: PlainTextFieldStyle { .init() }
}
extension TextFieldStyle where Self == RoundedBorderTextFieldStyle {
    @_alwaysEmitIntoClient public static var roundedBorder: RoundedBorderTextFieldStyle { .init() }
}
extension TextFieldStyle where Self == SquareBorderTextFieldStyle {
    @_alwaysEmitIntoClient public static var squareBorder: SquareBorderTextFieldStyle { .init() }
}
extension View {
    public func textFieldStyle<S>(_ style: S) -> some View where S: TextFieldStyle { environment(\._mwPlainField, style is PlainTextFieldStyle) }
}
extension TextField where Label == Text {
    /// the value shown through the formatter, and parsed back by it as it is typed
    public init<V>(_ titleKey: LocalizedStringKey, value: Binding<V>, formatter: Formatter, onEditingChanged: @escaping (Bool) -> Void, onCommit: @escaping () -> Void) {
        self.init(text: _mwFormatted(value, formatter), label: Text(titleKey), prompt: Text(titleKey)._mwPlain, onCommit: onCommit, secure: false)
    }
    @_alwaysEmitIntoClient public init<V>(_ titleKey: LocalizedStringKey, value: Binding<V>, formatter: Formatter, onEditingChanged: @escaping (Bool) -> Void) {
        self.init(titleKey, value: value, formatter: formatter, onEditingChanged: onEditingChanged, onCommit: {})
    }
    @_disfavoredOverload public init<S, V>(_ title: S, value: Binding<V>, formatter: Formatter, onEditingChanged: @escaping (Bool) -> Void, onCommit: @escaping () -> Void) where S: StringProtocol {
        self.init(text: _mwFormatted(value, formatter), label: Text(title), prompt: String(title), onCommit: onCommit, secure: false)
    }
    @_disfavoredOverload @_alwaysEmitIntoClient public init<S, V>(_ title: S, value: Binding<V>, formatter: Formatter, onEditingChanged: @escaping (Bool) -> Void) where S: StringProtocol {
        self.init(title, value: value, formatter: formatter, onEditingChanged: onEditingChanged, onCommit: {})
    }
}
extension TextField where Label == Text {
    /// the value shown in the format style, and parsed back by it as it is typed
    public init<F>(_ titleKey: LocalizedStringKey, value: Binding<F.FormatInput>, format: F, prompt: Text? = nil) where F: ParseableFormatStyle, F.FormatOutput == String {
        self.init(text: _mwFormatted(value, format), label: Text(titleKey), prompt: prompt?._mwPlain ?? Text(titleKey)._mwPlain, onCommit: {}, secure: false)
    }
    @_disfavoredOverload public init<S, F>(_ title: S, value: Binding<F.FormatInput>, format: F, prompt: Text? = nil) where S: StringProtocol, F: ParseableFormatStyle, F.FormatOutput == String {
        self.init(text: _mwFormatted(value, format), label: Text(title), prompt: prompt?._mwPlain ?? String(title), onCommit: {}, secure: false)
    }
}
func _mwFormatted<F: ParseableFormatStyle>(_ value: Binding<F.FormatInput>, _ format: F) -> Binding<String> where F.FormatOutput == String {
    Binding(get: { format.format(value.wrappedValue) }, set: { s in if let v = try? format.parseStrategy.parse(s) { value.wrappedValue = v } })
}
func _mwFormatted<V>(_ value: Binding<V>, _ formatter: Formatter) -> Binding<String> {
    Binding(get: { formatter.string(for: value.wrappedValue) ?? "" }, set: { s in
        var o: AnyObject?
        if formatter.getObjectValue(&o, for: s, errorDescription: nil), let v = o as? V { value.wrappedValue = v }
    })
}

// MARK: - group boxes

public struct GroupBox<Label, Content>: View where Label: View, Content: View {
    let label: Label, content: Content
    @_alwaysEmitIntoClient public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(label: label(), content: content)
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            label.font(.headline)
            VStack(alignment: .leading, spacing: 6) { content }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
        }
    }
}
extension GroupBox {
    public init(label: Label, @ViewBuilder content: () -> Content) { self.label = label; self.content = content() }
}
extension GroupBox where Label == EmptyView {
    public init(@ViewBuilder content: () -> Content) { self.init(label: EmptyView(), content: content) }
}
extension GroupBox where Label == Text {
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.init(label: Text(titleKey), content: content) }
    @_disfavoredOverload public init<S>(_ title: S, @ViewBuilder content: () -> Content) where S: StringProtocol { self.init(label: Text(title), content: content) }
}

// MARK: - SF Symbols (ponytail: images are drawn the same whatever the variant or rendering mode)

public struct SymbolVariants: Hashable, Sendable {
    let bits: Int
    public static let none = SymbolVariants(bits: 0)
    public static let circle = SymbolVariants(bits: 1)
    public static let square = SymbolVariants(bits: 2)
    public static let rectangle = SymbolVariants(bits: 4)
    public static let fill = SymbolVariants(bits: 8)
    public static let slash = SymbolVariants(bits: 16)
    public var circle: SymbolVariants { SymbolVariants(bits: bits | 1) }
    public var square: SymbolVariants { SymbolVariants(bits: bits | 2) }
    public var rectangle: SymbolVariants { SymbolVariants(bits: bits | 4) }
    public var fill: SymbolVariants { SymbolVariants(bits: bits | 8) }
    public var slash: SymbolVariants { SymbolVariants(bits: bits | 16) }
    public func contains(_ other: SymbolVariants) -> Bool { bits & other.bits == other.bits }
}
public struct SymbolRenderingMode: Sendable {
    let kind: Int
    public static let monochrome = SymbolRenderingMode(kind: 0)
    public static let multicolor = SymbolRenderingMode(kind: 1)
    public static let hierarchical = SymbolRenderingMode(kind: 2)
    public static let palette = SymbolRenderingMode(kind: 3)
}
private struct _MWSymbolRenderingModeKey: EnvironmentKey { static var defaultValue: SymbolRenderingMode? { nil } }
extension EnvironmentValues {
    public var symbolRenderingMode: SymbolRenderingMode? {
        get { self[_MWSymbolRenderingModeKey.self] }
        set { self[_MWSymbolRenderingModeKey.self] = newValue }
    }
}
extension View {
    public func symbolVariant(_ variant: SymbolVariants) -> some View { self }
    @inlinable public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> some View { environment(\.symbolRenderingMode, mode) }
}
extension Image {
    public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> Image { self }
}

// MARK: - content transitions (ponytail: content changes are not animated)

public struct ContentTransition: Equatable, Sendable {
    let kind: Int
    public static let identity = ContentTransition(kind: 0)
    public static let opacity = ContentTransition(kind: 1)
    public static let interpolate = ContentTransition(kind: 2)
    public static func numericText(countsDown: Bool = false) -> ContentTransition { ContentTransition(kind: 3) }
    public static func numericText(value: Double) -> ContentTransition { ContentTransition(kind: 3) }
    public static func symbolEffect<T>(_ effect: T, options: SymbolEffectOptions = .default) -> ContentTransition where T: ContentTransitionSymbolEffect, T: SymbolEffect {
        ContentTransition(kind: 4)
    }
    public static var symbolEffect: ContentTransition { ContentTransition(kind: 4) }
}
private struct _MWContentTransitionKey: EnvironmentKey { static var defaultValue: ContentTransition { .identity } }
private struct _MWTintKey: EnvironmentKey { static var defaultValue: Color? { nil } }
extension EnvironmentValues {
    public var contentTransition: ContentTransition {
        get { self[_MWContentTransitionKey.self] }
        set { self[_MWContentTransitionKey.self] = newValue }
    }
    @usableFromInline internal var tintColor: Color? {
        get { self[_MWTintKey.self] }
        set { self[_MWTintKey.self] = newValue }
    }
}
extension View {
    @_alwaysEmitIntoClient public func contentTransition(_ transition: ContentTransition) -> some View { environment(\.contentTransition, transition) }
}

// MARK: - namespaces and matched geometry (ponytail: views are not animated between matched frames)

@frozen @propertyWrapper public struct Namespace: DynamicProperty {
    @usableFromInline internal var id: Int
    @inlinable public init() { id = 0 }
    public var wrappedValue: Namespace.ID { ID(id: id) }
    @frozen public struct ID: Hashable {
        internal var id: Int
    }
}
nonisolated(unsafe) var _mwNamespaces = 0
extension Namespace: _MWDynamic {
    mutating func _mwBind(_ c: _MWContext, key: String) {
        if let i = c.host.store[key] as? Int { id = i; return }
        _mwNamespaces += 1
        id = _mwNamespaces
        c.host.store[key] = id
    }
}
@frozen public struct MatchedGeometryProperties: OptionSet {
    public let rawValue: UInt32
    @inlinable public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let position = MatchedGeometryProperties(rawValue: 1)
    public static let size = MatchedGeometryProperties(rawValue: 2)
    public static let frame = MatchedGeometryProperties(rawValue: 3)
}
@frozen public struct _MatchedGeometryEffect<ID>: ViewModifier, _MWModifier where ID: Hashable {
    public var id: ID
    public var namespace: Namespace.ID
    public var args: (properties: MatchedGeometryProperties, anchor: UnitPoint, isSource: Bool)
    @inlinable public init(id: ID, namespace: Namespace.ID, properties: MatchedGeometryProperties, anchor: UnitPoint, isSource: Bool) {
        (self.id, self.namespace) = (id, namespace)
        args = (properties: properties, anchor: anchor, isSource: isSource)
    }
    public typealias Body = Never
    func _mwModify(_ c: _MWContext, _ content: @escaping (_MWContext) -> [_MWNode]) -> [_MWNode] { content(c) }
}
extension View {
    @inlinable public func matchedGeometryEffect<ID>(id: ID, in namespace: Namespace.ID, properties: MatchedGeometryProperties = .frame, anchor: UnitPoint = .center, isSource: Bool = true) -> some View where ID: Hashable {
        return modifier(_MatchedGeometryEffect(id: id, namespace: namespace, properties: properties, anchor: anchor, isSource: isSource))
    }
}

// MARK: - safe area insets: the content goes beside the view, on that edge

@frozen public struct _InsetViewModifier<Content>: ViewModifier, _MWModifier where Content: View {
    @usableFromInline internal var content: Content
    @usableFromInline internal var properties: (regions: SafeAreaRegions, spacing: CGFloat?, edge: Edge, alignmentKey: AlignmentKey)
    @inlinable internal init(content: Content, edge: Edge, regions: SafeAreaRegions, spacing: CGFloat?, alignmentKey: AlignmentKey) {
        self.content = content
        properties = (regions, spacing, edge, alignmentKey)
    }
    public typealias Body = Never
    func _mwModify(_ c: _MWContext, _ body: @escaping (_MWContext) -> [_MWNode]) -> [_MWNode] {
        let edge = properties.edge, inset = _mwResolve(content, c.child("inset")), main = body(c)
        let vertical = edge == .top || edge == .bottom
        let items = edge == .top || edge == .leading ? inset + main : main + inset
        return [_MWStackNode(vertical ? .vertical : .horizontal, spacing: properties.spacing ?? 0, cross: .center, items)]
    }
}
extension Edge {
    @_alwaysEmitIntoClient internal init(vertical edge: VerticalEdge) { self = Edge(rawValue: edge.rawValue << 1).unsafelyUnwrapped }
    @_alwaysEmitIntoClient internal init(horizontal edge: HorizontalEdge) { self = Edge(rawValue: 1 &+ (edge.rawValue << 1)).unsafelyUnwrapped }
}
extension View {
    @inlinable public func safeAreaInset<V>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View where V: View {
        modifier(_InsetViewModifier(content: content(), edge: Edge(vertical: edge), regions: .container, spacing: spacing, alignmentKey: alignment.key))
    }
    @inlinable public func safeAreaInset<V>(edge: HorizontalEdge, alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View where V: View {
        modifier(_InsetViewModifier(content: content(), edge: Edge(horizontal: edge), regions: .container, spacing: spacing, alignmentKey: alignment.key))
    }
}

// MARK: - selection, change and other view modifiers

@usableFromInline internal struct IsSelectionEnabledTraitKey: _ViewTraitKey {
    @usableFromInline internal static let defaultValue: Bool = true
}
extension View {
    @_alwaysEmitIntoClient public func selectionDisabled(_ isDisabled: Bool = true) -> some View { _trait(IsSelectionEnabledTraitKey.self, !isDisabled) }
    public func onChange<V>(of value: V, initial: Bool = false, _ action: @escaping (_ oldValue: V, _ newValue: V) -> Void) -> some View where V: Equatable {
        modifier(_MWChangeModifier(value: value, initial: initial, action: action))
    }
    public func onChange<V>(of value: V, initial: Bool = false, _ action: @escaping () -> Void) -> some View where V: Equatable {
        modifier(_MWChangeModifier(value: value, initial: initial) { _, _ in action() })
    }
    public func lineLimit(_ limit: Int, reservesSpace: Bool) -> some View { environment(\.lineLimit, limit) }
    // behavior Scion does not have yet
    public func contextMenu<MenuItems>(@ViewBuilder menuItems: () -> MenuItems) -> some View where MenuItems: View { self }
    public func scrollDisabled(_ disabled: Bool) -> some View { self }
    public func monospacedDigit() -> some View { self }
    public func alternatingRowBackgrounds(_ behavior: AlternatingRowBackgroundBehavior = .enabled) -> some View { self }
    public func interactiveDismissDisabled(_ isDisabled: Bool = true) -> some View { self }
    public func navigationBarBackButtonHidden(_ hidesBackButton: Bool = true) -> some View { self }
    public func onOpenURL(perform action: @escaping (URL) -> ()) -> some View { self }
    public func handlesExternalEvents(preferring: Set<String>, allowing: Set<String>) -> some View { self }
}
extension Scene {
    public func handlesExternalEvents(matching conditions: Set<String>) -> some Scene { self }
}
struct _MWChangeModifier<V: Equatable>: ViewModifier, _MWModifier {
    typealias Body = Never
    let value: V, initial: Bool, action: (V, V) -> Void
    func _mwModify(_ c: _MWContext, _ content: @escaping (_MWContext) -> [_MWNode]) -> [_MWNode] {
        let k = c.path + "#onChange", v = value, a = action
        if let old = c.host.store[k] as? V {
            if old != v { DispatchQueue.main.async { a(old, v) } }
        } else if initial { DispatchQueue.main.async { a(v, v) } }
        c.host.store[k] = v
        return content(c)
    }
}
public struct AlternatingRowBackgroundBehavior: Hashable, Sendable {
    let kind: Int
    public static let automatic = AlternatingRowBackgroundBehavior(kind: 0)
    public static let enabled = AlternatingRowBackgroundBehavior(kind: 1)
    public static let disabled = AlternatingRowBackgroundBehavior(kind: 2)
}
extension FormStyle where Self == GroupedFormStyle {
    public static var grouped: GroupedFormStyle { GroupedFormStyle() }
}
