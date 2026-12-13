// The animation API of macOS 14, with the declarations of Apple's SwiftUI: Spring and UnitCurve (with the animations
// built on them), PhaseAnimator and phaseAnimator (a view stepping through phases, each change animated), and
// keyframes (KeyframeTimeline, KeyframeTrack with linear, cubic, spring and move keyframes, KeyframeAnimator and
// keyframeAnimator). A phase animator asks the host to wake it when its phase's animation is over; a running keyframe
// animator asks for a new update on every frame, with the timeline's value at that time (Engine.swift: wake(at:),
// wantsFrames).
// ponytail: velocities are computed numerically; a cubic keyframe without velocities uses Catmull-Rom tangents.
import Foundation
import AppKit

// MARK: - Spring

public struct Spring: Hashable, Sendable {
    /// the period of the undamped motion (seconds), the damping ratio and the mass
    public let response: Double
    let zeta: Double
    public let mass: Double
    init(response: Double, zeta: Double, mass: Double = 1) {
        self.response = max(response, 0.0001); self.zeta = max(zeta, 0); self.mass = max(mass, 0.0001)
    }
    var omega: Double { 2 * .pi / response }
    public func hash(into hasher: inout Hasher) { hasher.combine(response); hasher.combine(zeta); hasher.combine(mass) }
    public static func == (a: Spring, b: Spring) -> Bool { a.response == b.response && a.zeta == b.zeta && a.mass == b.mass }
}
extension Spring {
    public init(duration: TimeInterval = 0.5, bounce: Double = 0.0) {
        self.init(response: duration, zeta: bounce >= 0 ? 1 - bounce : 1 / (1 + bounce))
    }
    public var duration: TimeInterval { response }
    public var bounce: Double { zeta <= 1 ? 1 - zeta : 1 / zeta - 1 }
}
extension Spring {
    public init(response: Double, dampingRatio: Double) { self.init(response: response, zeta: dampingRatio) }
    public var dampingRatio: Double { zeta }
}
extension Spring {
    public init(mass: Double = 1.0, stiffness: Double, damping: Double, allowOverDamping: Bool = false) {
        let m = max(mass, 0.0001), k = max(stiffness, 0.0001)
        let z = damping / (2 * (k * m).squareRoot())
        self.init(response: 2 * .pi / (k / m).squareRoot(), zeta: allowOverDamping ? z : min(z, 1), mass: m)
    }
    public var stiffness: Double { mass * omega * omega }
    public var damping: Double { 2 * zeta * omega * mass }
}
extension Spring {
    public init(settlingDuration: TimeInterval, dampingRatio: Double, epsilon: Double = 0.001) {
        let z = max(dampingRatio, 0.01), lnE = log(1 / max(epsilon, 1e-9))
        let w = z < 1 ? lnE / (z * max(settlingDuration, 0.0001)) : lnE / max(settlingDuration, 0.0001)
        self.init(response: 2 * .pi / w, zeta: z)
    }
}
extension Spring {
    /// the slowest decay rate of the motion
    private var rate: Double {
        let w = omega, z = max(zeta, 0.01)
        return z < 1 ? z * w : (z == 1 ? 0.75 * w : w * (z - (z * z - 1).squareRoot()))
    }
    public var settlingDuration: TimeInterval { min(10, 6.9 / rate) }
    /// the motion from 0 to 1 at rest (a) and from 0 with velocity 1 (b), `t` seconds in
    func unit(_ t: Double) -> (a: Double, b: Double) {
        let w = omega, z = zeta
        if z < 1 {
            let wd = w * (1 - z * z).squareRoot(), e = exp(-z * w * t)
            return (1 - e * (cos(wd * t) + z * w / wd * sin(wd * t)), e * sin(wd * t) / wd)
        } else if z == 1 {
            let e = exp(-w * t)
            return (1 - (1 + w * t) * e, t * e)
        }
        let s = (z * z - 1).squareRoot(), r1 = -w * (z - s), r2 = -w * (z + s)
        let c2 = r1 / (r2 - r1), c1 = -1 - c2
        return (1 + c1 * exp(r1 * t) + c2 * exp(r2 * t), (exp(r1 * t) - exp(r2 * t)) / (r1 - r2))
    }
    public func settlingDuration<V>(target: V, initialVelocity: V = .zero, epsilon: Double) -> TimeInterval where V: VectorArithmetic {
        min(10, log(1 / max(epsilon, 1e-9)) / rate)
    }
    public func value<V>(target: V, initialVelocity: V = .zero, time: TimeInterval) -> V where V: VectorArithmetic {
        let (a, b) = unit(max(0, time))
        var x = target; x.scale(by: a)
        var v = initialVelocity; v.scale(by: b)
        return x + v
    }
    public func velocity<V>(target: V, initialVelocity: V = .zero, time: TimeInterval) -> V where V: VectorArithmetic {
        let h = 1e-4, t0 = max(0, time - h), t1 = time + h
        var d = value(target: target, initialVelocity: initialVelocity, time: t1) - value(target: target, initialVelocity: initialVelocity, time: t0)
        d.scale(by: 1 / (t1 - t0))
        return d
    }
    public func update<V>(value: inout V, velocity: inout V, target: V, deltaTime: TimeInterval) where V: VectorArithmetic {
        var f = force(target: target, position: value, velocity: velocity)
        f.scale(by: deltaTime / mass)
        velocity += f
        var dv = velocity; dv.scale(by: deltaTime)
        value += dv
    }
    public func force<V>(target: V, position: V, velocity: V) -> V where V: VectorArithmetic {
        var spring = target - position; spring.scale(by: stiffness)
        var drag = velocity; drag.scale(by: damping)
        return spring - drag
    }
}
extension Spring {
    public func settlingDuration<V>(fromValue: V, toValue: V, initialVelocity: V, epsilon: Double) -> TimeInterval where V: Animatable {
        settlingDuration(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, epsilon: epsilon)
    }
    public func value<V>(fromValue: V, toValue: V, initialVelocity: V, time: TimeInterval) -> V where V: Animatable {
        var r = toValue
        r.animatableData = fromValue.animatableData + value(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, time: time)
        return r
    }
    public func velocity<V>(fromValue: V, toValue: V, initialVelocity: V, time: TimeInterval) -> V where V: Animatable {
        var r = toValue
        r.animatableData = velocity(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, time: time)
        return r
    }
    public func force<V>(fromValue: V, toValue: V, position: V, velocity: V) -> V where V: Animatable {
        var r = toValue
        r.animatableData = force(target: toValue.animatableData - fromValue.animatableData,
                                 position: position.animatableData - fromValue.animatableData, velocity: velocity.animatableData)
        return r
    }
}
extension Spring {
    @_alwaysEmitIntoClient public static var smooth: Spring { smooth() }
    @_alwaysEmitIntoClient public static func smooth(duration: TimeInterval = 0.5, extraBounce: Double = 0.0) -> Spring {
        Self(duration: duration, bounce: extraBounce)
    }
    @_alwaysEmitIntoClient public static var snappy: Spring { snappy() }
    @_alwaysEmitIntoClient public static func snappy(duration: TimeInterval = 0.5, extraBounce: Double = 0.0) -> Spring {
        Self(duration: duration, bounce: 0.15 + extraBounce)
    }
    @_alwaysEmitIntoClient public static var bouncy: Spring { bouncy() }
    @_alwaysEmitIntoClient public static func bouncy(duration: TimeInterval = 0.5, extraBounce: Double = 0.0) -> Spring {
        Self(duration: duration, bounce: 0.3 + extraBounce)
    }
}

