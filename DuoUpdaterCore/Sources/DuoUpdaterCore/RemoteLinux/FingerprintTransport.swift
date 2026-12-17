import Foundation

/// The feed receives only public repository paths. Refuse redirects, credentials and cookies.
private final class FingerprintSession: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            ? (.performDefaultHandling, nil) : (.cancelAuthenticationChallenge, nil)
    }
}

enum FingerprintTransport {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = ["User-Agent": "DuoUpdater-Catalog/1", "Accept": "application/json"]
        return URLSession(configuration: config, delegate: FingerprintSession(), delegateQueue: nil)
    }()

    static func fetch(_ path: String, limit: Int) async throws -> Data? {
        let base = "https://catalog.duoupdater.app/v1/"
        guard let url = URL(string: base + path) else { throw FingerprintTrust.invalid }
        let request = URLRequest(url: url, cachePolicy: URLRequest.versionFeedCachePolicy)
        let (stream, response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        return try await read(stream, response: response, url: url, limit: limit)
    }

    static func read<Bytes: AsyncSequence>(_ stream: Bytes, response: URLResponse, url: URL,
                                           limit: Int) async throws -> Data? where Bytes.Element == UInt8 {
        guard let http = response as? HTTPURLResponse, http.url == url else { throw FingerprintTrust.invalid }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200, http.expectedContentLength <= limit else { throw FingerprintTrust.invalid }
        var data = Data()
        for try await byte in stream {
            if data.count.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard data.count < limit else { throw FingerprintTrust.invalid }
            data.append(byte)
        }
        return data
    }
}
