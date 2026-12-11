import Darwin
import Foundation

public struct DouyinOpenCLIInstall: Sendable, Equatable {
    enum Source: String, Sendable {
        case official
        case noReceipt
        case other
    }

    let path: String
    let version: NpmVersion?
    let source: Source
}

/// History: docs/app-audits/douyin-open-cli.md#历史与实测
public struct DouyinOpenCLIProvider: CLIToolProvider {
    public let kind: CLIToolKind = .douyinOpenCLI

    static let releaseBase = "https://lf-aihub.douyinpic.com/obj/developer/douyin-open-cli"
    static let versionURL = URL(string: "https://open.douyin.com/api/douyin/v1/cli/version/")!
    public static let installationGuide = URL(string: releaseBase + "/douyin-open-cli-installation-guide.md")!
    static let module = "code.byted.org/open/douyin-open-cli"
    private static let maxVersionResponseBytes = 4096

    private let directories: [String]
    private let session: URLSession

    public init() {
        self.init(home: FileManager.default.homeDirectoryForCurrentUser,
                  path: ProcessInfo.processInfo.environment["PATH"] ?? "",
                  systemBin: "/usr/local/bin")
    }

    init(home: URL, path: String = "", systemBin: String? = nil, session: URLSession = .updates) {
        directories = [home.appendingPathComponent(".local/bin").path] + [systemBin].compactMap { $0 }
            + path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        self.session = session
    }

    public func scan() async -> [CLIToolSighting] {
        await offCooperativePool { installations().map(sighting) }
    }

    public func check() async -> CLIToolReport {
        let installs = await offCooperativePool { installations() }
        let needsLatest = installs.contains { $0.version != nil && $0.source != .other }
        let latest = needsLatest ? try? await latestVersion() : nil
        return CLIToolReport(kind: kind, statuses: installs.map { Self.status($0, latest: latest) },
                             context: .douyinOpenCLI, sightings: installs.map(sighting))
    }

    private func installations() -> [DouyinOpenCLIInstall] {
        var seen: Set<String> = []
        let defaults = directories.map { ($0 as NSString).appendingPathComponent("douyin-open-cli") }
        return CLIScanFolders.paths(for: "douyin-open-cli", including: defaults).compactMap { candidate in
            guard let path = CLIToolProcesses.realpath(candidate),
                  !FlyctlScanner.isOtherOwner(path), seen.insert(path).inserted,
                  let main = Self.readModule(at: path)
            else { return nil }
            return DouyinOpenCLIInstall(path: path, version: main.builtVersion.flatMap(Self.stableVersion),
                                        source: Self.source(in: (path as NSString).deletingLastPathComponent))
        }
    }

    private static func readModule(at path: String) -> GoBuildInfo.Module? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, StandaloneCLIFileStamp(info) != nil,
              let buildInfo = GoBuildInfo.read(from: file)
        else { return nil }
        return mainModule(in: buildInfo)
    }

    static func mainModule(in info: GoBuildInfo) -> GoBuildInfo.Module? {
        guard info.packagePath == module + "/cmd/douyin-open-cli",
              let main = info.main, main.path == module, main.replacement == nil
        else { return nil }
        return main
    }

    private static func source(in directory: String) -> DouyinOpenCLIInstall.Source {
        let receipt = directory + "/.douyin-open-cli-install"
        let fd = open(receipt, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            // A system installer's root-owned receipt can be private even though the binary is readable.
            switch errno {
            case ENOENT, EACCES, EPERM: return .noReceipt
            default: return .other
            }
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, (1...4096).contains(info.st_size),
              let bytes = try? file.read(upToCount: 4097), bytes.count == info.st_size,
              let text = String(data: bytes, encoding: .utf8)
        else { return .other }
        let lines = text.split(separator: "\n")
        guard lines.count == 2, lines[1].hasPrefix("/"),
              lines[0] == releaseBase || lines[0] == releaseBase + "/"
        else { return .other }
        return .official
    }

    private func sighting(_ install: DouyinOpenCLIInstall) -> CLIToolSighting {
        CLIToolSighting(kind: kind, path: install.path, version: install.version?.description,
                        state: install.source.rawValue)
    }

    static func status(_ install: DouyinOpenCLIInstall, latest: NpmVersion?) -> CLIToolStatus {
        func verdict(_ state: CLIToolState, latest: NpmVersion? = nil,
                     withheld: CLIToolWithheld? = nil, note: String? = nil) -> CLIToolStatus {
            CLIToolStatus(kind: .douyinOpenCLI, path: install.path, installedVersion: install.version?.description,
                          latestVersion: latest?.description, channel: nil, state: state, oneClick: nil,
                          withheld: withheld, note: note, detail: .douyinOpenCLI(install))
        }

        guard let installed = install.version else { return verdict(.unknown, withheld: .versionUnreadable) }
        guard install.source != .other else { return verdict(.unknown, withheld: .unsupportedInstaller) }
        guard let latest else { return verdict(.unknown, withheld: .channelUnreadable) }
        if installed == latest { return verdict(.upToDate, latest: latest) }
        if installed > latest { return verdict(.ahead, latest: latest) }
        // Build metadata identifies the tool for inventory, but does not authenticate its bytes.
        return verdict(.updateAvailable, latest: latest,
                       withheld: install.source == .official ? .ownUpgrade : .unsupportedInstaller,
                       note: "Official installation and update guide: \(installationGuide.absoluteString)")
    }

    static func stableVersion(_ text: String) -> NpmVersion? {
        guard let version = NpmVersion(text), !version.isPrerelease, version.description == text else { return nil }
        return version
    }

    static func decodeLatest(_ data: Data) -> NpmVersion? {
        struct Envelope: Decodable {
            struct Release: Decodable {
                let latest_version: String
            }
            let err_no: Int
            let data: Release
        }

        guard data.count <= maxVersionResponseBytes, let response = try? JSONDecoder().decode(Envelope.self, from: data),
              response.err_no == 0
        else { return nil }
        return stableVersion(response.data.latest_version.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func latestVersion() async throws -> NpmVersion? {
        var request = URLRequest(url: Self.versionURL, cachePolicy: URLRequest.versionFeedCachePolicy, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        let (bytes, response) = try await session.countedBytes(for: request, purpose: .versionCheck)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= Self.maxVersionResponseBytes
        else { return nil }
        var body = Data()
        for try await byte in bytes {
            guard body.count < Self.maxVersionResponseBytes else { return nil }
            body.append(byte)
        }
        return Self.decodeLatest(body)
    }

    public func update(
        _ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void
    ) async -> CLIToolUpdateOutcome {
        .notOffered
    }

    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        Changelog(entries: [])
    }
}