// MARK: - UnitCurve

public struct UnitCurve {
    indirect enum Kind: Hashable, Sendable {
        case bezier(Double, Double, Double, Double)
        case linear, circularIn, circularOut, circularInOut
        case inverse(Kind)
    }
    let kind: Kind
    public static func bezier(startControlPoint: UnitPoint, endControlPoint: UnitPoint) -> UnitCurve {
        UnitCurve(kind: .bezier(Double(startControlPoint.x), Double(startControlPoint.y), Double(endControlPoint.x), Double(endControlPoint.y)))
    }
    static func value(_ k: Kind, _ p: Double) -> Double {
        switch k {
        case .linear: return p
        case .bezier(let x1, let y1, let x2, let y2): return _MWTiming.bezier("", x1, y1, x2, y2, 1).ease(p)
        case .circularIn: return 1 - (1 - p * p).squareRoot()
        case .circularOut: return (1 - (1 - p) * (1 - p)).squareRoot()
        case .circularInOut:
            return p < 0.5 ? (1 - (1 - 4 * p * p).squareRoot()) / 2 : ((1 - (-2 * p + 2) * (-2 * p + 2)).squareRoot() + 1) / 2
        case .inverse(let k):   // the p where the curve is p (bisection: the curves grow)
            var lo = 0.0, hi = 1.0
            for _ in 0..<40 { let m = (lo + hi) / 2; if value(k, m) < p { lo = m } else { hi = m } }
            return (lo + hi) / 2
        }
    }
    public func value(at progress: Double) -> Double { UnitCurve.value(kind, min(1, max(0, progress))) }
    public func velocity(at progress: Double) -> Double {
        let h = 1e-4, a = max(0, progress - h), b = min(1, progress + h)
        return b > a ? (value(at: b) - value(at: a)) / (b - a) : 0
    }
    public var inverse: UnitCurve {
        switch kind {
        case .linear: return self
        case .bezier(let x1, let y1, let x2, let y2): return UnitCurve(kind: .bezier(y1, x1, y2, x2))
        case .circularIn: return .circularEaseOut
        case .circularOut: return .circularEaseIn
        case .inverse(let k): return UnitCurve(kind: k)
        default: return UnitCurve(kind: .inverse(kind))
        }
    }
}
extension UnitCurve: Sendable {}
extension UnitCurve: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(kind) }
    public static func == (a: UnitCurve, b: UnitCurve) -> Bool { a.kind == b.kind }
}
extension UnitCurve {
    public static let easeInEaseOut = UnitCurve(kind: .bezier(0.42, 0, 0.58, 1))
    public static let easeInOut = UnitCurve(kind: .bezier(0.42, 0, 0.58, 1))
    public static let easeIn = UnitCurve(kind: .bezier(0.42, 0, 1, 1))
    public static let easeOut = UnitCurve(kind: .bezier(0, 0, 0.58, 1))
    public static let circularEaseIn = UnitCurve(kind: .circularIn)
    public static let circularEaseOut = UnitCurve(kind: .circularOut)
    public static let circularEaseInOut = UnitCurve(kind: .circularInOut)
    public static let linear = UnitCurve(kind: .linear)
}

