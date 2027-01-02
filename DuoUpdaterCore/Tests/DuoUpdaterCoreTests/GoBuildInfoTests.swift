import Testing
import Foundation
@testable import DuoUpdaterCore

/// Go's build info, from the bytes up: the section format, where `MachOImports`
/// finds the section, and the `.mygo` verdict and version built on it.
///
/// Every image here is written by the test, so nothing depends on a Go toolchain
/// or on what is installed. The shapes are the ones a real MyGo app has, checked
/// against `go version -m` on demo apps built with mygo v0.2.14 and Go 1.27.1:
/// one `__go_buildinfo` section in `__DATA`, the inline (1.18+) layout, and the
/// module list framed by `cmd/go`'s two sentinels — which are not valid UTF-8.

/// `cmd/go/internal/modload.infoStart` and `infoEnd`, byte for byte.
private let infoStart: [UInt8] = hex("3077af0c9274080241e1c107e6d618e6")
private let infoEnd: [UInt8] = hex("f932433186182072008242104116d8f2")

struct ImgCLIInstallOwnershipTests {
    @Test func sharedGoBinKeepsOfficialAndModuleInstallsOnTheirOwnUpdatePaths() async throws {
        let files = FileManager.default
        let temporary = files.temporaryDirectory.resolvingSymlinksInPath()
        let home = temporary.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: home) }

        let bin = home.appendingPathComponent(".local/bin")
        let environment = home.appendingPathComponent("Library/Application Support/go/env")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        try files.createDirectory(at: environment.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("GOBIN=\(bin.path)\n".utf8).write(to: environment)

        let binary = bin.appendingPathComponent("img-cli")
        let module = "github.com/djyde/img-cli"
        let moduleInfo = "path\t\(module)/cmd/img-cli\nmod\t\(module)\tv0.2.0\n"
        func writeBinary(_ modinfo: String) throws {
            try image(buildInfo: section(modinfo: modinfo)).write(to: binary, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        }

        let standalone = GoReleaseCLIProvider(.imgCLI, home: home)
        let managed = GoAdapter(home: home)
        try writeBinary(moduleInfo + "build\tvcs.modified=false\n")
        #expect(await standalone.scan().map(\.path) == [binary.path])
        #expect(await managed.scan().items.isEmpty)

        try writeBinary(moduleInfo)
        #expect(await standalone.scan().isEmpty)
        #expect(await managed.scan().items.map(\.installPath) == [binary.path])

        try writeBinary(moduleInfo + "build\tvcs.modified=false\n")
        let goBin = home.appendingPathComponent("go/bin")
        try files.createDirectory(at: goBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: bin, to: goBin)
        try files.createSymbolicLink(at: bin, withDestinationURL: goBin)
        try Data("GOBIN=\(goBin.path)\n".utf8).write(to: environment)
        #expect(await standalone.scan().map(\.path) == [binary.path])
        #expect(await managed.scan().items.isEmpty)
    }
}

struct GoReleaseCLICommandTests {
    @Test(arguments: [GoReleaseCLI.Tool.imgCLI, .geminiAPI])
    func installerCommandTargetsTheCheckedCopy(_ tool: GoReleaseCLI.Tool) async throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: home) }
        let bin = home.appendingPathComponent("it's a bin")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        let binary = bin.appendingPathComponent(tool.executable)
        let module = "github.com/" + tool.repository
        let modinfo = "path\t\(module)/cmd/\(tool.executable)\nmod\t\(module)\tv0.2.0\n"
            + "build\tvcs.modified=false\nbuild\t-ldflags=\"-X main.version=0.2.0\"\n"
        let cpu: UInt32 = tool == .geminiAPI ? 0x0100_0007 : 0x0100_000c
        try image(buildInfo: section(modinfo: modinfo), cpu: cpu).write(to: binary)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let asset = try #require(tool.assetName(for: tool == .geminiAPI ? .x86_64 : .arm64))
        let digest = String(repeating: "a", count: 64)
        let release = GoReleaseCLI(tool: tool, fetch: { _, _, _, _ in
            Data(#"{"tag_name":"v0.2.1","draft":false,"prerelease":false,"assets":[{"name":"\#(asset)","digest":"sha256:\#(digest)"}]}"#.utf8)
        })
        let provider = GoReleaseCLIProvider(release: release, home: home, customDirectory: bin.path)
        let row = try #require(await provider.check().statuses.first { $0.path == binary.path })
        let quoted = #"'\#(home.path)/it'\''s a bin'"#
        let expected = switch tool {
        case .imgCLI:
            "curl -fsSL https://img-cli.dev/install.sh | IMG_CLI_INSTALL_DIR=\(quoted) IMG_CLI_VERSION=v0.2.1 IMG_CLI_DOWNLOAD_URL= bash"
        case .geminiAPI:
            "curl -fsSL https://raw.githubusercontent.com/google-gemini/gemini-api-cli/main/scripts/install.sh | GEMINI_INSTALL_DIR=\(quoted) GEMINI_VERSION=v0.2.1 arch -x86_64 /bin/bash"
        }
        #expect(row.oneClick?.display == expected)
    }
}

