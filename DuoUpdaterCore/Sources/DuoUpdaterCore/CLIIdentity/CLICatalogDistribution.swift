import Foundation
import os

/// Independent, verification-only root for the frozen offline catalog.
/// No feed is configured on this branch. Enabling distribution requires a
/// reviewed build with a release root and a static, common HTTPS URL.
enum CLICatalogDistribution {
    static let publicKey = Data(base64Encoded: "5gy1PtbFGQkmPATGJOOM6YwUPVf/yooQAOE+8OHCxiU=")!
    static let endpoint: URL? = nil

    static func request(_ url: URL) throws -> URLRequest {
        guard url.scheme == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { throw CLICatalogError.unavailable }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("DuoUpdater-CLICatalog", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// No update-service credentials, redirects, cookies, traffic recorder,
    /// device metadata, conditional requests or per-product parameters.
    static func download(_ request: URLRequest) async throws -> Data {
        try await download(request, using: .ephemeral)
    }

    static func download(_ request: URLRequest, using config: URLSessionConfiguration) async throws -> Data {
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: StaticFileOnly(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url, http.statusCode == 200,
              http.expectedContentLength <= CLICatalogEnvelope.limit else { throw CLICatalogError.unavailable }
        var body = Data()
        for try await byte in stream {
            guard body.count < CLICatalogEnvelope.limit else { throw CLICatalogError.invalid }
            body.append(byte)
        }
        try Task.checkCancellation()
        return body
    }

    private final class StaticFileOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

/// Started only by the opt-in switch or an existing app refresh. Scans
/// always use local bytes and do not wait for this task or initiate SSH.
@MainActor
public final class CLICatalogUpdates {
    public static let shared = CLICatalogUpdates(endpoint: CLICatalogDistribution.endpoint, cache: .shared)
    public var available: Bool { endpoint != nil }
    // Scans check the cache before decoding. The app must also discard
    // results already decoded or displayed when a withdrawal arrives.
    public private(set) var revokedFingerprints = Set<String>()

    private let endpoint: URL?
    private let cache: CLICatalogCache
    private let download: @Sendable (URLRequest) async throws -> Data
    private var inFlight: Task<Void, Never>?
    private var generation = UUID()
    private var lastAttempt: Date?

    init(endpoint: URL?, cache: CLICatalogCache,
         download: @escaping @Sendable (URLRequest) async throws -> Data = CLICatalogDistribution.download) {
        self.endpoint = endpoint
        self.cache = cache
        self.download = download
    }

    @discardableResult
    public func refreshIfDue(enabled: Bool, now: Date = .now) -> Task<Void, Never>? {
        guard enabled, let endpoint else {
            inFlight?.cancel()
            generation = UUID()
            inFlight = nil
            lastAttempt = nil
            return nil
        }
        if let inFlight { return inFlight }
        if let lastAttempt, (0..<86400).contains(now.timeIntervalSince(lastAttempt)) { return nil }
        lastAttempt = now
        let ticket = UUID()
        generation = ticket
        let task = Task { [cache, download] in
            defer { if generation == ticket { inFlight = nil } }
            do {
                try Task.checkCancellation()
                let request = try CLICatalogDistribution.request(endpoint)
                let bytes = try await download(request)
                guard generation == ticket else { return }
                try Task.checkCancellation()
                let cancelled = OSAllocatedUnfairLock(initialState: false)
                let revoked = try await withTaskCancellationHandler {
                    try await offCooperativePool(qos: .utility) { try cache.install(bytes, cancelled: cancelled) }
                } onCancel: {
                    cancelled.withLock { $0 = true }
                }
                revokedFingerprints.formUnion(revoked)
                NotificationCenter.default.post(name: LocalIdentityStore.didChange, object: self)
            } catch {
                // A failed attempt changes neither the last good catalog
                // nor the user's settings. Never log a response body.
            }
        }
        inFlight = task
        return task
    }
}