// MARK: - phase animators

/// an Equatable value of any type, compared with the next one of its type
struct _MWAnyEquatable {
    let value: Any
    let same: (Any) -> Bool
    init<T: Equatable>(_ v: T) { value = v; same = { ($0 as? T) == v } }
}
extension _MWHostView {
    /// whether the trigger at `key` changed since the last update (not on the first)
    func triggerChanged(_ key: String, _ t: _MWAnyEquatable) -> Bool {
        defer { store[key] = t }
        guard let old = store[key] as? _MWAnyEquatable else { return false }
        return !t.same(old.value)
    }
}
/// how long an animation runs (forever: a long time)
func _mwDuration(_ a: Animation?) -> Double { a.map { $0.timing.total ?? 1e9 } ?? 0 }

public struct PhaseAnimator<Phase, Content>: View where Phase: Equatable, Content: View {
    let phases: [Phase]
    let trigger: _MWAnyEquatable?
    let content: (Phase) -> Content
    let animation: (Phase) -> Animation?
    public init(_ phases: some Sequence<Phase>, trigger: some Equatable, @ViewBuilder content: @escaping (Phase) -> Content,
                animation: @escaping (Phase) -> Animation? = { _ in .default }) {
        self.phases = Array(phases); self.trigger = _MWAnyEquatable(trigger); self.content = content; self.animation = animation
    }
    public init(_ phases: some Sequence<Phase>, @ViewBuilder content: @escaping (Phase) -> Content,
                animation: @escaping (Phase) -> Animation? = { _ in .default }) {
        self.phases = Array(phases); trigger = nil; self.content = content; self.animation = animation
    }
    public var body: some View { _MWPhaseAnimatorView(animator: self) }
}
/// where a phase animator is: its phase, since when, and whether it moves on
struct _MWPhaseState {
    var index = 0
    var since: Double
    var running: Bool
}
struct _MWPhaseAnimatorView<Phase: Equatable, Content: View>: View, _MWResolvable {
    let animator: PhaseAnimator<Phase, Content>
    typealias Body = Never
    var body: Never { _primitive("PhaseAnimator") }
    func _mwNodes(_ c: _MWContext) -> [_MWNode] {
        let a = animator, k = c.path + "#phase", now = _mwNow()
        guard let first = a.phases.first else { return [] }
        guard var st = c.host.store[k] as? _MWPhaseState else {
            // the first phase shows first; a repeating animator moves on at the next frame
            c.host.store[k] = _MWPhaseState(since: a.trigger == nil ? -.infinity : now, running: a.trigger == nil)
            if let t = a.trigger { _ = c.host.triggerChanged(k + "t", t) } else { c.host.wake(at: now) }
            return _mwResolve(a.content(first), c.child("p"))
        }
        if let t = a.trigger, c.host.triggerChanged(k + "t", t) { st.running = true; st.since = -.infinity }
        if st.running && a.phases.count > 1 {
            st.index = min(st.index, a.phases.count - 1)
            // (the animation to the current phase is over: on to the next one, animated)
            let wait = st.since == -.infinity ? 0 : _mwDuration(a.animation(a.phases[st.index]))
            if now >= st.since + wait {
                st.index = (st.index + 1) % a.phases.count
                st.since = now
                if let anim = a.animation(a.phases[st.index]) { c.host.updateAnimation = anim }
                if a.trigger != nil && st.index == 0 { st.running = false }   // (a trigger runs the phases once)
            }
            if st.running { c.host.wake(at: st.since + _mwDuration(a.animation(a.phases[st.index]))) }
        }
        c.host.store[k] = st
        return _mwResolve(a.content(a.phases[st.index]), c.child("p"))
    }
}