struct DouyinOpenCLIProviderTests {
    @Test func scansDefaultAndCustomInstallsWithoutExecutingTheBinary() async throws {
        let files = FileManager.default
        let temporary = try #require(CLIToolProcesses.realpath(files.temporaryDirectory.path))
        let home = URL(fileURLWithPath: temporary, isDirectory: true).appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: home) }
        let standard = home.appendingPathComponent(".local/bin")
        let system = home.appendingPathComponent("usr/local/bin")
        let custom = home.appendingPathComponent("custom bin")
        let foreign = home.appendingPathComponent("foreign")
        let keg = home.appendingPathComponent("Cellar/douyin-open-cli/1.0.2/bin")
        let alias = home.appendingPathComponent("links")
        let brewAlias = home.appendingPathComponent("brew links")
        let module = DouyinOpenCLIProvider.module
        for (directory, package) in [(standard, module + "/cmd/douyin-open-cli"),
                                     (system, module + "/cmd/douyin-open-cli"),
                                     (custom, module + "/cmd/douyin-open-cli"),
                                     (keg, module + "/cmd/douyin-open-cli"),
                                     (foreign, module + "/cmd/other")] {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let binary = directory.appendingPathComponent("douyin-open-cli")
            let modinfo = "path\t\(package)\nmod\t\(module)\tv1.0.2\t\n"
            try image(buildInfo: section(modinfo: modinfo)).write(to: binary)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        }

        let receipt = "\(DouyinOpenCLIProvider.releaseBase)\n\(home.path)/skills\n"
        try Data(receipt.utf8).write(to: standard.appendingPathComponent(".douyin-open-cli-install"))
        let systemReceipt = system.appendingPathComponent(".douyin-open-cli-install")
        try Data(receipt.utf8).write(to: systemReceipt)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: systemReceipt.path)
        for (directory, target) in [(alias, custom), (brewAlias, keg)] {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try files.createSymbolicLink(at: directory.appendingPathComponent("douyin-open-cli"),
                                         withDestinationURL: target.appendingPathComponent("douyin-open-cli"))
        }
        let path = "\(standard.path):\(alias.path):\(brewAlias.path):\(foreign.path)"
        let provider = DouyinOpenCLIProvider(home: home, path: path,
                                             systemBin: system.path)
        let sightings = await provider.scan()
        #expect(sightings.map(\.path) == [standard, system, custom].map { $0.appendingPathComponent("douyin-open-cli").path })
        #expect(sightings.map(\.version) == ["1.0.2", "1.0.2", "1.0.2"])
        #expect(sightings.map(\.state) == ["official", "noReceipt", "noReceipt"])

        let mirrorReceipt = "https://example.com/release\n\(home.path)/skills\n"
        try Data(mirrorReceipt.utf8).write(to: custom.appendingPathComponent(".douyin-open-cli-install"))
        let withBothPaths = DouyinOpenCLIProvider(home: home, path: path + ":\(custom.path)", systemBin: system.path)
        #expect(await withBothPaths.scan().map(\.state) == ["official", "noReceipt", "other"])
    }

    @Test func decodesTheVendorVersionOnlyOnSuccess() {
        func decode(version: String, code: Int = 0) -> NpmVersion? {
            DouyinOpenCLIProvider.decodeLatest(
                Data(#"{"err_no":\#(code),"data":{"latest_version":"\#(version)"}}"#.utf8))
        }

        #expect(decode(version: "1.0.3") == NpmVersion("1.0.3"))
        #expect(decode(version: "2.0.0") == NpmVersion("2.0.0"))
        #expect(decode(version: "1.0.3", code: 1) == nil)
        #expect(decode(version: "1.0.3-beta.1") == nil)
        #expect(decode(version: "01.0.3") == nil)
        #expect(decode(version: "1.0.3" + String(repeating: " ", count: 4096)) == nil)
    }

    @Test func olderOfficialInstallsPointToTheGuideWithoutAnExecutableCommand() async throws {
        let path = "/fixture/it's a prefix/bin/douyin-open-cli"
        let install = DouyinOpenCLIInstall(path: path, version: NpmVersion("1.0.2"), source: .official)
        let status = DouyinOpenCLIProvider.status(install, latest: NpmVersion("1.0.3"))
        #expect(status.state == .updateAvailable)
        #expect(status.withheld == .ownUpgrade)
        #expect(status.note?.contains(DouyinOpenCLIProvider.installationGuide.absoluteString) == true)
        #expect(status.commandToCopy == nil)
        #expect(!status.joinsUpdateAll)
        #expect(await DouyinOpenCLIProvider().update(status, progress: { _ in }) == .notOffered)
        #expect(try await DouyinOpenCLIProvider().releaseNotes(for: status, force: false).entries.isEmpty)
        #expect(DouyinOpenCLIProvider.status(install, latest: NpmVersion("1.0.2")).state == .upToDate)
        #expect(DouyinOpenCLIProvider.status(install, latest: NpmVersion("1.0.1")).state == .ahead)
        #expect(DouyinOpenCLIProvider.status(install, latest: nil).withheld == .channelUnreadable)

        let unmanaged = DouyinOpenCLIInstall(path: path, version: install.version, source: .noReceipt)
        #expect(DouyinOpenCLIProvider.status(unmanaged, latest: NpmVersion("1.0.3")).commandToCopy == nil)
        let custom = DouyinOpenCLIInstall(path: path, version: install.version, source: .other)
        #expect(DouyinOpenCLIProvider.status(custom, latest: NpmVersion("1.0.3")).state == .unknown)
    }
}

private func hex(_ string: String) -> [UInt8] {
    var bytes: [UInt8] = []
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        bytes.append(UInt8(string[index..<next], radix: 16)!)
        index = next
    }
    return bytes
}

