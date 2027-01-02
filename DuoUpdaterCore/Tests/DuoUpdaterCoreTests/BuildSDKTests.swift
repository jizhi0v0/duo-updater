import Testing
import Foundation
@testable import DuoUpdaterCore

/// Builds a thin 64-bit arm64 Mach-O header with exactly the load commands a test
/// names, so every SDK case here is a fact about bytes the test wrote — not about
/// whichever SDK the binaries on the machine running it happen to carry.
struct MachO {
    enum Command {
        /// `LC_BUILD_VERSION` with a `PLATFORM_*` code and a packed SDK.
        case buildVersion(platform: UInt32, sdk: UInt32)
        /// `LC_BUILD_VERSION` whose `cmdsize` claims less than the struct needs.
        case shortBuildVersion(platform: UInt32, sdk: UInt32)
        case versionMinMacOSX(sdk: UInt32)
        case versionMinIPhoneOS(sdk: UInt32)
        case loadDylib(String)
        case rpath(String)
    }

    static let macOS: UInt32 = 1, iOS: UInt32 = 2, catalyst: UInt32 = 6, iOSSimulator: UInt32 = 7

    static func packed(_ major: UInt32, _ minor: UInt32, _ patch: UInt32 = 0) -> UInt32 {
        major << 16 | minor << 8 | patch
    }

    static func image(_ commands: [Command], cpuType: UInt32 = 0x0100_000c,
                      importing symbol: String? = nil, ordinal: Int? = nil, weakImport: Bool = false,
                      exporting: [String] = []) -> Data {
        var body = Data()
        for command in commands {
            switch command {
            case .buildVersion(let platform, let sdk):
                body.le(0x32, 24, platform, packed(11, 0), sdk, 0)
            case .shortBuildVersion(let platform, let sdk):
                // 16 bytes: platform and minos fit, the sdk word is outside it.
                body.le(0x32, 16, platform, packed(11, 0))
                _ = sdk
            case .versionMinMacOSX(let sdk):
                body.le(0x24, 16, packed(10, 9), sdk)
            case .versionMinIPhoneOS(let sdk):
                body.le(0x25, 16, packed(9, 0), sdk)
            case .rpath(let path):
                var bytes = Array(path.utf8) + [0]
                while (12 + bytes.count) % 8 != 0 { bytes.append(0) }
                body.le(0x8000_001c, UInt32(12 + bytes.count), 12)
                body.append(contentsOf: bytes)
            case .loadDylib(let name):
                var bytes = Array(name.utf8) + [0]
                while (24 + bytes.count) % 8 != 0 { bytes.append(0) }
                body.le(0xc, UInt32(24 + bytes.count), 24, 2, packed(1, 0), packed(1, 0))
                body.append(contentsOf: bytes)
            }
        }
        var payload = Data()
        if let symbol {
            let index = ordinal ?? commands.filter { if case .loadDylib = $0 { true } else { false } }.count
            let offset = UInt32(32 + body.count + 24)
            let strings = Data(("\0" + symbol + "\0").utf8)
            body.le(2, 24, offset, 1, offset + 16, UInt32(strings.count))
            let flags: UInt32 = weakImport ? 0x0040 : 0 // N_WEAK_REF in n_desc
            payload.le(1, UInt32(index) << 24 | flags << 16 | 1, 0, 0)
            payload.append(strings)
        } else if !exporting.isEmpty {
            let offset = UInt32(32 + body.count + 24)
            var strings = Data([0])
            for name in exporting {
                payload.le(UInt32(strings.count), 0x010f, 1, 0)
                strings.append(contentsOf: (name + "\0").utf8)
            }
            body.le(2, 24, offset, UInt32(exporting.count), offset + UInt32(payload.count), UInt32(strings.count))
            payload.append(strings)
        }
        var header = Data()
        header.le(0xfeed_facf, cpuType, 0, 2, UInt32(commands.count + (payload.isEmpty ? 0 : 1)), UInt32(body.count), 0, 0)
        return header + body + payload
    }

    enum LookupForm { case page, relative, intel }
    enum SplitPath { case formatted, unbound, otherBuffer, otherDirectory }