/// the view a phase or keyframe animator modifier is applied to
public struct PlaceholderContentView<Value>: View {
    let content: Any
    public typealias Body = Never
    public var body: Never { _primitive("PlaceholderContentView") }
}
extension PlaceholderContentView: _MWResolvable {
    func _mwNodes(_ c: _MWContext) -> [_MWNode] { _mwResolveAny(content, c) }
}
extension View {
    public func phaseAnimator<Phase>(_ phases: some Sequence<Phase>, trigger: some Equatable,
                                     @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> some View,
                                     animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View where Phase: Equatable {
        let v = PlaceholderContentView<Self>(content: self)
        return PhaseAnimator(phases, trigger: trigger, content: { content(v, $0) }, animation: animation)
    }
    public func phaseAnimator<Phase>(_ phases: some Sequence<Phase>,
                                     @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> some View,
                                     animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View where Phase: Equatable {
        let v = PlaceholderContentView<Self>(content: self)
        return PhaseAnimator(phases, content: { content(v, $0) }, animation: animation)
    }
}

// MARK: - keyframes

/// one keyframe of a track: where it goes, how, and in how long
struct _MWKeyframe<Value: Animatable> {
    enum Kind { case linear(UnitCurve), cubic(Value?, Value?), spring(Spring, Value?), move }
    let to: Value
    let kind: Kind
    let duration: Double?
}
public struct _ResolvedKeyframeTrackContent<Value> where Value: Animatable {
    var keyframes: [_MWKeyframe<Value>] = []
}
public struct _ResolvedKeyframes<Value> {
    /// each track: writes its value at a time into the value, and how long it runs
    var tracks: [(write: (inout Value, Double) -> Void, duration: Double)] = []
}

public protocol KeyframeTrackContent<Value> {
    associatedtype Value: Animatable = Self.Body.Value
    associatedtype Body: KeyframeTrackContent
    @KeyframeTrackContentBuilder<Self.Value> var body: Self.Body { get }
    func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Self.Value>)
}
extension KeyframeTrackContent where Self.Value == Self.Body.Value {
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Self.Value>) { body._resolve(into: &resolved) }
}
public protocol Keyframes<Value> {
    associatedtype Value = Self.Body.Value
    associatedtype Body: Keyframes
    @KeyframesBuilder<Self.Value> var body: Self.Body { get }
    func _resolve(into resolved: inout _ResolvedKeyframes<Self.Value>, initialValue: Self.Value, initialVelocity: Self.Value?)
}
extension Keyframes where Self.Value == Self.Body.Value {
    public func _resolve(into resolved: inout _ResolvedKeyframes<Self.Value>, initialValue: Self.Value, initialVelocity: Self.Value?) {
        body._resolve(into: &resolved, initialValue: initialValue, initialVelocity: initialVelocity)
    }
}
extension Never: Keyframes {   // (Value = Never: Controls.swift)
    public func _resolve(into resolved: inout _ResolvedKeyframes<Never>, initialValue: Never, initialVelocity: Never?) {}
}

