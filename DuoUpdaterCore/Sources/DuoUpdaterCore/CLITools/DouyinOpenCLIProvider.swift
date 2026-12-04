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
    static let module = "code.byted.org/open/douyin-open-cli"

    private let directories: [String]
    private let session: URLSession

    public init() {
        self.init(home: FileManager.default.homeDirectoryForCurrentUser,
                  path: ProcessInfo.processInfo.environment["PATH"] ?? "")
    }

    init(home: URL, path: String = "", session: URLSession = .updates) {
        directories = [home.appendingPathComponent(".local/bin").path]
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
        return directories.compactMap { directory in
            guard let directory = CLIToolProcesses.realpath(directory),
                  !FlyctlScanner.isOtherOwner(directory), seen.insert(directory).inserted
            else { return nil }
            let path = directory + "/douyin-open-cli"
            let executable = URL(fileURLWithPath: path)
            guard StandaloneCLIFileStamp.read(at: path) != nil,
                  let info = GoBuildInfo.read(at: executable),
                  let main = Self.mainModule(in: info)
            else { return nil }
            return DouyinOpenCLIInstall(path: path, version: main.builtVersion.flatMap(Self.stableVersion),
                                        source: Self.source(in: directory))
        }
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
        guard fd >= 0 else { return errno == ENOENT ? .noReceipt : .other }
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
                     withheld: CLIToolWithheld? = nil, command: CLIToolCommand? = nil) -> CLIToolStatus {
            CLIToolStatus(kind: .douyinOpenCLI, path: install.path, installedVersion: install.version?.description,
                          latestVersion: latest?.description, channel: nil, state: state, oneClick: nil,
                          withheld: withheld, note: nil, manualCommand: command, detail: .douyinOpenCLI(install))
        }

        guard let installed = install.version else { return verdict(.unknown, withheld: .versionUnreadable) }
        guard install.source != .other else { return verdict(.unknown, withheld: .unsupportedInstaller) }
        guard let latest else { return verdict(.unknown, withheld: .channelUnreadable) }
        if installed == latest { return verdict(.upToDate, latest: latest) }
        if installed > latest { return verdict(.ahead, latest: latest) }
        guard install.source == .official else {
            return verdict(.updateAvailable, latest: latest, withheld: .unsupportedInstaller)
        }
        // The native updater replaces both the binary and its managed Skill.
        let command = CLIToolCommand(executable: install.path, arguments: ["self", "update"], pathPrefix: nil,
                                     shellLine: NvmCheck.shellQuoted(install.path) + " self update")
        return verdict(.updateAvailable, latest: latest, withheld: .ownUpgrade, command: command)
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

        guard data.count <= 4096, let response = try? JSONDecoder().decode(Envelope.self, from: data),
              response.err_no == 0
        else { return nil }
        return stableVersion(response.data.latest_version.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func latestVersion() async throws -> NpmVersion? {
        var request = URLRequest(url: Self.versionURL, cachePolicy: URLRequest.versionFeedCachePolicy, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.countedData(for: request, purpose: .versionCheck)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.decodeLatest(data)
    }

    public func update(
        _ status: CLIToolStatus, progress: @escaping @Sendable (String) -> Void
    ) async -> CLIToolUpdateOutcome {
        .notOffered
    }

    public func releaseNotes(for status: CLIToolStatus, force: Bool) async throws -> Changelog {
        throw CLIToolReleaseNotesError.noSections
    }
}