    /// Each dlopen saves a separate handle. Only the selected handle flows
    /// into dlsym. Strings outside opens and lookups model diagnostic text.
    static func loader(
        strings: [String], constants: Data = Data(), lookups: [String]? = nil,
        form: LookupForm = .page, padding: Int = 0, secondStub: UInt32 = 1,
        opens: [String]? = nil, handle: Int = 0, independent: Bool = false, customDlsym: Bool = false,
        fallback: (handle: Int, nearJump: Bool, skipLookup: Bool)? = nil,
        split: SplitPath = .formatted, spillLookup: Bool = false
    ) -> Data {
        var commands: [Command] = [.loadDylib(DesktopFixture.appKit), .loadDylib("/usr/lib/libSystem.B.dylib")]
        if customDlsym { commands.append(.loadDylib("@rpath/Plugin.dylib")) }
        let libraries = image(commands)
        var body = Data(libraries.dropFirst(32))
        let names = lookups ?? strings.filter { !$0.isEmpty && !$0.contains("/") }
        var cstrings = Data()
        var offsets = [String: UInt32]()
        for string in strings {
            offsets[string] = UInt32(cstrings.count)
            cstrings.append(contentsOf: (string + "\0").utf8)
        }
        // Offsets from __cstring, immediately followed by __const. A single
        // constant contains a literal path after binary padding. Split arrays
        // model a path constructed on the stack by the CEF launcher.
        let paths: [UInt32?]
        if let opens {
            paths = opens.map { offsets[$0]! }
        } else if constants.dropLast().contains(0) {
            paths = [nil]
        } else if let start = constants.range(of: Data("../".utf8))?.lowerBound {
            paths = [UInt32(cstrings.count + start)]
        } else {
            paths = strings.filter { $0.contains("/") }.map { offsets[$0]! }
        }
        precondition(paths.count <= 2 && (0...1).contains(handle))
        let formatsPath = paths.contains(nil) && split != .unbound
        let formatOffset = UInt32(cstrings.count)
        if formatsPath { cstrings.append(contentsOf: "%s/%s\0".utf8) }
        let openSize = paths.reduce(0) { $0 + ($1 == nil ? 16 : 20) } + (formatsPath ? 40 : 0)
        let lookupSize = form == .intel ? 15 : 16
        var branch = Data()
        if let fallback {
            precondition(names.count == 2 && paths.indices.contains(fallback.handle))
            // A failed dlsym jumps over the successful call and return. The
            // negative control jumps directly to the final RET instead.
            let skip = fallback.skipLookup ? lookupSize : 0
            if form == .intel {
                if spillLookup {
                    // Spill RAX and test the value reloaded into R9.
                    branch.append(contentsOf: [0x48, 0x89, 0x45, 0xf0, 0x4c, 0x8b, 0x4d, 0xf0, 0x4d, 0x85, 0xc9])
                } else {
                    branch.append(contentsOf: [0x48, 0x85, 0xc0]) // TEST RAX, RAX
                }
                if fallback.nearJump {
                    branch.append(contentsOf: [0x0f, 0x84])
                    branch.le(UInt32(3 + skip))
                } else {
                    branch.append(contentsOf: [0x74, UInt8(3 + skip)])
                }
                branch.append(contentsOf: [0xff, 0xd0, 0xc3]) // CALL RAX; RET
            } else {
                if spillLookup {
                    // STR X0, [SP, #16]; LDR X22, [SP, #16]; ADRP X1, page
                    branch.le(0xf900_0be0, 0xf940_0bf6, 0x9000_0001)
                } else {
                    branch.le(0xaa00_03f6) // MOV X22, X0
                }
                // CBZ X22, fallback; BLR X22; RET
                branch.le(0xb400_0016 | (UInt32(3 + skip / 4) << 5), 0xd63f_02c0, 0xd65f_03c0)
            }
        }
        // Padding places the first name load at the requested offset.
        let nops = max(0, padding - openSize - (form == .intel ? 3 : 4))
        // LC_SEGMENT_64 with four sections, LC_SYMTAB and LC_DYSYMTAB.
        let segmentSize: UInt32 = 72 + 4 * 80
        let text = UInt32(libraries.count) + segmentSize + 24 + 80
        let returns = independent ? paths.count : 1
        let stubs = text + UInt32(nops + openSize + names.count * lookupSize + branch.count + 4 * returns)
        let count: UInt32 = formatsPath ? 3 : 2
        let pool = stubs + count * 12
        let arrays = pool + UInt32(cstrings.count)
        let symbolOffset = (arrays + UInt32(constants.count) + 7) & ~7
        var symbols = Data("\0_dlopen\0_dlsym\0".utf8)
        let formatSymbol = UInt32(symbols.count)
        if formatsPath { symbols.append(contentsOf: "_snprintf\0".utf8) }
        func field(_ name: String) {
            body.append(contentsOf: name.utf8)
            body.append(Data(count: 16 - name.utf8.count))
        }
        body.le(0x19, segmentSize)
        field("__TEXT")
        body.le(0, 1, symbolOffset, 0, 0, 0, symbolOffset, 0, 5, 5, 4, 0)
        func section(_ name: String, at start: UInt32, size: UInt32, alignment: UInt32 = 0,
                     flags: UInt32 = 0, stubSize: UInt32 = 0) {
            field(name)
            field("__TEXT")
            body.le(start, 1, size, 0, start, alignment, 0, 0, flags, 0, stubSize, 0)
        }
        section("__text", at: text, size: stubs - text, alignment: 2, flags: 0x8000_0400)
        section("__stubs", at: stubs, size: count * 12, alignment: form == .intel ? 0 : 2, flags: 0x8000_0408, stubSize: 12)
        section("__cstring", at: pool, size: UInt32(cstrings.count), flags: 2)
        section("__const", at: arrays, size: UInt32(constants.count))
        body.le(2, 24, symbolOffset, count, symbolOffset + count * 20, UInt32(symbols.count))
        body.le(0xb, 80, 0, 0, 0, 0, 0, count, 0, 0, 0, 0, 0, 0, symbolOffset + count * 16, count, 0, 0, 0, 0)
        var file = Data()
        let cpu: UInt32 = form == .intel ? 0x0100_0007 : 0x0100_000c
        file.le(0xfeed_facf, cpu, 0, 2, UInt32(commands.count + 3), UInt32(body.count), 0x80, 0)
        file.append(body)
        if form == .intel {
            file.append(Data(repeating: 0x90, count: nops))
        } else {
            for _ in 0..<(nops / 4) { file.le(0xd503_201f) }
        }
        func literal(_ address: UInt32, argument: UInt32) {
            let pc = UInt32(file.count)
            switch form {
            case .page:
                // ADRP and ADD directly into the destination register.
                let page = (address >> 12) - (pc >> 12)
                file.le(0x9000_0000 | ((page & 3) << 29) | ((page >> 2) << 5) | argument,
                        0x9100_0000 | ((address & 0xfff) << 10) | (argument << 5) | argument)
            case .relative:
                // ADR X21, literal; MOV X0/X1, X21
                let delta = address - pc
                file.le(0x1000_0015 | ((delta & 3) << 29) | ((delta >> 2) << 5), 0xaa15_03e0 | argument)
            case .intel:
                // LEA literal(%rip), %rdi/%rsi
                file.append(contentsOf: [0x48, 0x8d, argument == 0 ? 0x3d : 0x35])
                file.le(address - pc - 7)
            }
        }
        func call(_ stub: UInt32) {
            if form == .intel {
                file.append(0xe8)
                file.le(stub - UInt32(file.count) - 4)
            } else {
                file.le(0x9400_0000 | ((stub - UInt32(file.count)) >> 2))
            }
        }
        func query(_ name: String, on selected: Int) {
            if form == .intel {
                file.append(contentsOf: selected == 0 ? [0x48, 0x89, 0xdf] : [0x4c, 0x89, 0xe7]) // RBX/R12 to RDI
            } else {
                file.le(selected == 0 ? 0xaa13_03e0 : 0xaa14_03e0) // MOV X0, X19/X20
            }
            literal(pool + offsets[name]!, argument: 1)
            call(stubs + 12)
        }
        for (index, offset) in paths.enumerated() {
            if let offset {
                literal(pool + offset, argument: 0)
            } else {
                precondition(form != .intel)
                if formatsPath {
                    // The first directory and last array are the two variadic
                    // arguments. Other constant arrays remain in the image.
                    let root = constants.range(of: Data("../".utf8))!.lowerBound
                    let image = constants.dropLast().lastIndex(of: 0)! + 1
                    literal(arrays + UInt32(image), argument: 8)
                    let directory = split == .otherDirectory ? pool + offsets["../Other"]! : arrays + UInt32(root)
                    literal(directory, argument: 9)
                    file.le(0xa900_23e9) // STP X9, X8, [SP]
                    literal(pool + formatOffset, argument: 2)
                    file.le(0x9100_83e0, 0x5280_2001) // ADD X0, SP, #32; MOV W1, #256
                    call(stubs + 24) // snprintf
                }
                file.le(split == .otherBuffer ? 0x9104_83e0 : 0x9100_83e0) // ADD X0, SP, #288 or #32
            }
            if form == .intel {
                file.append(contentsOf: [0xbe, 2, 0, 0, 0]) // MOV $2, %esi
                call(stubs)
                file.append(contentsOf: index == 0 ? [0x48, 0x89, 0xc3] : [0x49, 0x89, 0xc4]) // RAX to RBX/R12
            } else {
                file.le(0x5280_0041) // MOV W1, #2
                call(stubs)
                file.le(0xaa00_03f3 + UInt32(index)) // MOV X19/X20, X0
            }
            if independent {
                query(names[index], on: index)
                if index + 1 < paths.count { file.le(form == .intel ? 0x9090_90c3 : 0xd65f_03c0) }
            }
        }
        if !independent {
            for (index, name) in names.enumerated() {
                if index == 1 { file.append(branch) }
                query(name, on: index == 1 ? (fallback?.handle ?? handle) : handle)
            }
        }
        file.le(form == .intel ? 0x9090_90c3 : 0xd65f_03c0) // RET and padding
        precondition(file.count == stubs)
        file.append(Data(count: Int(count * 12))) // Only the indirect symbol table identifies the stubs.
        file.append(cstrings)
        file.append(constants)
        file.append(Data(count: Int(symbolOffset) - file.count))
        file.le(1, 0x0200_0001, 0, 0, 9, customDlsym ? 0x0300_0001 : 0x0200_0001, 0, 0)
        if formatsPath { file.le(formatSymbol, 0x0200_0001, 0, 0) }
        file.le(0, secondStub) // _dlopen, normally _dlsym
        if formatsPath { file.le(2) }
        return file + symbols
    }

