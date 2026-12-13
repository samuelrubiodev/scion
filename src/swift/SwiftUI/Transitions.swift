// The Transition protocol (macOS 14) and CustomAnimation, with the declarations of Apple's SwiftUI. A view with
// .transition(some Transition) shows the transition's body at the identity phase; when it appears or goes away the
// animator resolves the body at willAppear / didDisappear too (the same paths, so the same node ids) and animates
// between the two trees (Animation.swift).
// ponytail: blurReplace fades and scales (no blur); a CustomAnimation's state is shared by the animations made from
// one Animation value.
import Foundation
import AppKit

// MARK: - transitions

public enum TransitionPhase: Hashable, Sendable {
    case willAppear, identity, didDisappear
    public var isIdentity: Bool { self == .identity }
    public var value: Double {
        switch self { case .willAppear: return -1; case .identity: return 0; case .didDisappear: return 1 }
    }
}
public struct TransitionProperties: Sendable {
    public init(hasMotion: Bool = true) { self.hasMotion = hasMotion }
    public var hasMotion: Bool
}
public struct _Transition_ContentTransition {}

public protocol Transition {
    associatedtype Body: View
    @ViewBuilder func body(content: Self.Content, phase: TransitionPhase) -> Self.Body
    static var properties: TransitionProperties { get }
    typealias Content = PlaceholderContentView<Self>
    func _makeContentTransition(transition: inout _Transition_ContentTransition)
}
extension Transition {
    public static var properties: TransitionProperties { TransitionProperties() }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    public func apply<V>(content: V, phase: TransitionPhase) -> some View where V: View {
        body(content: PlaceholderContentView(content: content), phase: phase)
    }
    public func combined<T>(with other: T) -> some Transition where T: Transition { _MWCombinedTransition(first: self, second: other) }
    public func animation(_ animation: Animation?) -> some Transition { self }   // ponytail: the update's animation
}
struct _MWCombinedTransition<A: Transition, B: Transition>: Transition {
    let first: A, second: B
    func body(content: Content, phase: TransitionPhase) -> some View {
        second.apply(content: first.apply(content: content, phase: phase), phase: phase)
    }
}

/// a view moved by its own size towards an edge (`amount` 1: all the way)
struct _MWMoveEffect: ViewModifier, _MWModifier {
    let edge: Edge, amount: CGFloat
    typealias Body = Never
    func _mwModify(_ c: _MWContext, _ content: @escaping (_MWContext) -> [_MWNode]) -> [_MWNode] {
        content(c).map { _MWMoveNode($0, edge, amount) }
    }
}
final class _MWMoveNode: _MWNode {
    let edge: Edge, amount: CGFloat
    init(_ n: _MWNode, _ edge: Edge, _ amount: CGFloat) { self.edge = edge; self.amount = amount; super.init([n]) }
    override func size(_ p: _MWProposal) -> CGSize { children[0].size(p) }
    override func place(_ r: CGRect) {
        frame = r
        let d: CGSize
        switch edge {
        case .leading: d = CGSize(width: -r.width * amount, height: 0)
        case .trailing: d = CGSize(width: r.width * amount, height: 0)
        case .top: d = CGSize(width: 0, height: -r.height * amount)
        case .bottom: d = CGSize(width: 0, height: r.height * amount)
        }
        children[0].place(r.offsetBy(dx: d.width, dy: d.height))
    }
}