/// The modinfo of the web template's demo app, as `go version -m` printed it.
private let demoModinfo = """
    path\tweb-demo
    mod\tweb-demo\t(devel)\t
    dep\tgithub.com/ebitengine/purego\tv0.11.1\th1:2zpWRSQNVKN4eKsKO9eM1ILDgWfYMY9GwqRmK6XeQ/0=
    dep\tgithub.com/egoist/mygo\tv0.2.14\th1:9ZMOatDNWkyZpdXV+sStLE+SKM4u4ugn8oRNToYm1BI=
    build\t-buildmode=exe
    build\tCGO_ENABLED=0
    build\tGOOS=darwin

    """

/// A `__go_buildinfo` section: the 32-byte header, then the Go version and the
/// framed module list as uvarint-length-prefixed strings.
private func section(
    goVersion: String = "go1.27.1", modinfo: String = demoModinfo,
    flags: UInt8 = 0x2, framed: Bool = true
) -> Data {
    var bytes: [UInt8] = [0xff] + Array(" Go buildinf:".utf8) + [8, flags]
    bytes += [UInt8](repeating: 0, count: 16)
    func append(_ payload: [UInt8]) {
        var length = UInt64(payload.count)
        repeat {
            var byte = UInt8(length & 0x7f)
            length >>= 7
            if length != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while length != 0
        bytes += payload
    }
    append(Array(goVersion.utf8))
    append(framed ? infoStart + Array(modinfo.utf8) + infoEnd : Array(modinfo.utf8))
    return Data(bytes)
}

/// A thin 64-bit Mach-O with an optional __TEXT segment for the MyGo feed.
private func image(
    buildInfo: Data?, cpu: UInt32 = 0x0100_000c, pcln: Data? = nil, rodata: Data? = nil
) -> Data {
    let sections = (buildInfo == nil ? 1 : 2) + (pcln == nil ? 0 : 1)
    let commandSize = 72 + 80 * sections
    let headerSize = 32
    let textCommandSize = rodata == nil ? 0 : 72 + 80
    let dataOffset = UInt32(headerSize + commandSize + textCommandSize)
    let dataSize = (buildInfo?.count ?? 0) + (pcln?.count ?? 0)

    var file = Data()
    file.le32(0xfeed_facf, cpu, 0, 2, rodata == nil ? 1 : 2, UInt32(commandSize + textCommandSize), 0, 0)
    file.le32(0x19, UInt32(commandSize))
    file.name("__DATA")
    file.le64(0, 0, UInt64(dataOffset), UInt64(dataSize))
    file.le32(3, 3, UInt32(sections), 0)
    func sectionHeader(_ name: String, segment: String = "__DATA", offset: UInt32, size: Int) {
        file.name(name)
        file.name(segment)
        file.le64(0, UInt64(size))
        file.le32(offset, 3, 0, 0, 0, 0, 0, 0)
    }
    // A decoy first, so the reader has to pick the section by name.
    sectionHeader("__data", offset: dataOffset, size: 0)
    if let buildInfo {
        sectionHeader("__go_buildinfo", offset: dataOffset, size: buildInfo.count)
    }
    if let pcln {
        sectionHeader("__gopclntab", offset: dataOffset + UInt32(buildInfo?.count ?? 0), size: pcln.count)
    }
    if let rodata {
        let offset = dataOffset + UInt32(dataSize)
        file.le32(0x19, UInt32(textCommandSize))
        file.name("__TEXT")
        file.le64(0, 0, UInt64(offset), UInt64(rodata.count))
        file.le32(5, 5, 1, 0)
        sectionHeader("__rodata", segment: "__TEXT", offset: offset, size: rodata.count)
    }
    if let buildInfo { file.append(buildInfo) }
    if let pcln { file.append(pcln) }
    if let rodata { file.append(rodata) }
    return file
}

/// A universal file with the image as its arm64 slice, behind an x86_64 slice
/// that carries no build info — so a reader that ignored the slice offset, or
/// parsed the first slice, finds nothing.
private func fat(_ arm64: Data) -> Data {
    let alignment = 0x4000
    let intel = image(buildInfo: nil)
    var file = Data()
    func be(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { file.append(contentsOf: $0) } }
    be(0xcafe_babe); be(2)
    be(0x0100_0007); be(0); be(UInt32(alignment)); be(UInt32(intel.count)); be(14)
    be(0x0100_000c); be(0); be(UInt32(2 * alignment)); be(UInt32(arm64.count)); be(14)
    file.append(Data(count: alignment - file.count)); file.append(intel)
    file.append(Data(count: 2 * alignment - file.count)); file.append(arm64)
    return file
}

private extension Data {
    mutating func le32(_ words: UInt32...) {
        for word in words { Swift.withUnsafeBytes(of: word.littleEndian) { append(contentsOf: $0) } }
    }
    mutating func le64(_ words: UInt64...) {
        for word in words { Swift.withUnsafeBytes(of: word.littleEndian) { append(contentsOf: $0) } }
    }
    /// A 16-byte, NUL-padded Mach-O name field.
    mutating func name(_ value: String) {
        append(contentsOf: Array(value.utf8) + [UInt8](repeating: 0, count: 16 - value.utf8.count))
    }
}

private struct Scratch {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZZFixture-gobuildinfo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    func write(_ data: Data, to relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    /// A bundle with nothing in it but this executable and a plist naming it —
    /// which is all a MyGo app ships, give or take an icon.
    func app(_ executable: Data) throws -> URL {
        let bundle = root.appendingPathComponent("Demo-\(UUID().uuidString).app")
        _ = try write(executable, to: "\(bundle.lastPathComponent)/Contents/MacOS/demo")
        _ = try write(
            PropertyListSerialization.data(
                fromPropertyList: ["CFBundleExecutable": "demo", "CFBundleIdentifier": "com.example.demo",
                                   "CFBundleShortVersionString": "0.1.0"],
                format: .xml, options: 0),
            to: "\(bundle.lastPathComponent)/Contents/Info.plist")
        return bundle
    }
}

// MARK: - The section format

@Test func readsTheModuleListOfARealMyGoApp() throws {
    let info = try #require(GoBuildInfo.parse(section: section()))
    #expect(info.goVersion == "go1.27.1")
    #expect(info.main == .init(path: "web-demo", version: "(devel)", replacement: nil))
    #expect(info.dependencies.map(\.path) == ["github.com/ebitengine/purego", "github.com/egoist/mygo"])
    let mygo = try #require(info.module(AppRuntimeDetector.myGoModule))
    #expect(mygo.version == "v0.2.14")
    #expect(mygo.builtVersion == "0.2.14")
}

/// The sentinels are what a decode-then-strip reader trips on: each of their
/// invalid bytes becomes a three-byte U+FFFD, the newline the framing check
/// looks for moves, and the first line comes out glued to garbage.
///
/// In a real app that first line is `path`, which nothing here reads — so the
/// demo's modinfo cannot tell a working strip from a missing one (a mutation
/// removing it passed). A list that opens with the module line itself can, and
/// is one `runtime/debug.ParseBuildInfo` accepts.
@Test func stripsTheFramingBeforeDecodingIt() throws {
    let opensWithMyGo = """
        dep\tgithub.com/egoist/mygo\tv0.2.14\th1:x=
        build\tGOOS=darwin

        """
    let info = try #require(GoBuildInfo.parse(section: section(modinfo: opensWithMyGo)))
    #expect(info.module(AppRuntimeDetector.myGoModule)?.builtVersion == "0.2.14")
    // Unframed modinfo (no sentinels) is read as it stands.
    #expect(GoBuildInfo.parse(section: section(framed: false))?.module(AppRuntimeDetector.myGoModule) != nil)
}

@Test func theCompiledVersionIsTheReplacementsWhenThereIsOne() throws {
    let local = GoBuildInfo.parse(goVersion: "go1.27.1", modinfo: """
        dep\tgithub.com/egoist/mygo\tv0.2.14\th1:x=
        =>\t../mygo\t(devel)\t

        """)
    let localMyGo = try #require(local.module(AppRuntimeDetector.myGoModule))
    #expect(localMyGo.replacement == .init(path: "../mygo", version: "(devel)"))
    #expect(localMyGo.builtVersion == nil)

    let fork = GoBuildInfo.parse(goVersion: "go1.27.1", modinfo: """
        dep\tgithub.com/egoist/mygo\tv0.2.14\th1:x=
        =>\tgithub.com/someone/mygo\tv0.3.0\th1:y=
        dep\tgolang.org/x/image\tv0.46.0\th1:z=

        """)
    #expect(fork.module(AppRuntimeDetector.myGoModule)?.builtVersion == "0.3.0")
    // The replacement attaches to the line before it and nothing after.
    #expect(fork.module("golang.org/x/image")?.replacement == nil)
}

/// An example built inside MyGo's own repository has MyGo as its main module.
@Test func mygoAsTheMainModuleCounts() throws {
    let info = GoBuildInfo.parse(goVersion: "go1.27.1", modinfo: """
        path\tgithub.com/egoist/mygo/examples/hello
        mod\tgithub.com/egoist/mygo\t(devel)\t

        """)
    let mygo = try #require(info.module(AppRuntimeDetector.myGoModule))
    #expect(mygo.builtVersion == nil)
}

/// `runtime/debug.ParseBuildInfo` reads only newline-terminated lines.
@Test func anUnterminatedLastLineIsNotAModule() {
    let info = GoBuildInfo.parse(goVersion: "go1.27.1", modinfo: "dep\tgithub.com/egoist/mygo\tv0.2.14\th1:x=")
    #expect(info.module(AppRuntimeDetector.myGoModule) == nil)
}

@Test func refusesWhatIsNotTheInlineLayout() {
    var badMagic = section()
    badMagic[3] = UInt8(ascii: "X")
    #expect(GoBuildInfo.parse(section: badMagic) == nil)
    // Pre-1.18: pointers into the data segment instead of inline strings.
    #expect(GoBuildInfo.parse(section: section(flags: 0)) == nil)
    // A length that runs past the end of the section.
    #expect(GoBuildInfo.parse(section: section().prefix(40)) == nil)
    #expect(GoBuildInfo.parse(section: Data(count: 31)) == nil)
}

// MARK: - Finding the section

@Test func findsTheSectionInAThinImage() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let url = try scratch.write(image(buildInfo: section()), to: "thin")
    let range = try #require(MachOImports.loadCommands(at: url)?.goBuildInfo)
    #expect(range.size == UInt64(section().count))
    #expect(GoBuildInfo.read(at: url)?.module(AppRuntimeDetector.myGoModule)?.builtVersion == "0.2.14")
}

/// `darwin/universal` is one of `mygo build`'s targets. Section offsets count
/// from the slice, so the slice's own offset has to be added.
@Test func findsTheSectionInTheArm64SliceOfAUniversalImage() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let url = try scratch.write(fat(image(buildInfo: section())), to: "fat")
    let range = try #require(MachOImports.loadCommands(at: url)?.goBuildInfo)
    #expect(range.offset > 0x8000)
    #expect(GoBuildInfo.read(at: url)?.module(AppRuntimeDetector.myGoModule)?.builtVersion == "0.2.14")
}