    /// A universal file of the given thin images, each paired with its CPU type.
    static func fat(_ slices: [(cpu: UInt32, image: Data)]) -> Data {
        let alignment = 0x4000
        var file = Data()
        func be(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { file.append(contentsOf: $0) } }
        be(0xcafe_babe)
        be(UInt32(slices.count))
        var offsets: [Int] = []
        var next = alignment
        for slice in slices {
            offsets.append(next)
            next += (slice.image.count + alignment - 1) / alignment * alignment
        }
        for (slice, offset) in zip(slices, offsets) {
            be(slice.cpu); be(0); be(UInt32(offset)); be(UInt32(slice.image.count)); be(14)
        }
        for (slice, offset) in zip(slices, offsets) {
            file.append(Data(count: offset - file.count))
            file.append(slice.image)
        }
        return file
    }
}

private extension Data {
    mutating func le(_ words: UInt32...) {
        for word in words { Swift.withUnsafeBytes(of: word.littleEndian) { append(contentsOf: $0) } }
    }
}

private struct Scratch {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZZFixture-sdk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func write(_ data: Data, to relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    func plist(_ values: [String: Any], at relative: String) throws {
        try write(PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0),
                  to: relative)
    }

    func sdk(_ commands: [MachO.Command]) throws -> BuildSDK? {
        MachOImports.buildSDK(at: try write(MachO.image(commands), to: "image-\(UUID().uuidString)"))
    }
}

