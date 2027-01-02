import Foundation

extension AppRuntimeDetector {
    /// Evidence from exactly one bundle. An embedded app gets its own entry,
    /// libraries, frameworks and resources, never its parent's.
    struct DesktopBundle {
        let contents: URL
        let info: [String: Any]
        let frameworks: [String]
        let executable: URL
        let libraries: Set<String>

        init?(contents: URL, info: [String: Any], frameworks: [String], executable: URL?, libraries: Set<String>?) {
            guard let executable, let libraries else { return nil }
            self.contents = contents
            self.info = info
            self.frameworks = frameworks
            self.executable = executable
            self.libraries = libraries
        }

        struct Engine {
            let runtime: AppRuntime
            let binary: URL
            let slice: MachOImports.FileRange?

            var electronVersion: String? {
                let root = binary.deletingLastPathComponent()
                let url = root.appendingPathComponent("Resources/Info.plist")
                guard runtime == .electron, let plist = DesktopBundle.dictionary(url, in: root),
                      plist["CFBundleIdentifier"] as? String == "com.github.Electron.framework"
                else { return nil }
                return VersionSide.plistVersionField(plist["CFBundleVersion"])
            }
        }

        /// The main image must load this specific engine. Chromium's own
        /// launcher and CEF also ship Helper apps and Chromium data files.
        func engine(images: Images = Images()) -> Engine? {
            let resources = contents.appendingPathComponent("Resources")
            let archive = resources.appendingPathComponent("app.asar")
            let manifest = resources.appendingPathComponent("app/package.json")
            let defaultApp = resources.appendingPathComponent("default_app.asar")
            let hasPayload = [archive, manifest, defaultApp].contains { FileManager.default.fileExists(atPath: $0.path) }
            let privateRoot = contents.appendingPathComponent("PrivateFrameworks")
            guard hasPayload || frameworks.contains(where: { $0.hasSuffix(" Framework.framework") })
                    || libraries.contains(where: { $0.contains(" Framework.framework/") })
                    || FileManager.default.fileExists(atPath: privateRoot.path),
                  ownsEntry, let entry = images.image(at: executable), let header = entry.commands else { return nil }

            let functions: [String: MachOImports.LoadCommands.LoaderCall] = [
                "_dlopen": .open, "_dlsym": .symbol, "_realpath": .realpath, "_realpath$DARWIN_EXTSN": .realpath,
                "_snprintf": .format, "_dirname": .directory, "__NSGetExecutablePath": .executablePath,
            ]
            var stubs: [Int: String] = [:]
            let imports = header.imports(from: entry.file, matching:
                Set(functions.keys).union(["_ElectronMain", "_ChromeMain", "_cef_initialize"])
            ) { name, index in stubs[index] = name }
            var entries: [URL: Set<String>] = [:]
            for symbol in ["_ElectronMain", "_ChromeMain", "_cef_initialize"] {
                for path in imports[symbol] ?? [] where libraries.contains(path) {
                    if let target = linkedImage(path, runPaths: header.runPaths),
                       let binary = ownedImage(target) {
                        entries[binary, default: []].insert(symbol)
                    }
                }
            }
            let linked = Set(entries.keys)
            var alternatives: [URL: Set<String>] = [:]
            // A private library may provide same-named compatibility functions.
            let system: Set<String> = ["/usr/lib/libSystem.B.dylib", "/usr/lib/libSystem.dylib", "/usr/lib/system/libdyld.dylib"]
            let loader = stubs.compactMapValues { name in
                imports[name]?.isSubset(of: system) == true ? functions[name] : nil
            }
            if loader.values.contains(.open), loader.values.contains(.symbol),
               let section = header.section("__TEXT", "__cstring"), section.range.offset > 0,
               section.range.size <= cstringLimit,
               let strings = CLIRuntimeDetector.readBytes(from: entry.file, section.range.offset, Int(section.range.size)) {
                // A literal cannot change an ordinal binding on that image.
                // A different qualifying image still makes ownership ambiguous.
                let dynamic = dynamicImages(strings: strings, entry: entry, header: header, loader: loader, images: images)
                for candidate in dynamic {
                    guard let binary = ownedImage(candidate.target), !linked.contains(binary) else { continue }
                    if candidate.isEntry {
                        entries[binary, default: []].formUnion(candidate.symbols)
                    } else {
                        alternatives[binary, default: []].formUnion(candidate.symbols)
                    }
                }
            }

            // A later open can reveal a second plausible engine, but its
            // symbols must not add to or replace the primary entry's proof.
            guard !entries.isEmpty else { return nil }
            let candidates = entries.merging(alternatives) { primary, _ in primary }
            var selected: Engine?
            for (binary, symbols) in candidates {
                guard let image = images.image(at: binary)?.commands(matching: header.cpuType) else { continue }
                let root = binary.deletingLastPathComponent()
                let data = root.appendingPathComponent("Resources")
                // A diagnostic literal can name another runtime alongside
                // the real dlsym argument. Qualify each candidate separately.
                let electron = symbols.contains("_ElectronMain")
                    && (validArchive(archive) || unpackedApplication(manifest) || validArchive(defaultApp))
                let cef = symbols.contains("_cef_initialize")
                    && (linked.contains(binary) || (symbols.contains("_cef_execute_process") && symbols.contains("_cef_shutdown")))
                let chromium = (symbols.contains("_ChromeMain") || cef)
                    && binary.lastPathComponent.hasSuffix(" Framework")
                    && binary.lastPathComponent != "Electron Framework"
                    && Self.file(data.appendingPathComponent("icudtl.dat"), in: root)
                    && Self.file(data.appendingPathComponent("resources.pak"), in: root)
                let runtime: AppRuntime
                if electron {
                    guard !chromium else { return nil }
                    runtime = .electron
                } else {
                    guard chromium else { continue }
                    // Some rebranded Electron distributions replace ElectronMain
                    // with ChromeMain. Require a matching ASAR and integrity record.
                    let integrity = info["ElectronAsarIntegrity"] as? [String: Any]
                    if symbols.contains("_ChromeMain"), let record = integrity?["Resources/app.asar"] as? [String: Any],
                       record["algorithm"] as? String == "SHA256", let hash = record["hash"] as? String,
                       hash.count == 64, validArchive(archive, digest: hash) {
                        runtime = .electron
                    } else {
                        runtime = .chromium
                    }
                }
                // Two different qualifying images cannot share one version.
                guard entries[binary] != nil, selected == nil else { return nil }
                selected = Engine(runtime: runtime, binary: binary, slice: image.slice)
            }
            return images.isCurrent ? selected : nil
        }