public struct IdentityTransition: Transition {
    public init() {}
    public func body(content: Content, phase: TransitionPhase) -> Content { content }
    public static let properties = TransitionProperties(hasMotion: false)
    public typealias Body = Content
}
public struct OpacityTransition: Transition {
    public init() {}
    public func body(content: Content, phase: TransitionPhase) -> some View { content.opacity(phase.isIdentity ? 1 : 0) }
    public static let properties = TransitionProperties(hasMotion: false)
}
public struct MoveTransition: Transition {
    public var edge: Edge
    public init(edge: Edge) { self.edge = edge }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(_MWMoveEffect(edge: edge, amount: phase.isIdentity ? 0 : 1))
    }
}
public struct OffsetTransition: Transition {
    public var offset: CGSize
    public init(_ offset: CGSize) { self.offset = offset }
    public func body(content: Content, phase: TransitionPhase) -> some View { content.offset(phase.isIdentity ? .zero : offset) }
}
public struct PushTransition: Transition {
    public var edge: Edge
    public init(edge: Edge) { self.edge = edge }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        let opposite: [Edge: Edge] = [.top: .bottom, .bottom: .top, .leading: .trailing, .trailing: .leading]
        return content
            .modifier(_MWMoveEffect(edge: phase == .didDisappear ? opposite[edge] ?? edge : edge, amount: phase.isIdentity ? 0 : 1))
            .opacity(phase.isIdentity ? 1 : 0)
    }
}
public struct ScaleTransition: Transition {
    public var scale: Double
    public var anchor: UnitPoint
    public init(_ scale: Double, anchor: UnitPoint = .center) { self.scale = scale; self.anchor = anchor }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.scaleEffect(phase.isIdentity ? 1 : CGFloat(scale), anchor: anchor)
    }
}
public struct SlideTransition: Transition {
    public init() {}
    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(_MWMoveEffect(edge: phase == .didDisappear ? .trailing : .leading, amount: phase.isIdentity ? 0 : 1))
    }
}
public struct BlurReplaceTransition: Transition {
    public struct Configuration: Equatable {
        let up: Bool
        public static let downUp = Configuration(up: false)
        public static let upUp = Configuration(up: true)
        public static func == (a: Configuration, b: Configuration) -> Bool { a.up == b.up }
    }
    public var configuration: Configuration
    public init(configuration: Configuration) { self.configuration = configuration }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.scaleEffect(phase.isIdentity ? 1 : 0.8).opacity(phase.isIdentity ? 1 : 0)
    }
}
public struct AsymmetricTransition<Insertion, Removal>: Transition where Insertion: Transition, Removal: Transition {
    public var insertion: Insertion
    public var removal: Removal
    public init(insertion: Insertion, removal: Removal) { self.insertion = insertion; self.removal = removal }
    public static var properties: TransitionProperties {
        TransitionProperties(hasMotion: Insertion.properties.hasMotion || Removal.properties.hasMotion)
    }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        // (both at identity, so the trees match; each one only at its own phase)
        removal.apply(content: insertion.apply(content: content, phase: phase == .willAppear ? phase : .identity),
                      phase: phase == .didDisappear ? phase : .identity)
    }
}

extension Transition where Self == IdentityTransition {
    @_alwaysEmitIntoClient public static var identity: IdentityTransition { Self() }
}
extension Transition where Self == OpacityTransition {
    @_alwaysEmitIntoClient public static var opacity: OpacityTransition { Self() }
}
extension Transition where Self == MoveTransition {
    @_alwaysEmitIntoClient public static func move(edge: Edge) -> Self { Self(edge: edge) }
}
extension Transition where Self == OffsetTransition {
    @_alwaysEmitIntoClient public static func offset(_ offset: CGSize) -> Self { Self(offset) }
    @_alwaysEmitIntoClient public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> Self { offset(CGSize(width: x, height: y)) }
}
extension Transition where Self == PushTransition {
    @_alwaysEmitIntoClient public static func push(from edge: Edge) -> Self { Self(edge: edge) }
}
extension Transition where Self == ScaleTransition {
    @_alwaysEmitIntoClient public static var scale: ScaleTransition { Self(1e-5) }
    @_alwaysEmitIntoClient public static func scale(_ scale: Double, anchor: UnitPoint = .center) -> Self { Self(scale, anchor: anchor) }
}
extension Transition where Self == SlideTransition {
    @_alwaysEmitIntoClient public static var slide: SlideTransition { Self() }
}
extension Transition where Self == BlurReplaceTransition {
    @_alwaysEmitIntoClient public static func blurReplace(_ config: BlurReplaceTransition.Configuration = .downUp) -> Self {
        return Self(configuration: config)
    }
    @_alwaysEmitIntoClient public static var blurReplace: BlurReplaceTransition { blurReplace(.downUp) }
}

extension AnyTransition {
    /// a Transition as an AnyTransition: the effects of the built-in ones (a view's .transition(some Transition)
    /// resolves the body itself); ponytail: another one fades
    public init<T>(_ transition: T) where T: Transition {
        let x: Any = transition
        if x is IdentityTransition { self = .identity }
        else if let m = x as? MoveTransition { self = .move(edge: m.edge) }
        else if let o = x as? OffsetTransition { self = .offset(o.offset) }
        else if let p = x as? PushTransition { self = .push(from: p.edge) }
        else if let s = x as? ScaleTransition { self = .scale(scale: CGFloat(s.scale), anchor: s.anchor) }
        else if x is SlideTransition { self = .slide }
        else { self = .opacity }
    }
}
extension View {
    public func transition<T>(_ t: T) -> some View where T: Transition { modifier(_MWTransitionModifier(phases: _MWPhases(t))) }
}