public struct LinearKeyframe<Value>: KeyframeTrackContent where Value: Animatable {
    let keyframe: _MWKeyframe<Value>
    public init(_ to: Value, duration: TimeInterval, timingCurve: UnitCurve = .linear) {
        keyframe = _MWKeyframe(to: to, kind: .linear(timingCurve), duration: duration)
    }
    public var body: LinearKeyframe<Value> { return self }
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { resolved.keyframes.append(keyframe) }
    public typealias Body = LinearKeyframe<Value>
}
public struct CubicKeyframe<Value>: KeyframeTrackContent where Value: Animatable {
    let keyframe: _MWKeyframe<Value>
    public init(_ to: Value, duration: TimeInterval, startVelocity: Value? = nil, endVelocity: Value? = nil) {
        keyframe = _MWKeyframe(to: to, kind: .cubic(startVelocity, endVelocity), duration: duration)
    }
    public var body: CubicKeyframe<Value> { return self }
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { resolved.keyframes.append(keyframe) }
    public typealias Body = CubicKeyframe<Value>
}
public struct SpringKeyframe<Value>: KeyframeTrackContent where Value: Animatable {
    let keyframe: _MWKeyframe<Value>
    public init(_ to: Value, duration: TimeInterval? = nil, spring: Spring = Spring(), startVelocity: Value? = nil) {
        keyframe = _MWKeyframe(to: to, kind: .spring(spring, startVelocity), duration: duration)
    }
    public var body: SpringKeyframe<Value> { return self }
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { resolved.keyframes.append(keyframe) }
    public typealias Body = SpringKeyframe<Value>
}
public struct MoveKeyframe<Value>: KeyframeTrackContent where Value: Animatable {
    let keyframe: _MWKeyframe<Value>
    public init(_ to: Value) { keyframe = _MWKeyframe(to: to, kind: .move, duration: 0) }
    public var body: MoveKeyframe<Value> { return self }
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { resolved.keyframes.append(keyframe) }
    public typealias Body = MoveKeyframe<Value>
}

/// the keyframes of a builder block, one after the other (internal: buildPartialBlock, buildArray, buildBlock())
struct _MWTrackSequence<Value: Animatable>: KeyframeTrackContent {
    let parts: [(inout _ResolvedKeyframeTrackContent<Value>) -> Void]
    var body: _MWTrackSequence<Value> { return self }
    func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { for p in parts { p(&resolved) } }
}
struct _MWKeyframesSequence<Value>: Keyframes {
    let parts: [(inout _ResolvedKeyframes<Value>, Value, Value?) -> Void]
    var body: _MWKeyframesSequence<Value> { return self }
    func _resolve(into resolved: inout _ResolvedKeyframes<Value>, initialValue: Value, initialVelocity: Value?) {
        for p in parts { p(&resolved, initialValue, initialVelocity) }
    }
}

@resultBuilder public struct KeyframeTrackContentBuilder<Value> where Value: Animatable {
    public static func buildExpression<K>(_ expression: K) -> K where Value == K.Value, K: KeyframeTrackContent { expression }
    public static func buildArray(_ components: [some KeyframeTrackContent<Value>]) -> some KeyframeTrackContent<Value> {
        _MWTrackSequence<Value>(parts: components.map { k in { (r: inout _ResolvedKeyframeTrackContent<Value>) in k._resolve(into: &r) } })
    }
    public static func buildEither<First, Second>(first component: First) -> Conditional<Value, First, Second>
        where Value == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value {
        Conditional(storage: .first(component))
    }
    public static func buildEither<First, Second>(second component: Second) -> Conditional<Value, First, Second>
        where Value == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value {
        Conditional(storage: .second(component))
    }
    public static func buildPartialBlock<K>(first: K) -> K where Value == K.Value, K: KeyframeTrackContent { first }
    public static func buildPartialBlock(accumulated: some KeyframeTrackContent<Value>, next: some KeyframeTrackContent<Value>) -> some KeyframeTrackContent<Value> {
        _MWTrackSequence<Value>(parts: [{ (r: inout _ResolvedKeyframeTrackContent<Value>) in accumulated._resolve(into: &r) }, { (r: inout _ResolvedKeyframeTrackContent<Value>) in next._resolve(into: &r) }])
    }
    public static func buildBlock() -> some KeyframeTrackContent<Value> { _MWTrackSequence<Value>(parts: []) }
}
extension KeyframeTrackContentBuilder {
    public struct Conditional<ConditionalValue, First, Second>: KeyframeTrackContent
        where ConditionalValue == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value {
        enum Storage { case first(First), second(Second) }
        let storage: Storage
        public var body: Conditional<ConditionalValue, First, Second> { return self }
        public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<ConditionalValue>) {
            switch storage {
            case .first(let f): f._resolve(into: &resolved)
            case .second(let s): s._resolve(into: &resolved)
            }
        }
        public typealias Value = ConditionalValue
    }
}