private let appKit = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"

// MARK: - Reading the number

@Test func readsTheSDKFromLCBuildVersion() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    #expect(try scratch.sdk([.buildVersion(platform: MachO.macOS, sdk: MachO.packed(27, 0))])
            == BuildSDK(platform: .macOS, version: "27.0"))
    // The patch component is printed only when there is one, as `vtool` does —
    // a mutation that always prints three parts, or never, fails one of these two.
    #expect(try scratch.sdk([.buildVersion(platform: MachO.macOS, sdk: MachO.packed(26, 5, 1))])
            == BuildSDK(platform: .macOS, version: "26.5.1"))
}

@Test func readsTheOlderVersionMinCommands() throws {
    // Binaries linked before `LC_BUILD_VERSION` existed record the SDK in the
    // `version_min_command` — the word *after* the minimum OS, so an off-by-four
    // read reports the minimum instead (10.9 / 9.0 in these images).
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    #expect(try scratch.sdk([.versionMinMacOSX(sdk: MachO.packed(10, 10))])
            == BuildSDK(platform: .macOS, version: "10.10"))
    #expect(try scratch.sdk([.versionMinIPhoneOS(sdk: MachO.packed(14, 4))])
            == BuildSDK(platform: .iOS, version: "14.4"))
}

@Test func thePlatformTravelsWithTheNumber() throws {
    // A Catalyst binary and a wrapped iOS binary: before the 26 releases these
    // carried iOS-numbered SDKs, so "16.0" without its platform would be a
    // different claim.
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    #expect(try scratch.sdk([.buildVersion(platform: MachO.catalyst, sdk: MachO.packed(16, 0))])
            == BuildSDK(platform: .macCatalyst, version: "16.0"))
    #expect(try scratch.sdk([.buildVersion(platform: MachO.iOS, sdk: MachO.packed(26, 4))])
            == BuildSDK(platform: .iOS, version: "26.4"))
}

