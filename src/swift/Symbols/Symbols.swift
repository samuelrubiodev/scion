// Symbols (macOS 14): SF Symbol effects, the types SwiftUI's symbolEffect and contentTransition take.
// ponytail: Scion draws no symbol effects; the types are here so apps and SwiftUI compile and bind to them.
// (as in Apple's, the kinds of effect do not refine SymbolEffect: APIs ask for both, and their mangled names say so)
public protocol SymbolEffect: Hashable, Sendable {}
public protocol ContentTransitionSymbolEffect {}
public protocol DiscreteSymbolEffect {}
public protocol IndefiniteSymbolEffect {}
public protocol TransitionSymbolEffect {}

public struct SymbolEffectOptions: Hashable, Sendable {
    let repeatCount: Int?, speedFactor: Double
    public static var `default`: SymbolEffectOptions { SymbolEffectOptions(repeatCount: nil, speedFactor: 1) }
    public static var repeating: SymbolEffectOptions { SymbolEffectOptions(repeatCount: 0, speedFactor: 1) }
    public static var nonRepeating: SymbolEffectOptions { SymbolEffectOptions(repeatCount: 1, speedFactor: 1) }
    public static func `repeat`(_ count: Int) -> SymbolEffectOptions { SymbolEffectOptions(repeatCount: count, speedFactor: 1) }
    public static func speed(_ speed: Double) -> SymbolEffectOptions { SymbolEffectOptions(repeatCount: nil, speedFactor: speed) }
    public func `repeat`(_ count: Int) -> SymbolEffectOptions { SymbolEffectOptions(repeatCount: count, speedFactor: speedFactor) }
    public func speed(_ speed: Double) -> SymbolEffectOptions { SymbolEffectOptions(repeatCount: repeatCount, speedFactor: speed) }
}
public struct ReplaceSymbolEffect: SymbolEffect, ContentTransitionSymbolEffect, Sendable {
    let style: Int
    public init() { style = 0 }
    public var downUp: ReplaceSymbolEffect { ReplaceSymbolEffect(style: 1) }
    public var upUp: ReplaceSymbolEffect { ReplaceSymbolEffect(style: 2) }
    public var offUp: ReplaceSymbolEffect { ReplaceSymbolEffect(style: 3) }
    public var byLayer: ReplaceSymbolEffect { self }
    public var wholeSymbol: ReplaceSymbolEffect { self }
    init(style: Int) { self.style = style }
}
extension SymbolEffect where Self == ReplaceSymbolEffect {
    public static var replace: ReplaceSymbolEffect { ReplaceSymbolEffect() }
}