@resultBuilder public struct KeyframesBuilder<Value> {
    public static func buildExpression<K>(_ expression: K) -> K where Value == K.Value, K: KeyframeTrackContent { expression }
    public static func buildArray(_ components: [some KeyframeTrackContent<Value>]) -> some KeyframeTrackContent<Value> {
        _MWTrackSequence<Value>(parts: components.map { k in { (r: inout _ResolvedKeyframeTrackContent<Value>) in k._resolve(into: &r) } })
    }
    public static func buildEither<First, Second>(first component: First) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second>
        where Value == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value {
        KeyframeTrackContentBuilder<Value>.Conditional(storage: .first(component))
    }
    public static func buildEither<First, Second>(second component: Second) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second>
        where Value == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value {
        KeyframeTrackContentBuilder<Value>.Conditional(storage: .second(component))
    }
    public static func buildPartialBlock<K>(first: K) -> K where Value == K.Value, K: KeyframeTrackContent { first }
    public static func buildPartialBlock(accumulated: some KeyframeTrackContent<Value>, next: some KeyframeTrackContent<Value>) -> some KeyframeTrackContent<Value> {
        _MWTrackSequence<Value>(parts: [{ (r: inout _ResolvedKeyframeTrackContent<Value>) in accumulated._resolve(into: &r) }, { (r: inout _ResolvedKeyframeTrackContent<Value>) in next._resolve(into: &r) }])
    }
    public static func buildBlock() -> some KeyframeTrackContent<Value> where Value: Animatable { _MWTrackSequence<Value>(parts: []) }
    public static func buildFinalResult<Content>(_ component: Content) -> KeyframeTrack<Value, Value, Content> where Value == Content.Value, Content: KeyframeTrackContent {
        KeyframeTrack(content: { component })
    }
    public static func buildExpression<Content>(_ expression: Content) -> Content where Value == Content.Value, Content: Keyframes { expression }
    public static func buildPartialBlock<Content>(first: Content) -> Content where Value == Content.Value, Content: Keyframes { first }
    public static func buildPartialBlock(accumulated: some Keyframes<Value>, next: some Keyframes<Value>) -> some Keyframes<Value> {
        _MWKeyframesSequence<Value>(parts: [{ (r: inout _ResolvedKeyframes<Value>, v: Value, vel: Value?) in accumulated._resolve(into: &r, initialValue: v, initialVelocity: vel) },
                                            { (r: inout _ResolvedKeyframes<Value>, v: Value, vel: Value?) in next._resolve(into: &r, initialValue: v, initialVelocity: vel) }])
    }
    public static func buildBlock() -> some Keyframes<Value> { _MWKeyframesSequence<Value>(parts: []) }
    public static func buildFinalResult<Content>(_ component: Content) -> Content where Value == Content.Value, Content: Keyframes { component }
}