@Test func aZipperedImageReportsItsMacOSSDKWhicheverOrderItListsThem() throws {
    // The shape of the Swift back-deployment dylibs apps embed: one image, a
    // macOS and a Catalyst build version with unrelated numbers. Listed Catalyst
    // first here so "take the first one" gives the wrong answer.
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let catalystFirst = try scratch.sdk([
        .buildVersion(platform: MachO.catalyst, sdk: MachO.packed(16, 0)),
        .buildVersion(platform: MachO.macOS, sdk: MachO.packed(13, 0)),
    ])
    #expect(catalystFirst == BuildSDK(platform: .macOS, version: "13.0"))
    let macOSFirst = try scratch.sdk([
        .buildVersion(platform: MachO.macOS, sdk: MachO.packed(13, 0)),
        .buildVersion(platform: MachO.catalyst, sdk: MachO.packed(16, 0)),
    ])
    #expect(macOSFirst == catalystFirst)
}

@Test func anUnrecordedSDKIsNilNotZero() throws {
    // `vtool` prints `n/a` for a zero — a linker given no SDK. A platform this scan
    // cannot be looking at (a simulator build) is not an answer either, and an
    // image that records no version at all is not one.
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    #expect(try scratch.sdk([.buildVersion(platform: MachO.macOS, sdk: 0)]) == nil)
    #expect(try scratch.sdk([.buildVersion(platform: MachO.iOSSimulator, sdk: MachO.packed(26, 0))]) == nil)
    #expect(try scratch.sdk([.loadDylib(appKit)]) == nil)
    // A zero macOS entry does not hide a real Catalyst one behind it.
    #expect(try scratch.sdk([
        .buildVersion(platform: MachO.macOS, sdk: 0),
        .buildVersion(platform: MachO.catalyst, sdk: MachO.packed(17, 0)),
    ]) == BuildSDK(platform: .macCatalyst, version: "17.0"))
}

@Test func aBuildVersionTooShortToHoldTheSDKIsNotReadPastItsEnd() throws {
    // `cmdsize` 16 is a valid, aligned size for the walk, so the walk continues —
    // but the sdk word would come from the *next* command. Here that is the
    // dylib command's first word (0xc), which would read as SDK "0.0.12".
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let url = try scratch.write(MachO.image([
        .shortBuildVersion(platform: MachO.macOS, sdk: MachO.packed(27, 0)),
        .loadDylib(appKit),
    ]), to: "short")
    let commands = try #require(MachOImports.loadCommands(at: url))
    #expect(commands.buildSDK == nil)
    #expect(commands.dylibs.keys.contains(appKit))
}

@Test func theSDKAndTheLinkListComeFromOnePass() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let url = try scratch.write(MachO.image([
        .loadDylib(appKit),
        .buildVersion(platform: MachO.macOS, sdk: MachO.packed(26, 2)),
    ]), to: "both")
    let commands = try #require(MachOImports.loadCommands(at: url))
    #expect(commands.dylibs == [appKit: "1.0.0"])
    #expect(commands.buildSDK == BuildSDK(platform: .macOS, version: "26.2"))
    // The two older accessors still answer from the same parse.
    #expect(MachOImports.linkedLibraries(at: url) == [appKit])
    #expect(MachOImports.buildSDK(at: url) == commands.buildSDK)
}