@Test func anImageGoDidNotLinkHasNoSection() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let url = try scratch.write(image(buildInfo: nil), to: "plain")
    #expect(try #require(MachOImports.loadCommands(at: url)).goBuildInfo == nil)
    #expect(GoBuildInfo.read(at: url) == nil)
}

// MARK: - The verdict

private let appKit = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
private let coreFoundation = "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation"

private func detect(
    _ bundle: URL, libraries: Set<String>?, goBuildInfo: GoBuildInfo?
) -> AppRuntime? {
    AppRuntimeDetector.detect(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "demo"],
        linkedLibraries: { _ in libraries }, carriesTauriCrate: { _ in false },
        goBuildInfo: { _ in goBuildInfo })
}

private let myGoApp = GoBuildInfo.parse(goVersion: "go1.27.1", modinfo: demoModinfo)
/// A Go app that is not MyGo — Ollama's shape: Go, cgo, links AppKit.
private let otherGoApp = GoBuildInfo.parse(goVersion: "go1.26.0", modinfo: """
    mod\tgithub.com/ollama/ollama\t(devel)\t

    """)

/// What a MyGo app links — and why no link rule could have named it.
@Test func aMyGoBinaryReadsAsMyGo() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try scratch.app(Data())
    #expect(detect(bundle, libraries: [coreFoundation], goBuildInfo: myGoApp) == .mygo)
    // Without the module list the same bundle is unlabelled, as it was before.
    #expect(detect(bundle, libraries: [coreFoundation], goBuildInfo: otherGoApp) == nil)
    #expect(detect(bundle, libraries: [coreFoundation], goBuildInfo: nil) == nil)
}