        /// For imports of the main image both dyld tokens refer to its directory.
        /// Stop at the first existing image, even if it is outside our ownership
        /// boundary. A later local copy cannot stand in for it.
        private func linkedImage(_ path: String, runPaths: [String]) -> URL? {
            func expand(_ path: String) -> URL? {
                if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
                let parts = path.split(separator: "/", maxSplits: 1)
                guard parts.first == "@executable_path" || parts.first == "@loader_path" else { return nil }
                let base = executable.deletingLastPathComponent()
                return parts.count == 1 ? base : base.appendingPathComponent(String(parts[1]))
            }
            guard path.hasPrefix("@rpath/") else { return expand(path) }
            let relative = String(path.dropFirst("@rpath/".count))
            for runPath in runPaths {
                guard let root = expand(runPath) else { return nil }
                let candidate = root.appendingPathComponent(relative)
                if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            }
            return nil
        }

        /// Framework aliases can select a particular version. Both the on-disk
        /// image and its resources must belong to that same framework version.
        private func ownedImage(_ target: URL) -> URL? {
            func framework(of image: URL) -> URL? {
                var directory = image.deletingLastPathComponent()
                if directory.deletingLastPathComponent().lastPathComponent == "Versions" {
                    directory = directory.deletingLastPathComponent().deletingLastPathComponent()
                }
                return directory.lastPathComponent == image.lastPathComponent + ".framework" ? directory : nil
            }
            let binary = target.resolvingSymlinksInPath()
            guard let owner = framework(of: target), Self.contains(owner, in: contents),
                  framework(of: binary)?.path == owner.resolvingSymlinksInPath().path,
                  Self.file(binary, in: owner) else { return nil }
            return binary
        }

        private struct DynamicImage {
            let target: URL
            let symbols: Set<String>
            let isEntry: Bool
        }

