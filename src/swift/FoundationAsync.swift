// The async APIs of Foundation (macOS 12) that apps call: URLSession's data and download methods. Built into the
// Foundation overlay only once _Concurrency exists (src/build_swift_overlays.sh, second pass after
// src/build_swift_concurrency.sh). ponytail: the delegate is not told about the task.
import _Concurrency

extension URLSession {
    public func data(for request: URLRequest, delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { c in
            // (inside the overlay the Objective-C method takes the NSURLRequest itself: no bridging here)
            dataTask(with: request._bridgeToObjectiveC()) { d, r, e in
                if let r = r { c.resume(returning: (d ?? Data(), r)) } else { c.resume(throwing: (e as Error?) ?? URLError(.unknown)) }
            }.resume()
        }
    }
    public func data(from url: URL, delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (Data, URLResponse) {
        try await data(for: URLRequest(url: url), delegate: delegate)
    }
}