/// Wails, read the same way: Tiny RDM's shape (v2) and magpie's (v3), plus v1,
/// whose module path had no major-version suffix.
@Test func aWailsBinaryReadsAsWails() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try scratch.app(Data())
    for module in ["github.com/wailsapp/wails/v2", "github.com/wailsapp/wails/v3", "github.com/wailsapp/wails"] {
        let info = GoBuildInfo.parse(goVersion: "go1.25.0", modinfo: """
            path\tgithub.com/example/app
            mod\tgithub.com/example/app\t(devel)\t
            dep\t\(module)\tv2.12.0\th1:x=

            """)
        #expect(detect(bundle, libraries: [appKit], goBuildInfo: info) == .wails, "\(module)")
    }
    // A sibling module of the same organisation is not the framework.
    let mimetype = GoBuildInfo.parse(goVersion: "go1.25.0", modinfo: """
        mod\tgithub.com/example/app\t(devel)\t
        dep\tgithub.com/wailsapp/mimetype\tv1.4.1\th1:x=

        """)
    #expect(detect(bundle, libraries: [appKit], goBuildInfo: mimetype) == .native)
}

/// Ahead of the link rules, so a MyGo app that does link AppKit — cgo through
/// some dependency — is still MyGo, while another Go app linking AppKit stays
/// native.
@Test func theModuleListOutranksTheLinkRules() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try scratch.app(Data())
    #expect(detect(bundle, libraries: [appKit], goBuildInfo: myGoApp) == .mygo)
    #expect(detect(bundle, libraries: [appKit], goBuildInfo: otherGoApp) == .native)
}

