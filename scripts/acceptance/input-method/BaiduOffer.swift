import Foundation
import Synchronization

enum BaiduOffer {
    private enum Failure: Error { case setup, wrongOffer }
    private static let id = com_baidu_inputmethod_BaiduIM.bundleID
    private final class BaiduServer: URLProtocol, @unchecked Sendable {
        static let archive = Mutex(Data())
        static let endpoint = "https://srf.baidu.com/?c=j&e=pkg&path=/imeres/imeres/ime-res/guanwang/dl/online/BaiduIMInstaller.zip"
        static let artifact = URL(string: "https://imeresvrf.baidu.com/imeres/imeres/ime-res/guanwang/dl/online/BaiduIMInstaller.zip")!

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let data = Self.archive.withLock { $0 }
            var headers = ["Content-Length": String(data.count)]
            if request.httpMethod == "HEAD", request.url?.absoluteString == Self.endpoint {
                reply(200, headers, Data())
                return
            }
            guard request.url == Self.artifact, let range = request.value(forHTTPHeaderField: "Range"),
                  range.hasPrefix("bytes=") else {
                reply(400, [:], Data())
                return
            }
            let parts = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, let end = Int(parts[1]) else { reply(416, [:], Data()); return }
            let lower = parts[0].isEmpty ? max(0, data.count - end) : (Int(parts[0]) ?? -1)
            let upper = parts[0].isEmpty ? data.count - 1 : min(end, data.count - 1)
            guard lower >= 0, lower <= upper else { reply(416, [:], Data()); return }
            let bytes = data.subdata(in: lower..<(upper + 1))
            headers["Content-Length"] = String(bytes.count)
            headers["Content-Range"] = "bytes \(lower)-\(upper)/\(data.count)"
            reply(206, headers, bytes)
        }

        private func reply(_ status: Int, _ headers: [String: String], _ bytes: Data) {
            let response = HTTPURLResponse(url: Self.artifact, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    static func discover(_ zip: URL) async throws -> RemoteVersion {
        guard let recipe = VendorProbeRegistry.recipes.first(where: { $0.bundleID == id && $0.channel == .stable })
        else { throw Failure.setup }
        let bytes = try Data(contentsOf: zip)
        BaiduServer.archive.withLock { $0 = bytes }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BaiduServer.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        guard let remote = await VendorProbeSource(session: session).probeOutcome(recipe).remote,
              remote.shortVersion == "6.2", remote.version == "6.2.1.9", remote.requiresExactPackageVersion,
              remote.downloadURL?.absoluteString == BaiduServer.endpoint, remote.nestedArchivePath == "Contents/Resources/BaiduIM.app"
        else { throw Failure.wrongOffer }
        return remote
    }

}
