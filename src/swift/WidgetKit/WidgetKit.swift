// WidgetKit: what an app (not its widget extension) touches. There is no desktop to show widgets on here, so reloading
// timelines does nothing; the timeline types exist so apps that share them with their widgets bind.
import Foundation

public class WidgetCenter {
    public static let shared = WidgetCenter()
    init() {}
    public func reloadTimelines(ofKind kind: String) {}
    public func reloadAllTimelines() {}
}

public struct TimelineEntryRelevance {
    public let score: Float
    public let duration: TimeInterval
    public init(score: Float, duration: TimeInterval = 0) { self.score = score; self.duration = duration }
}
public protocol TimelineEntry {
    var date: Date { get }
    var relevance: TimelineEntryRelevance? { get }
}
extension TimelineEntry {
    public var relevance: TimelineEntryRelevance? { nil }
}

public struct TimelineProviderContext {
    public var isPreview: Bool { false }
}
public struct TimelineReloadPolicy {
    let after: Date?, never: Bool
    public static let atEnd = TimelineReloadPolicy(after: nil, never: false)
    public static let never = TimelineReloadPolicy(after: nil, never: true)
    public static func after(_ date: Date) -> TimelineReloadPolicy { TimelineReloadPolicy(after: date, never: false) }
}
public struct Timeline<EntryType> where EntryType: TimelineEntry {
    public let entries: [EntryType]
    public let policy: TimelineReloadPolicy
    public init(entries: [EntryType], policy: TimelineReloadPolicy) { self.entries = entries; self.policy = policy }
}
public protocol TimelineProvider {
    associatedtype Entry: TimelineEntry
    typealias Context = TimelineProviderContext
    func placeholder(in context: Self.Context) -> Self.Entry
    func getSnapshot(in context: Self.Context, completion: @escaping (Self.Entry) -> Void)
    func getTimeline(in context: Self.Context, completion: @escaping (Timeline<Self.Entry>) -> Void)
}