/// a transition's body at a phase, for some content (type-erased)
struct _MWPhases {
    let body: (_ content: Any, _ phase: TransitionPhase) -> any View
    init<T: Transition>(_ t: T) { body = { content, phase in t.body(content: PlaceholderContentView<T>(content: content), phase: phase) } }
}
/// the nodes a closure resolves, as a view (a modifier's content inside a transition's body)
struct _MWResolveClosure: View, _MWResolvable {
    let resolve: (_MWContext) -> [_MWNode]
    typealias Body = Never
    var body: Never { return _primitive("_MWResolveClosure") }
    func _mwNodes(_ c: _MWContext) -> [_MWNode] { resolve(c) }
}
/// how to resolve a transitioning view at a phase (a node trait, read by the animator)
struct _MWPhaseResolver {
    let resolve: (TransitionPhase) -> [_MWNode]
}
/// .transition(some Transition): the body at identity, the other phases resolved when the view comes or goes
struct _MWTransitionModifier: ViewModifier, _MWModifier {
    let phases: _MWPhases
    typealias Body = Never
    func _mwModify(_ c: _MWContext, _ content: @escaping (_MWContext) -> [_MWNode]) -> [_MWNode] {
        let inner = _MWResolveClosure(resolve: content), p = phases
        let nodes = _mwResolve(p.body(inner, .identity), c)
        if let n = nodes.first { n.traits["transitionPhases"] = _MWPhaseResolver { phase in _mwResolve(p.body(inner, phase), c) } }
        return nodes
    }
}
/// the phases of a node's transition, if it has one written as phases (on it or the one view it wraps)
func _mwPhaseResolver(_ n: _MWNode) -> _MWPhaseResolver? {
    var m: _MWNode? = n
    while let x = m {
        if let r = x.traits["transitionPhases"] as? _MWPhaseResolver { return r }
        m = x.children.count == 1 ? x.children[0] : nil
    }
    return nil
}

// MARK: - CustomAnimation

public protocol AnimationStateKey {
    associatedtype Value
    static var defaultValue: Self.Value { get }
}
public struct AnimationState<Value> where Value: VectorArithmetic {
    var values: [ObjectIdentifier: Any] = [:]
    public init() {}
    public subscript<K>(key: K.Type) -> K.Value where K: AnimationStateKey {
        get { values[ObjectIdentifier(key)] as? K.Value ?? K.defaultValue }
        set { values[ObjectIdentifier(key)] = newValue }
    }
}
public struct AnimationContext<Value> where Value: VectorArithmetic {
    public var state: AnimationState<Value>
    public var isLogicallyComplete: Bool
    public var environment: EnvironmentValues { EnvironmentValues() }
    init(state: AnimationState<Value> = AnimationState(), isLogicallyComplete: Bool = false) {
        self.state = state; self.isLogicallyComplete = isLogicallyComplete
    }
    public func withState<T>(_ state: AnimationState<T>) -> AnimationContext<T> where T: VectorArithmetic {
        AnimationContext<T>(state: state, isLogicallyComplete: isLogicallyComplete)
    }
}
public protocol CustomAnimation: Hashable {
    func animate<V>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? where V: VectorArithmetic
    func velocity<V>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? where V: VectorArithmetic
    func shouldMerge<V>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool where V: VectorArithmetic
}
extension CustomAnimation {
    public func velocity<V>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? where V: VectorArithmetic { nil }
    public func shouldMerge<V>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool where V: VectorArithmetic { false }
}
/// a CustomAnimation driving an animation's progress: its value for a change from 0 to 1
final class _MWCustomBox: Hashable {
    let base: AnyHashable
    let step: (Double, inout AnimationContext<Double>) -> Double?
    var context = AnimationContext<Double>()
    init<A: CustomAnimation>(_ a: A) { base = AnyHashable(a); step = { t, c in a.animate(value: 1.0, time: t, context: &c) } }
    func progress(_ t: Double) -> Double? { step(t, &context) }
    static func == (a: _MWCustomBox, b: _MWCustomBox) -> Bool { a.base == b.base }
    func hash(into h: inout Hasher) { h.combine(base) }
}
extension Animation {
    public init<A>(_ base: A) where A: CustomAnimation {
        var t = _MWTiming.bezier("custom", 0, 0, 1, 1, 1e9); t.custom = _MWCustomBox(base)
        self.init(t)
    }
    public func animate<V>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? where V: VectorArithmetic {
        let (p, done) = timing.progress(time)
        if done { return nil }
        var v = value; v.scale(by: p)
        return v
    }
    public func velocity<V>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? where V: VectorArithmetic { nil }
    public func shouldMerge<V>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool where V: VectorArithmetic { false }
}