@Test func aUniversalBinaryReportsItsArm64SlicesSDK() throws {
    // x86_64 first, and with a different SDK, so taking the first slice is
    // visible in the answer rather than only in which bytes were parsed.
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let url = try scratch.write(MachO.fat([
        (0x0100_0007, MachO.image([.buildVersion(platform: MachO.macOS, sdk: MachO.packed(14, 0))],
                                  cpuType: 0x0100_0007)),
        (0x0100_000c, MachO.image([.buildVersion(platform: MachO.macOS, sdk: MachO.packed(27, 0))])),
    ]), to: "universal")
    #expect(MachOImports.buildSDK(at: url) == BuildSDK(platform: .macOS, version: "27.0"))
}

@Test func notAMachOIsNil() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let script = try scratch.write(Data("#!/bin/sh\n".utf8), to: "script")
    #expect(MachOImports.buildSDK(at: script) == nil)
    #expect(MachOImports.loadCommands(at: scratch.root.appendingPathComponent("missing")) == nil)
}

// MARK: - Which binary, end to end through the scanner

/// A minimal scannable bundle whose declared executable is a real Mach-O header.
private func nativeBundle(
    _ scratch: Scratch, name: String, executable: String,
    image: Data, extraPlist: [String: Any] = [:]
) throws -> URL {
    var plist: [String: Any] = [
        "CFBundleIdentifier": "com.example.zzfixture.\(name.lowercased())",
        "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1",
        "CFBundleExecutable": executable,
    ]
    plist.merge(extraPlist) { $1 }
    try scratch.plist(plist, at: "\(name).app/Contents/Info.plist")
    try scratch.write(image, to: "\(name).app/Contents/MacOS/\(executable)")
    return scratch.root.appendingPathComponent("\(name).app")
}

@Test func theScannerRecordsTheSDKOfAnOrdinaryApp() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try nativeBundle(
        scratch, name: "ZZFixtureNative", executable: "ZZFixtureNative",
        image: MachO.image([.loadDylib(appKit),
                            .buildVersion(platform: MachO.macOS, sdk: MachO.packed(27, 0))]))
    let app = try #require(AppScanner(testflight: TestFlightInventory(macRows: [])).scan(bundlesAt: [bundle]).first)
    #expect(app.runtime == .native)
    #expect(app.buildSDK == BuildSDK(platform: .macOS, version: "27.0"))
}

@Test func anAppWithNoRuntimeLabelStillHasItsSDK() throws {
    // The runtime and the SDK are separate questions: a binary that links neither
    // AppKit nor a bundled toolkit gets no label, and its SDK is still a fact.
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try nativeBundle(
        scratch, name: "ZZFixturePlain", executable: "ZZFixturePlain",
        image: MachO.image([.loadDylib("/usr/lib/libSystem.B.dylib"),
                            .buildVersion(platform: MachO.macOS, sdk: MachO.packed(15, 2))]))
    let app = try #require(AppScanner(testflight: TestFlightInventory(macRows: [])).scan(bundlesAt: [bundle]).first)
    #expect(app.runtime == nil)
    #expect(app.buildSDK == BuildSDK(platform: .macOS, version: "15.2"))
}

@Test func aLauncherStubReportsItsPayloadsSDK() throws {
    // Audacity's shape: the declared executable is a launcher, the app is the
    // binary named after the bundle. The two SDKs differ so reading the stub's
    // shows up as the wrong number.
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try nativeBundle(
        scratch, name: "ZZFixtureStubbed", executable: "Wrapper",
        image: MachO.image([.loadDylib("/usr/lib/libSystem.B.dylib"),
                            .buildVersion(platform: MachO.macOS, sdk: MachO.packed(11, 0))]))
    try scratch.write(MachO.image([.loadDylib(appKit),
                                   .buildVersion(platform: MachO.macOS, sdk: MachO.packed(26, 5))]),
                      to: "ZZFixtureStubbed.app/Contents/MacOS/ZZFixtureStubbed")
    let app = try #require(AppScanner(testflight: TestFlightInventory(macRows: [])).scan(bundlesAt: [bundle]).first)
    #expect(app.runtime == .native)
    #expect(app.buildSDK == BuildSDK(platform: .macOS, version: "26.5"))
}