/// A runtime the bundle ships wins over one compiled in: an Electron app with a
/// Go launcher that happened to link MyGo is still drawing with Electron.
@Test func aBundledRuntimeOutranksTheModuleList() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try scratch.app(Data())
    try DesktopFixture.electron(in: bundle, executable: "demo", commands: [.loadDylib(coreFoundation)])
    #expect(AppRuntimeDetector.detect(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "demo"],
        goBuildInfo: { _ in myGoApp }) == .electron)
}

@Test func aLinkedChildCanOnlyVetoTheMyGoFeedWithACompetingPackage() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try scratch.app(image(buildInfo: section()))
    let child = bundle.appendingPathComponent("Contents/MacOS/Optional.app")
    let other = try scratch.app(MachO.image([.loadDylib(appKit)]))
    let fm = FileManager.default
    let scanner = AppScanner(locations: [], testflight: TestFlightInventory(macRows: []))
    #expect(scanner.readApp(at: other)?.runtime == .native)
    try fm.copyItem(at: other, to: child)
    #expect(AppRuntimeDetector.permitsBundledFeed(at: bundle))
    try fm.removeItem(at: child)
    try fm.createSymbolicLink(at: child, withDestinationURL: other)
    #expect(AppRuntimeDetector.permitsBundledFeed(at: bundle))
    try DesktopFixture.electron(in: other, executable: "demo")
    #expect(scanner.readApp(at: other)?.runtime == .electron)
    #expect(!AppRuntimeDetector.permitsBundledFeed(at: bundle))
    #expect(scanner.readApp(at: bundle)?.runtime == .mygo)
    #expect(RuntimeVersion.read(.mygo, bundleAt: bundle, scanningBinaries: false) == "0.2.14")
}

/// An unreadable executable ends the enquiry before any binary-read rule, this
/// one included — the detector's long-standing fail-closed point.
@Test func anUnreadableExecutableIsNotMyGo() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try scratch.app(Data())
    #expect(detect(bundle, libraries: nil, goBuildInfo: myGoApp) == nil)
}

/// The production path end to end: a bundle on disk whose executable is a Go
/// image, read by the default readers, and the version the detail popover shows.
@Test func theProductionReadersAgreeOnAnImageOnDisk() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try scratch.app(image(buildInfo: section()))
    let reading = AppRuntimeDetector.read(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "demo"])
    #expect(reading.runtime == .mygo)
    #expect(RuntimeVersion.read(.mygo, bundleAt: bundle, scanningBinaries: false) == "0.2.14")

    let scanned = try #require(AppScanner(locations: [], testflight: TestFlightInventory(macRows: [])).readApp(at: bundle))
    #expect(scanned.runtime == .mygo)
}