public struct KeyframeTrack<Root, Value, Content>: Keyframes where Value == Content.Value, Content: KeyframeTrackContent {
    let keyPath: WritableKeyPath<Root, Value>
    let content: Content
    public init(@KeyframeTrackContentBuilder<Root> content: () -> Content) where Root == Value {
        keyPath = \Root.self; self.content = content()
    }
    public init(_ keyPath: WritableKeyPath<Root, Value>, @KeyframeTrackContentBuilder<Value> content: () -> Content) {
        self.keyPath = keyPath; self.content = content()
    }
    public var body: Never { return _primitive("KeyframeTrack") }
    public typealias Body = Never
    public func _resolve(into resolved: inout _ResolvedKeyframes<Root>, initialValue: Root, initialVelocity: Root?) {
        var r = _ResolvedKeyframeTrackContent<Value>()
        content._resolve(into: &r)
        let track = _MWTrack(from: initialValue[keyPath: keyPath], keyframes: r.keyframes)
        let kp = keyPath
        resolved.tracks.append((write: { root, t in root[keyPath: kp] = track.value(t) }, duration: track.duration))
    }
}

/// a track laid out in time: each keyframe from where the last one ended
struct _MWTrack<Value: Animatable> {
    typealias D = Value.AnimatableData
    struct Segment { let start: Double, duration: Double, from: Value, keyframe: _MWKeyframe<Value>, v0: D, v1: D }
    let initial: Value
    var segments: [Segment] = []
    var duration: Double { segments.last.map { $0.start + $0.duration } ?? 0 }
    init(from: Value, keyframes: [_MWKeyframe<Value>]) {
        initial = from
        // durations and the values the keyframes go through
        var t = 0.0, value = from, points: [(Double, D)] = [(0, from.animatableData)]
        var laid: [(Double, Double, Value, _MWKeyframe<Value>)] = []
        for k in keyframes {
            var d = k.duration ?? 0
            if case .spring(let s, _) = k.kind, k.duration == nil { d = s.settlingDuration }
            laid.append((t, d, value, k))
            t += d
            value = _MWTrack.end(k, from: value, duration: d)
            points.append((t, value.animatableData))
        }
        // velocities at the points (Catmull-Rom) for cubic keyframes without their own
        func tangent(_ i: Int) -> D {
            guard i > 0, i < points.count - 1 else { return .zero }
            let dt = points[i + 1].0 - points[i - 1].0
            guard dt > 0 else { return .zero }
            var v = points[i + 1].1 - points[i - 1].1; v.scale(by: 1 / dt)
            return v
        }
        for (i, l) in laid.enumerated() {
            var v0 = tangent(i), v1 = tangent(i + 1)
            if case .cubic(let s, let e) = l.3.kind { if let s = s { v0 = s.animatableData }; if let e = e { v1 = e.animatableData } }
            segments.append(Segment(start: l.0, duration: l.1, from: l.2, keyframe: l.3, v0: v0, v1: v1))
        }
    }
    /// where a keyframe leaves the value
    static func end(_ k: _MWKeyframe<Value>, from: Value, duration: Double) -> Value {
        if case .spring(let s, let v) = k.kind { return s.value(fromValue: from, toValue: k.to, initialVelocity: v ?? zero(k.to), time: duration) }
        return k.to
    }
    static func zero(_ like: Value) -> Value { var z = like; z.animatableData = .zero; return z }
    func value(_ time: Double) -> Value {
        guard let seg = segments.last(where: { $0.start <= time }) ?? segments.first else { return initial }
        let k = seg.keyframe, local = time - seg.start
        if local >= seg.duration { return _MWTrack.end(k, from: seg.from, duration: seg.duration) }
        let p = seg.duration > 0 ? local / seg.duration : 1
        let a = seg.from.animatableData, b = k.to.animatableData
        var r = k.to
        switch k.kind {
        case .move: return k.to
        case .linear(let curve):
            var d = b - a; d.scale(by: curve.value(at: p)); r.animatableData = a + d
        case .cubic:
            // Hermite: the two points and the velocities at them
            let p2 = p * p, p3 = p2 * p
            var x0 = a; x0.scale(by: 2 * p3 - 3 * p2 + 1)
            var m0 = seg.v0; m0.scale(by: (p3 - 2 * p2 + p) * seg.duration)
            var x1 = b; x1.scale(by: -2 * p3 + 3 * p2)
            var m1 = seg.v1; m1.scale(by: (p3 - p2) * seg.duration)
            r.animatableData = x0 + m0 + x1 + m1
        case .spring(let s, let v):
            return s.value(fromValue: seg.from, toValue: k.to, initialVelocity: v ?? _MWTrack.zero(k.to), time: local)
        }
        return r
    }
}