        /// CefAppProtocol extends Chromium's event handling protocols. These
        /// are compiled into the application itself, unlike a plugin path or
        /// a diagnostic in the ordinary string pool.
        private func usesCEFApplicationProtocol(_ entry: RuntimeImage) -> Bool {
            func contains(_ names: [String], in section: String) -> Bool {
                guard let range = entry.commands?.section("__TEXT", section)?.range,
                      range.offset > 0, range.size <= cstringLimit,
                      let data = CLIRuntimeDetector.readBytes(from: entry.file, range.offset, Int(range.size))
                else { return false }
                return names.allSatisfy { name in
                    data.starts(with: (name + "\0").utf8) || RuntimeComposition.contains(data, "\0" + name + "\0")
                }
            }
            return contains(["CefAppProtocol", "CrAppControlProtocol", "CrAppProtocol"], in: "__objc_classname")
                && contains(["isHandlingSendEvent", "setHandlingSendEvent:"], in: "__objc_methname")
        }

        private func dynamicImages(
            strings: Data, entry: RuntimeImage, header: MachOImports.LoadCommands,
            loader: [Int: MachOImports.LoadCommands.LoaderCall], images: Images
        ) -> [DynamicImage] {
            let runPaths = header.runPaths
            func references(_ name: String) -> Bool {
                strings.starts(with: (name + "\0").utf8) || RuntimeComposition.contains(strings, "\0" + name + "\0")
            }
            // These names also occur in diagnostic text. Count only the
            // literal arguments of calls to the imported dlsym function.
            let cefAPI: Set<String> = ["cef_initialize", "cef_execute_process", "cef_shutdown"]
            let cefLoop = "cef_run_message_loop"
            let names = cefAPI.union(["ElectronMain", "ChromeMain", cefLoop]).filter(references)
            guard names.contains("ElectronMain") || names.contains("ChromeMain") || cefAPI.isSubset(of: names)
            else { return [] }
            let constants = header.section("__TEXT", "__const").flatMap { section -> Data? in
                guard section.range.offset > 0, section.range.size <= cstringLimit else { return nil }
                return CLIRuntimeDetector.readBytes(from: entry.file, section.range.offset, Int(section.range.size))
            }
            guard let bindings = header.loaderBindings(
                from: entry.file, imports: loader, strings: strings, constants: constants, matching: names
            ) else { return [] }
            let cef = "Chromium Embedded Framework"
            let roots = ["Frameworks", "PrivateFrameworks"]
            // A second possible root in packed CEF arrays vetoes the match.
            // Ignore diagnostic strings in __cstring when testing uniqueness.
            func array(_ value: String) -> Bool {
                guard let constants else { return false }
                let bytes = Data((value + "\0").utf8)
                var cursor = constants.startIndex
                while let match = constants.range(of: bytes, in: cursor..<constants.endIndex) {
                    if match.lowerBound == constants.startIndex { return true }
                    // An array can follow binary padding. A suffix of a
                    // longer path does not establish a directory or image.
                    if !(32...126).contains(constants[match.lowerBound - 1]) { return true }
                    cursor = match.upperBound
                }
                return false
            }
            func cefDirectory() -> String? {
                guard let constants else { return nil }
                let matches = roots.filter { constants.range(of: Data(("../" + $0 + "\0").utf8)) != nil }
                guard matches.count == 1, let root = matches.first, array("../" + root) else { return nil }
                return root
            }
            func destination(_ binding: MachOImports.LoadCommands.LoaderBinding) -> URL? {
                switch binding.path {
                case .literal(let path):
                    if path.hasPrefix("@rpath/") || path.hasPrefix("@loader_path/") || path.hasPrefix("@executable_path/") {
                        return linkedImage(path, runPaths: runPaths)
                    }
                    for directory in roots {
                        for prefix in ["../", "Contents/"] where path.hasPrefix(prefix + directory + "/") {
                            return contents.appendingPathComponent(String(path.dropFirst(prefix.count)))
                        }
                    }
                    if binding.names.contains("ElectronMain"), let first = path.split(separator: "/").first,
                       first.hasSuffix(".framework"), path.hasPrefix(first + "/") {
                        return contents.appendingPathComponent("Frameworks/" + path)
                    }
                    return nil
                case .split(let directory, let image):
                    // Both arguments of the actual formatting call must match.
                    // This path can reach ChromeMain even if every CEF API is absent.
                    let parts = image.split(separator: "/", omittingEmptySubsequences: false)
                    guard let root = cefDirectory(), directory == "../" + root,
                          parts.count == 2 || (parts.count == 4 && parts[1] == "Versions"),
                          parts[0] == cef + ".framework", parts[parts.count - 1] == cef,
                          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
                    return contents.appendingPathComponent(root + "/" + image)
                case .globalArgument:
                    let component = cef + ".framework/" + cef
                    // Only a compiled CEF application with its own message
                    // loop can use the SDK's standard split installation.
                    guard binding.names.contains(cefLoop), cefAPI.isSubset(of: binding.names),
                          usesCEFApplicationProtocol(entry), let root = cefDirectory(), array(component)
                    else { return nil }
                    return contents.appendingPathComponent(root + "/" + component)
                }
            }

            // Check every conditional lookup against the library it queried.
            // A non-framework plugin can decide reachability but cannot become
            // the engine. Only read each distinct symbol table once.
            typealias Lookup = MachOImports.LoadCommands.LoaderLookup
            var calls: [Int: [(Int, Lookup)]] = [:]
            var targets: [Int: URL] = [:]
            var requested: [URL: Set<String>] = [:]
            for (index, binding) in bindings.enumerated() {
                guard let target = destination(binding), Self.file(target, in: contents) else { continue }
                targets[index] = target
                for lookup in binding.lookups {
                    calls[lookup.site, default: []].append((index, lookup))
                    requested[target, default: []].insert("_" + lookup.name)
                }
            }
            var provided: [URL: Set<String>] = [:]
            for (target, symbols) in requested {
                guard let image = images.image(at: target),
                      let library = image.commands(matching: header.cpuType) else { continue }
                provided[target] = library.definitions(from: image.file, matching: symbols)
            }

            // The bounded loader walk only follows forward branches. Resolve
            // their predicates in address order, before checking the payload.
            var results: [Int: Bool] = [:], active: [Int: Set<String>] = [:]
            for site in calls.keys.sorted() {
                guard let variants = calls[site] else { continue }
                let reachable = variants.filter { _, query in
                    query.requirements.allSatisfy { results[$0.key] == $0.value }
                }
                guard let (owner, query) = reachable.first, let target = targets[owner], let symbols = provided[target],
                      reachable.allSatisfy({ $0.0 == owner && $0.1.name == query.name }) else { continue }
                let success = symbols.contains("_" + query.name)
                results[site] = success
                if success, names.contains(query.name) { active[owner, default: []].insert(query.name) }
            }
            return active.compactMap { owner, symbols -> DynamicImage? in
                guard let target = targets[owner] else { return nil }
                let binding = bindings[owner]
                let hasCEF = target.lastPathComponent == cef && cefAPI.isSubset(of: symbols)
                var entries: Set<String>
                if case .globalArgument = binding.path {
                    // Other lookups on a global cannot inherit the SDK's path.
                    guard hasCEF, symbols.contains(cefLoop) else { return nil }
                    entries = cefAPI
                } else {
                    entries = symbols.intersection(["ChromeMain", "ElectronMain"])
                    if hasCEF { entries.formUnion(cefAPI) }
                }
                guard !entries.isEmpty else { return nil }
                return DynamicImage(target: target, symbols: Set(entries.map { "_" + $0 }),
                                    isEntry: binding.openedBeforeLookup)
            }
        }