/// Include a source-path decoy after the function names and read the selected
/// slice through the production module and function readers.
private func goImage(_ modules: [String], names: [String], decoy: String = "", rodata: Data? = nil,
                     versions: [String: String] = [:]) -> Data {
    let records = modules.map { "dep\t\($0)\t\(versions[$0] ?? "v1.2.3")\n" }.joined()
    let table = Data((["runtime.main"] + names + [""]).joined(separator: "\0").utf8)
    var pcln = Data()
    pcln.le32(0xffff_fff1, 0x0804_0000)
    pcln.le64(0, 0, 0, 72, UInt64(72 + table.count), 0, 0, 0)
    pcln.append(table)
    pcln.append(Data("\0\(decoy)\0".utf8))
    return fat(image(buildInfo: section(modinfo: records), pcln: pcln, rodata: rodata))
}

private func goVerdict(_ modules: [String], names: [String], decoy: String = "") throws -> AppRuntime? {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try scratch.app(goImage(modules, names: names, decoy: decoy))
    return AppRuntimeDetector.read(
        bundleAt: bundle, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "demo"]).runtime
}

@Test func goDesktopFrameworksRequireTheModuleAndCompleteEntryName() throws {
    let cases: [(String, String, AppRuntime)] = [
        ("github.com/nsgo-dev/nsgo", "/internal/platform/macos.Run", .nsgo),
        ("fyne.io/fyne/v2", "/app.(*fyneApp).Run", .fyne),
        ("fyne.io/fyne/v2", "/internal/driver/glfw.(*window).ShowAndRun", .fyne),
        ("gioui.org", "/app.Main", .gio),
        ("gioui.org", "/app.osMain", .gio),
    ]
    for (module, suffix, expected) in cases {
        let name = module + suffix
        #expect(try goVerdict([module], names: [name]) == expected)
        #expect(try goVerdict([module], names: ["fork/" + name, name + ".func1"], decoy: name) == nil)
        #expect(try goVerdict([module + "/helper"], names: [name]) == nil)
    }
}

@Test func goDesktopFrameworksResolveOnlyOneLinkedLoop() throws {
    let mygo = "github.com/egoist/mygo"
    let wails = "github.com/wailsapp/wails/v2"
    let modules = [mygo, wails, "gioui.org"]
    let mygoRun = mygo + ".(*Application).Run"
    let wailsRun = wails + ".Run"
    #expect(try goVerdict(modules, names: [mygoRun]) == .mygo)
    #expect(try goVerdict(modules, names: [wailsRun]) == .wails)
    #expect(try goVerdict(modules, names: ["gioui.org/app.Main"]) == .gio)
    #expect(try goVerdict(modules, names: [mygoRun, wailsRun]) == nil)
    #expect(try goVerdict(modules, names: []) == nil)
    for (path, entry) in [
        ("github.com/wailsapp/wails", ".(*App).Run"),
        ("github.com/wailsapp/wails/v3", "/pkg/application.(*App).Run"),
    ] {
        #expect(try goVerdict([mygo, path], names: [path + entry]) == .wails)
        #expect(try goVerdict([mygo, path], names: [mygoRun, path + entry]) == nil)
    }
}

@Test func wailsVersionFollowsTheLinkedApplicationModule() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let v1 = "github.com/wailsapp/wails"
    let v2 = v1 + "/v2"
    let v3 = v1 + "/v3"
    let mygo = AppRuntimeDetector.myGoModule
    let direct = v2 + "/pkg/application.(*Application).Run"
    let run = v3 + "/pkg/application.(*App).Run"
    let versions = [v2: "v2.10.1", v3: "v3.0.0-alpha.7"]
    let cases: [([String], [String], AppRuntime?, String?)] = [
        ([v2], [], .wails, "2.10.1"),
        ([v2, v3, mygo], [v2 + "/pkg/logger.New", mygo + ".IsDev", run], .wails, "3.0.0-alpha.7"),
        ([v1, v2], [direct], .wails, "2.10.1"),
        ([v1, v2], [direct, v2 + ".Run"], .wails, "2.10.1"),
        ([v1, v3], [v1 + ".(*App).Run"], .wails, "1.2.3"),
        ([v2, v3], [direct, run], .wails, nil),
        ([v2, v3], [], nil, nil),
        ([v2, mygo], [direct, mygo + ".(*Application).Run"], nil, nil),
    ]
    for (modules, names, runtime, version) in cases {
        let bundle = try scratch.app(goImage(modules, names: names, versions: versions))
        let result = AppRuntimeDetector.read(
            bundleAt: bundle, isiOSAppOnMac: false, infoPlist: ["CFBundleExecutable": "demo"])
        #expect(result.runtime == runtime, "\(names)")
        #expect(RuntimeVersion.read(.wails, bundleAt: bundle, scanningBinaries: false) == version, "\(names)")
    }
}