@Test func aWrapperReportsItsNestedInterfacesSDK() throws {
    // Docker's shape: a launcher that ships no frameworks, and the one nested
    // bundle that ships Electron. The label comes from the nested bundle, so the
    // SDK has to as well.
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let wrapper = try nativeBundle(
        scratch, name: "ZZFixtureDock", executable: "com.docker.backend",
        image: MachO.image([.loadDylib(appKit),
                            .buildVersion(platform: MachO.macOS, sdk: MachO.packed(14, 0))]),
        extraPlist: DesktopFixture.dockerInfo)
    try DesktopFixture.desktop(in: wrapper, commands: [
        .buildVersion(platform: MachO.macOS, sdk: MachO.packed(26, 2)),
    ])
    let app = try #require(AppScanner(testflight: TestFlightInventory(macRows: [])).scan(bundlesAt: [wrapper]).first)
    #expect(app.runtime == .electron)
    #expect(app.buildSDK == BuildSDK(platform: .macOS, version: "26.2"))
}

@Test func aWrappedIOSAppReportsTheSDKOfTheBinaryInsideTheWrapper() throws {
    // No `Contents/` at all: the binary sits at the root of the inner bundle,
    // reached through the `WrappedBundle` link the scanner keys on.
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let inner = "ZZFixturePhone.app/Wrapper/ZZFixtureInner.app"
    try scratch.plist([
        "CFBundleIdentifier": "com.example.zzfixture.phone",
        "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1",
        "CFBundleExecutable": "ZZFixtureInner",
    ], at: "\(inner)/Info.plist")
    try scratch.write(MachO.image([.buildVersion(platform: MachO.iOS, sdk: MachO.packed(26, 4))]),
                      to: "\(inner)/ZZFixtureInner")
    let bundle = scratch.root.appendingPathComponent("ZZFixturePhone.app")
    try FileManager.default.createSymbolicLink(
        atPath: bundle.appendingPathComponent("WrappedBundle").path,
        withDestinationPath: "Wrapper/ZZFixtureInner.app")
    let app = try #require(AppScanner(testflight: TestFlightInventory(macRows: [])).scan(bundlesAt: [bundle]).first)
    #expect(app.runtime == .iOSApp)
    #expect(app.buildSDK == BuildSDK(platform: .iOS, version: "26.4"))
}

@Test func anUnreadableExecutableHasNoSDK() throws {
    let scratch = try Scratch(); defer { scratch.cleanUp() }
    let bundle = try nativeBundle(
        scratch, name: "ZZFixtureJunk", executable: "ZZFixtureJunk", image: Data("not a binary".utf8))
    let app = try #require(AppScanner(testflight: TestFlightInventory(macRows: [])).scan(bundlesAt: [bundle]).first)
    #expect(app.buildSDK == nil)
}

// MARK: - Every slice's architecture

/// `architectures(at:)` is what `duo diff` reports per Mach-O file. Unlike the
/// SDK reader above it must name every slice, not just the one DuoUpdater would run.
@Suite struct MachOArchitecturesTests {

    @Test func aThinImageNamesItsOneSlice() throws {
        let scratch = try Scratch()
        defer { scratch.cleanUp() }
        let url = try scratch.write(MachO.image([]), to: "thin")
        #expect(MachOImports.architectures(at: url) == ["arm64"])
    }

    /// In stored order, and every slice — the preference for arm64 that the SDK
    /// reader applies must not leak in here.
    @Test func aUniversalImageNamesEverySliceInOrder() throws {
        let scratch = try Scratch()
        defer { scratch.cleanUp() }
        let intel: UInt32 = 0x0100_0007
        let file = MachO.fat([
            (cpu: intel, image: MachO.image([], cpuType: intel)),
            (cpu: 0x0100_000c, image: MachO.image([])),
        ])
        let url = try scratch.write(file, to: "universal")
        #expect(MachOImports.architectures(at: url) == ["x86_64", "arm64"])
    }

    /// A Java class file starts with the same four bytes as a fat Mach-O; the word
    /// after them is its class-file version, never a slice count.
    @Test func aJavaClassFileIsNotAMachO() throws {
        let scratch = try Scratch()
        defer { scratch.cleanUp() }
        var bytes = Data([0xca, 0xfe, 0xba, 0xbe, 0x00, 0x00, 0x00, 0x34])
        bytes.append(Data(count: 64))
        let url = try scratch.write(bytes, to: "ZZFixture.class")
        #expect(MachOImports.architectures(at: url) == nil)
    }

    @Test func somethingElseEntirelyIsNil() throws {
        let scratch = try Scratch()
        defer { scratch.cleanUp() }
        let url = try scratch.write(Data("#!/bin/sh\n".utf8), to: "script")
        #expect(MachOImports.architectures(at: url) == nil)
    }
}