public struct KeyframeTimeline<Value> {
    let initial: Value
    let resolved: _ResolvedKeyframes<Value>
    public init(initialValue: Value, @KeyframesBuilder<Value> content: () -> some Keyframes<Value>) {
        initial = initialValue
        var r = _ResolvedKeyframes<Value>()
        content()._resolve(into: &r, initialValue: initialValue, initialVelocity: nil)
        resolved = r
    }
    public var duration: TimeInterval { resolved.tracks.map { $0.duration }.max() ?? 0 }
    public func value(time: Double) -> Value {
        var v = initial
        for t in resolved.tracks { t.write(&v, max(0, time)) }
        return v
    }
    public func value(progress: Double) -> Value { value(time: min(1, max(0, progress)) * duration) }
}

// MARK: - keyframe animators

public struct KeyframeAnimator<Value, KeyframePath, Content>: View where Value == KeyframePath.Value, KeyframePath: Keyframes, Content: View {
    let initialValue: Value
    let trigger: _MWAnyEquatable?
    let repeating: Bool
    let content: (Value) -> Content
    let keyframes: (Value) -> KeyframePath
    public init(initialValue: Value, trigger: some Equatable, @ViewBuilder content: @escaping (Value) -> Content,
                @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath) {
        self.initialValue = initialValue; self.trigger = _MWAnyEquatable(trigger); repeating = false
        self.content = content; self.keyframes = keyframes
    }
    public init(initialValue: Value, repeating: Bool = true, @ViewBuilder content: @escaping (Value) -> Content,
                @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath) {
        self.initialValue = initialValue; trigger = nil; self.repeating = repeating
        self.content = content; self.keyframes = keyframes
    }
    public typealias Body = Never
    public var body: Never { _primitive("KeyframeAnimator") }
}
/// a keyframe animator's run: the value it started from, and when (nil: at rest on `value`)
struct _MWKeyframeState<Value> {
    var value: Value
    var start: Double?
}
extension KeyframeAnimator: _MWResolvable {
    func _mwNodes(_ c: _MWContext) -> [_MWNode] {
        let k = c.path + "#keyframes", now = _mwNow()
        var st = c.host.store[k] as? _MWKeyframeState<Value> ?? _MWKeyframeState(value: initialValue, start: repeating ? now : nil)
        if let t = trigger, c.host.triggerChanged(k + "t", t) { st.start = now }   // (from where it is)
        var shown = st.value
        if let s = st.start {
            let tl = KeyframeTimeline(initialValue: st.value) { keyframes(st.value) }
            let d = tl.duration, t = now - s
            if repeating {
                shown = tl.value(time: d > 0 ? t.truncatingRemainder(dividingBy: d) : 0)
                c.host.wantsFrames = true; c.host.continuous.append(c.path)
            } else if t >= d {
                // over: it stays on the end value, the start of the next run
                shown = tl.value(time: d); st.value = shown; st.start = nil
                c.host.continuous.append(c.path)   // (its last step is not an animation's either)
            } else {
                shown = tl.value(time: t)
                c.host.wantsFrames = true; c.host.continuous.append(c.path)
            }
        }
        c.host.store[k] = st
        return _mwResolve(content(shown), c.child("k"))
    }
}
extension View {
    public func keyframeAnimator<Value>(initialValue: Value, trigger: some Equatable,
                                        @ViewBuilder content: @escaping @Sendable (PlaceholderContentView<Self>, Value) -> some View,
                                        @KeyframesBuilder<Value> keyframes: @escaping (Value) -> some Keyframes<Value>) -> some View {
        let v = PlaceholderContentView<Self>(content: self)
        return KeyframeAnimator(initialValue: initialValue, trigger: trigger, content: { content(v, $0) }, keyframes: keyframes)
    }
    public func keyframeAnimator<Value>(initialValue: Value, repeating: Bool = true,
                                        @ViewBuilder content: @escaping @Sendable (PlaceholderContentView<Self>, Value) -> some View,
                                        @KeyframesBuilder<Value> keyframes: @escaping (Value) -> some Keyframes<Value>) -> some View {
        let v = PlaceholderContentView<Self>(content: self)
        return KeyframeAnimator(initialValue: initialValue, repeating: repeating, content: { content(v, $0) }, keyframes: keyframes)
    }
}
