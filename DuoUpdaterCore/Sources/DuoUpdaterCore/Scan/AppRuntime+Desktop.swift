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
        func engine(commands: (URL) -> MachOImports.LoadCommands? = MachOImports.loadCommands(at:)) -> Engine? {
            let resources = contents.appendingPathComponent("Resources")
            let archive = resources.appendingPathComponent("app.asar")
            let manifest = resources.appendingPathComponent("app/package.json")
            let defaultApp = resources.appendingPathComponent("default_app.asar")
            let hasPayload = [archive, manifest, defaultApp].contains { FileManager.default.fileExists(atPath: $0.path) }
            let privateRoot = contents.appendingPathComponent("PrivateFrameworks")
            guard hasPayload || frameworks.contains(where: { $0.hasSuffix(" Framework.framework") })
                    || libraries.contains(where: { $0.contains(" Framework.framework/") })
                    || FileManager.default.fileExists(atPath: privateRoot.path),
                  ownsEntry, let header = commands(executable) else { return nil }

            let imports = header.imports(at: executable, matching: [
                "_ElectronMain", "_ChromeMain", "_cef_initialize", "_dlopen", "_dlsym",
            ])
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
            if imports["_dlopen"] != nil, imports["_dlsym"] != nil,
               let strings = AppRuntimeDetector.cstrings(at: executable, commands: header) {
                // A literal cannot change an ordinal binding on that image.
                // A different qualifying image still makes ownership ambiguous.
                for (target, symbol) in dynamicImages(strings: strings, runPaths: header.runPaths) {
                    if let binary = ownedImage(target), !linked.contains(binary) {
                        entries[binary, default: []].insert("_" + symbol)
                    }
                }
            }

            var selected: Engine?
            for (binary, names) in entries {
                guard let image = MachOImports.loadCommands(at: binary) else { continue }
                // A loader can refer to unrelated plugins. Narrow its
                // string candidates to public definitions on this image.
                let symbols = linked.contains(binary) ? names : image.definitions(at: binary, matching: names)
                guard !symbols.isEmpty else { continue }
                let root = binary.deletingLastPathComponent()
                let data = root.appendingPathComponent("Resources")
                // A diagnostic literal can name another runtime alongside
                // the real dlsym argument. Qualify each candidate separately.
                let electron = symbols.contains("_ElectronMain")
                    && (validArchive(archive) || unpackedApplication(manifest) || validArchive(defaultApp))
                let chromium = (symbols.contains("_ChromeMain") || symbols.contains("_cef_initialize"))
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
                guard selected == nil else { return nil }
                selected = Engine(runtime: runtime, binary: binary)
            }
            return selected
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

        private func dynamicImages(strings: Data, runPaths: [String]) -> [(URL, String)] {
            func references(_ name: String, in data: Data = strings) -> Bool {
                data.starts(with: (name + "\0").utf8) || RuntimeComposition.contains(data, "\0" + name + "\0")
            }
            let electron = references("ElectronMain")
            let chrome = references("ChromeMain")
            let cef = references("cef_initialize") && references("cef_execute_process") && references("cef_shutdown")
            guard electron || chrome || cef else { return [] }
            let constants = AppRuntimeDetector.constants(at: executable)
            let directories = ["Frameworks", "PrivateFrameworks"]
            var targets: [(URL, String)] = []
            let marker = Data(".framework/".utf8)
            func collect(_ data: Data, staticArrays: Bool) {
                // CefScopedLibraryLoader constructs its path from two arrays.
                // Pair the image with a unique directory in the same section.
                // An unrelated string literal in another section cannot redirect
                // it, even when the intended framework is missing or external.
                let splitRoots = cef ? directories.filter { references("../" + $0, in: data) } : []
                // Read the version from the loader path itself, never by listing
                // Versions or guessing what Current points to.
                var cursor = data.startIndex
                while let match = data.range(of: marker, in: cursor..<data.endIndex) {
                    cursor = match.upperBound
                    let tail = data[cursor...].prefix(Int(PATH_MAX))
                    guard let end = tail.firstIndex(of: 0),
                          let suffix = String(data: tail[..<end], encoding: .utf8) else { continue }
                    let parts = suffix.split(separator: "/", omittingEmptySubsequences: false)
                    guard parts.count == 1 || (parts.count == 3 && parts[0] == "Versions"),
                          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                          let stem = parts.last else { continue }
                    let before = data[..<match.lowerBound]
                    func starts(_ prefix: String) -> Bool {
                        let bytes = (prefix + String(stem)).utf8
                        guard before.suffix(bytes.count).elementsEqual(bytes) else { return false }
                        // __cstring literals start at a string boundary. __const
                        // arrays may follow binary data, but don't take a suffix
                        // of another directory's path for the CEF split form.
                        guard let previous = before.dropLast(bytes.count).last else { return true }
                        return previous == 0 || (staticArrays && previous != 0x2f)
                    }
                    let isCEF = cef && stem == "Chromium Embedded Framework"
                    let relative = "\(stem).framework/\(suffix)"
                    func record(_ target: URL) {
                        if isCEF {
                            targets.append((target, "cef_initialize"))
                        } else {
                            if electron { targets.append((target, "ElectronMain")) }
                            if chrome { targets.append((target, "ChromeMain")) }
                        }
                    }
                    if starts("@rpath/"), let target = linkedImage("@rpath/" + relative, runPaths: runPaths) {
                        record(target)
                    } else if starts("") {
                        if isCEF {
                            guard splitRoots.count == 1, let root = splitRoots.first else { continue }
                            targets.append((contents.appendingPathComponent(root + "/" + relative), "cef_initialize"))
                        } else if electron && !staticArrays {
                            targets.append((contents.appendingPathComponent("Frameworks/" + relative), "ElectronMain"))
                        }
                    } else {
                        for directory in directories {
                            let path = "../\(directory)/"
                            if starts(path) || starts("Contents/\(directory)/")
                                || starts("@loader_path/" + path) || starts("@executable_path/" + path) {
                                record(contents.appendingPathComponent("\(directory)/\(relative)"))
                            }
                        }
                    }
                }
            }
            collect(strings, staticArrays: false)
            if let constants { collect(constants, staticArrays: true) }
            return targets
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

        static func installed(at bundle: URL) -> Self? {
            let root = bundle.appendingPathComponent("Contents")
            guard let info = dictionary(root.appendingPathComponent("Info.plist"), in: root),
                  let binary = executableURL(bundleAt: bundle, infoPlist: info, fm: .default)
            else { return nil }
            let directory = root.appendingPathComponent("Frameworks")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            return Self(contents: root, info: info, frameworks: names, executable: binary,
                        libraries: MachOImports.linkedLibraries(at: binary))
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
            in contents: URL, info: [String: Any], linkedLibraries: LibraryReader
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
                  desktop.engine()?.runtime == .electron else { return nil }
            return desktop
        }
    }
}