        private var ownsEntry: Bool {
            let directory = contents.appendingPathComponent("MacOS")
            return executable.resolvingSymlinksInPath().deletingLastPathComponent().path
                == directory.resolvingSymlinksInPath().path
                && Self.file(executable, in: contents)
        }

        static func contains(_ url: URL, in root: URL) -> Bool {
            let prefix = root.resolvingSymlinksInPath().path + "/"
            let path = url.resolvingSymlinksInPath().path
            // A symlink into another app inside the same bundle also crosses
            // an ownership boundary, even though the path prefix still matches.
            return path.hasPrefix(prefix) && !path.dropFirst(prefix.count).lowercased().contains(".app/")
        }

        private static func file(_ url: URL, in root: URL) -> Bool {
            let resolved = url.resolvingSymlinksInPath()
            return (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
                && contains(resolved, in: root)
        }

        private static func dictionary(_ url: URL, in root: URL, json: Bool = false) -> [String: Any]? {
            guard file(url, in: root), let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let limit = 512 * 1024
            guard let bytes = try? handle.read(upToCount: limit + 1), bytes.count <= limit else { return nil }
            if json { return (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] }
            return (try? PropertyListSerialization.propertyList(from: bytes, format: nil)) as? [String: Any]
        }

        private func validArchive(_ url: URL, main: String? = nil, digest: String? = nil) -> Bool {
            Self.file(url, in: contents) && DesktopArchive.containsApplication(url, main: main, digest: digest)
        }

        private func unpackedApplication(_ manifest: URL) -> Bool {
            guard let package = Self.dictionary(manifest, in: contents, json: true) else { return false }
            let main = package["main"] as? String ?? "index.js"
            let parts = main.split(separator: "/")
            guard !main.hasPrefix("/"), !parts.isEmpty, !parts.contains("..") else { return false }
            let root = manifest.deletingLastPathComponent()
            // QQ's unpacked manifest points into a second, named ASAR.
            if let end = parts.firstIndex(where: { $0.hasSuffix(".asar") }) {
                let url = root.appendingPathComponent(parts[...end].joined(separator: "/"))
                let path = parts.dropFirst(end + 1).joined(separator: "/")
                return Self.contains(url, in: root) && validArchive(url, main: path)
            }
            let entry = root.appendingPathComponent(main)
            return Self.file(entry, in: root) || Self.file(entry.appendingPathExtension("js"), in: root)
                || Self.file(entry.appendingPathComponent("index.js"), in: root)
        }

        static func installed(at bundle: URL, images: Images = Images()) -> Self? {
            let root = bundle.appendingPathComponent("Contents")
            guard let info = dictionary(root.appendingPathComponent("Info.plist"), in: root),
                  let binary = executableURL(bundleAt: bundle, infoPlist: info, fm: .default)
            else { return nil }
            let directory = root.appendingPathComponent("Frameworks")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            return Self(contents: root, info: info, frameworks: names, executable: binary,
                        libraries: images.linkedLibraries(at: binary))
        }

        /// Read a direct child only. A symlink or an executable outside that
        /// child cannot donate its framework or SDK to the enclosing bundle.
        static func child(at url: URL, in contents: URL, linkedLibraries: LibraryReader) -> Self? {
            let root = url.appendingPathComponent("Contents")
            let macOS = root.appendingPathComponent("MacOS")
            guard contains(url, in: contents),
                  (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false,
                  contains(root, in: url), contains(macOS, in: root),
                  let info = dictionary(root.appendingPathComponent("Info.plist"), in: root),
                  let name = info["CFBundleExecutable"] as? String, !name.isEmpty, !name.contains("/"),
                  name != ".", name != ".." else { return nil }
            let executable = macOS.appendingPathComponent(name)
            guard file(executable, in: macOS),
                  executable.resolvingSymlinksInPath().deletingLastPathComponent().path
                    == macOS.resolvingSymlinksInPath().path else { return nil }
            let frameworks = root.appendingPathComponent("Frameworks")
            let listing = (try? FileManager.default.contentsOfDirectory(atPath: frameworks.path)) ?? []
            return Self(contents: root, info: info, frameworks: listing,
                        executable: executable, libraries: linkedLibraries(executable))
        }

        /// Docker Desktop's backend delegates its interface to this separately
        /// packaged application (#208). One arbitrary child, even if the outer
        /// app ships no frameworks, cannot establish this relationship.
        static func delegatedInterface(
            in contents: URL, info: [String: Any], linkedLibraries: LibraryReader, images: Images
        ) -> Self? {
            guard info["CFBundleIdentifier"] as? String == DockerDesktopChannel.bundleID,
                  info["CFBundleExecutable"] as? String == "com.docker.backend",
                  file(contents.appendingPathComponent("MacOS/com.docker.backend"), in: contents)
            else { return nil }
            let frameworks = contents.appendingPathComponent("Frameworks")
            if FileManager.default.fileExists(atPath: frameworks.path) {
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: frameworks.path),
                      !names.contains(where: { $0.hasSuffix(".framework") || $0.hasSuffix(".dylib") })
                else { return nil }
            }
            guard let desktop = child(at: contents.appendingPathComponent("MacOS/Docker Desktop.app"),
                                      in: contents, linkedLibraries: linkedLibraries),
                  desktop.info["CFBundleIdentifier"] as? String == "com.electron.dockerdesktop",
                  desktop.engine(images: images)?.runtime == .electron else { return nil }
            return desktop
        }
    }
}
