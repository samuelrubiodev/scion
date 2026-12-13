// UniformTypeIdentifiers (macOS 11): UTType, a file or data type by its identifier, with the common system types.
// ponytail: conformance is only to a type's declared parents (no system type database).
import Foundation

public struct UTType: Hashable, Sendable, Codable, CustomStringConvertible, CustomDebugStringConvertible {
    public let identifier: String
    public let preferredFilenameExtension: String?
    public let preferredMIMEType: String?
    let parents: [String]
    init(id: String, ext: String? = nil, mime: String? = nil, parents: [String] = []) {
        identifier = id; preferredFilenameExtension = ext; preferredMIMEType = mime; self.parents = parents
    }
    public init?(_ identifier: String) {
        guard let t = UTType.known.first(where: { $0.identifier == identifier }) else { return nil }
        self = t
    }
    public init(exportedAs identifier: String, conformingTo parentType: UTType? = nil) {
        self.init(id: identifier, parents: [(parentType ?? .data).identifier])
    }
    public init(importedAs identifier: String, conformingTo parentType: UTType? = nil) {
        self.init(exportedAs: identifier, conformingTo: parentType)
    }
    public init?(filenameExtension: String, conformingTo supertype: UTType = .data) {
        let e = filenameExtension.lowercased()
        guard let t = UTType.known.first(where: { $0.preferredFilenameExtension == e }) else { return nil }
        self = t
    }
    public init?(mimeType: String, conformingTo supertype: UTType = .data) {
        guard let t = UTType.known.first(where: { $0.preferredMIMEType == mimeType }) else { return nil }
        self = t
    }
    public var supertypes: Set<UTType> {
        var r = Set<UTType>()
        func add(_ id: String) { if let t = UTType(id), r.insert(t).inserted { t.parents.forEach(add) } }
        parents.forEach(add)
        return r
    }
    public func conforms(to type: UTType) -> Bool { self == type || supertypes.contains(type) }
    public func isSupertype(of type: UTType) -> Bool { type.conforms(to: self) }
    public func isSubtype(of type: UTType) -> Bool { conforms(to: self) && self != type }
    public var isDeclared: Bool { true }
    public var isDynamic: Bool { false }
    public var localizedDescription: String? { identifier }
    public var description: String { identifier }
    public var debugDescription: String { identifier }
    public func hash(into h: inout Hasher) { h.combine(identifier) }
    public static func == (a: UTType, b: UTType) -> Bool { a.identifier == b.identifier }
    enum CodingKeys: String, CodingKey { case identifier }
    public init(from decoder: Decoder) throws {
        let id = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .identifier)
        self = UTType(id) ?? UTType(id: id)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(identifier, forKey: .identifier)
    }

    public static var item: UTType { UTType(id: "public.item") }
    public static var content: UTType { UTType(id: "public.content", parents: ["public.item"]) }
    public static var data: UTType { UTType(id: "public.data", parents: ["public.item"]) }
    public static var directory: UTType { UTType(id: "public.directory", parents: ["public.item"]) }
    public static var folder: UTType { UTType(id: "public.folder", parents: ["public.directory"]) }
    public static var package: UTType { UTType(id: "com.apple.package", parents: ["public.directory"]) }
    public static var bundle: UTType { UTType(id: "com.apple.bundle", parents: ["public.directory"]) }
    public static var application: UTType { UTType(id: "com.apple.application", parents: ["public.executable"]) }
    public static var applicationBundle: UTType { UTType(id: "com.apple.application-bundle", ext: "app", parents: ["com.apple.application", "com.apple.bundle", "com.apple.package"]) }
    public static var executable: UTType { UTType(id: "public.executable", parents: ["public.item"]) }
    public static var unixExecutable: UTType { UTType(id: "public.unix-executable", parents: ["public.data", "public.executable"]) }
    public static var exe: UTType { UTType(id: "com.microsoft.windows-executable", ext: "exe", mime: "application/x-msdownload", parents: ["public.data", "public.executable"]) }
    public static var archive: UTType { UTType(id: "public.archive", parents: ["public.data"]) }
    public static var zip: UTType { UTType(id: "public.zip-archive", ext: "zip", mime: "application/zip", parents: ["public.archive"]) }
    public static var gzip: UTType { UTType(id: "org.gnu.gnu-zip-archive", ext: "gz", mime: "application/x-gzip", parents: ["public.archive"]) }
    public static var diskImage: UTType { UTType(id: "public.disk-image", parents: ["public.archive"]) }
    public static var text: UTType { UTType(id: "public.text", parents: ["public.data", "public.content"]) }
    public static var plainText: UTType { UTType(id: "public.plain-text", ext: "txt", mime: "text/plain", parents: ["public.text"]) }
    public static var utf8PlainText: UTType { UTType(id: "public.utf8-plain-text", parents: ["public.plain-text"]) }
    public static var json: UTType { UTType(id: "public.json", ext: "json", mime: "application/json", parents: ["public.text"]) }
    public static var xml: UTType { UTType(id: "public.xml", ext: "xml", mime: "application/xml", parents: ["public.text"]) }
    public static var propertyList: UTType { UTType(id: "com.apple.property-list", ext: "plist", parents: ["public.data"]) }
    public static var image: UTType { UTType(id: "public.image", parents: ["public.data", "public.content"]) }
    public static var png: UTType { UTType(id: "public.png", ext: "png", mime: "image/png", parents: ["public.image"]) }
    public static var jpeg: UTType { UTType(id: "public.jpeg", ext: "jpeg", mime: "image/jpeg", parents: ["public.image"]) }
    public static var pdf: UTType { UTType(id: "com.adobe.pdf", ext: "pdf", mime: "application/pdf", parents: ["public.data", "public.content"]) }
    public static var url: UTType { UTType(id: "public.url", parents: ["public.data"]) }
    public static var fileURL: UTType { UTType(id: "public.file-url", parents: ["public.url"]) }
    public static var symbolicLink: UTType { UTType(id: "public.symlink", parents: ["public.item"]) }
    static let known: [UTType] = [item, content, data, directory, folder, package, bundle, application, applicationBundle,
        executable, unixExecutable, exe, archive, zip, gzip, diskImage, text, plainText, utf8PlainText, json, xml,
        propertyList, image, png, jpeg, pdf, url, fileURL, symbolicLink]
}
/// UTType crosses to Objective-C as the type object of the same identifier (NSSavePanel's allowedContentTypes...)
extension UTType: _ObjectiveCBridgeable {
    public func _bridgeToObjectiveC() -> _UTTypeReference { _UTTypeReference._make(identifier: identifier) }
    public static func _forceBridgeFromObjectiveC(_ source: _UTTypeReference, result: inout UTType?) { result = UTType(source.identifier) ?? UTType(id: source.identifier) }
    public static func _conditionallyBridgeFromObjectiveC(_ source: _UTTypeReference, result: inout UTType?) -> Bool {
        _forceBridgeFromObjectiveC(source, result: &result); return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: _UTTypeReference?) -> UTType {
        source.map { UTType($0.identifier) ?? UTType(id: $0.identifier) } ?? .data
    }
}