@Test func goReadsKeepTheOriginalImageAndDiscardItsFeedAfterReplacement() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let mygo = "github.com/egoist/mygo"
    let wails = "github.com/wailsapp/wails/v2"
    let key = Data(repeating: 7, count: 32).base64EncodedString()
    let feed = "https://example.com/demo/update-darwin-arm64.json"
    let rodata = Data("\(feed)\0\(key)\0".utf8)
    let original = goImage([mygo, wails], names: [mygo + ".(*Application).Run"], rodata: rodata)
    let bundle = try scratch.app(original)
    let url = bundle.appendingPathComponent("Contents/MacOS/demo")
    let pinned = try #require(RuntimeImage(url))
    let info = try #require(pinned.goBuildInfo)
    #expect(AppRuntimeDetector.goRuntime(info, image: pinned) == .mygo)
    #expect(MyGoUpdateConfig.read(bundleAt: bundle) == MyGoUpdateConfig(feed: feed, publicKey: key))
    #expect(pinned.myGoUpdate?.feed == feed)

    // Both have valid config bytes. Only the original resolves to MyGo.
    let replacement = goImage([mygo, wails, "gioui.org"], names: [wails + ".Run"], rodata: rodata)
    try replacement.write(to: url, options: .atomic)
    let fresh = try #require(RuntimeImage(url))
    let updated = try #require(fresh.goBuildInfo)
    #expect(updated != info)
    #expect(AppRuntimeDetector.goRuntime(updated, image: fresh) == .wails)
    #expect(MyGoUpdateConfig.read(bundleAt: bundle) == nil)
    #expect(pinned.goBuildInfo == info)
    #expect(AppRuntimeDetector.goRuntime(info, image: pinned) == .mygo)
    #expect(pinned.myGoUpdate == nil)
}

@Test func staleGoDetailsRequireTheCurrentExecutableToOwnTheVersion() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let scanner = AppScanner(locations: [], testflight: TestFlightInventory(macRows: []))
    let wails = "github.com/wailsapp/wails/v2"
    let mygo = "github.com/egoist/mygo"
    let cases: [(AppRuntime, String, String)] = [
        (.nsgo, "github.com/nsgo-dev/nsgo", "/internal/platform/macos.Run"),
        (.fyne, "fyne.io/fyne/v2", "/app.(*fyneApp).Run"),
        (.gio, "gioui.org", "/app.Main"),
        (.mygo, mygo, ".(*Application).Run"),
        (.wails, wails, ".Run"),
    ]
    for (runtime, module, suffix) in cases {
        let other = runtime == .wails ? mygo : wails
        let otherRun = other + (other == mygo ? ".(*Application).Run" : ".Run")
        let run = module + suffix
        let original = goImage([module], names: [run])
        let bundle = try scratch.app(original)
        let url = bundle.appendingPathComponent("Contents/MacOS/demo")
        let row = try #require(scanner.readApp(at: bundle))
        let stale = try #require(row.runtime)
        #expect(stale == runtime)
        #expect(RuntimeVersion.read(stale, bundleAt: bundle, scanningBinaries: true) == "1.2.3")

        // Read before rescanning, then repeat after the full read populated the cache.
        let replacements: [([String], [String], AppRuntime?)] = [
            (runtime == .mygo || runtime == .wails ? [module, other] : [module], [], nil),
            ([module, other], [run, otherRun], nil),
            ([module, other], [otherRun], other == mygo ? .mygo : .wails),
        ]
        for (modules, names, winner) in replacements {
            try goImage(modules, names: names, versions: [other: "v2.3.4"]).write(to: url, options: .atomic)
            for scan in [false, true, false] {
                #expect(RuntimeVersion.read(stale, bundleAt: bundle, scanningBinaries: scan) == nil)
            }
            #expect(scanner.readApp(at: bundle)?.runtime == winner)
            if let winner {
                #expect(RuntimeVersion.read(winner, bundleAt: bundle, scanningBinaries: false) == "2.3.4")
            }
        }
        try original.write(to: url, options: .atomic)
        #expect(RuntimeVersion.read(stale, bundleAt: bundle, scanningBinaries: false) == "1.2.3")
        #expect(scanner.readApp(at: bundle)?.runtime == stale)
    }
}
