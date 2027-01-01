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
            let framework: URL

            var binary: URL {
                framework.appendingPathComponent(framework.deletingPathExtension().lastPathComponent)
                    .resolvingSymlinksInPath()
            }

            var electronVersion: String? {
                let url = framework.appendingPathComponent("Resources/Info.plist")
                guard runtime == .electron, let plist = DesktopBundle.dictionary(url, in: framework),
                      plist["CFBundleIdentifier"] as? String == "com.github.Electron.framework"
                else { return nil }
                return VersionSide.plistVersionField(plist["CFBundleVersion"])
            }
        }

        /// The main image must load this specific engine. Chromium's own
        /// launcher and CEF also ship Helper apps and Chromium data files.
        func engine(commands: (URL) -> MachOImports.LoadCommands? = MachOImports.loadCommands(at:)) -> Engine? {
            let names = frameworks.filter { $0.hasSuffix(".framework") }
            guard !names.isEmpty else { return nil }
            let resources = contents.appendingPathComponent("Resources")
            let archive = resources.appendingPathComponent("app.asar")
            let manifest = resources.appendingPathComponent("app/package.json")
            let defaultApp = resources.appendingPathComponent("default_app.asar")
            let hasPayload = [archive, manifest, defaultApp].contains { FileManager.default.fileExists(atPath: $0.path) }
            guard hasPayload || names.contains(where: { $0.hasSuffix(" Framework.framework") }),
                  ownsEntry, let header = commands(executable) else { return nil }

            let imports = header.imports(at: executable, matching: [
                "_ElectronMain", "_ChromeMain", "_cef_initialize", "_dlopen", "_dlsym",
            ])
            let dynamic = imports["_dlopen"] != nil && imports["_dlsym"] != nil
            let strings = dynamic ? AppRuntimeDetector.cstrings(at: executable, commands: header) : nil
            func references(_ name: String, in table: Data? = nil) -> Bool {
                guard let bytes = table ?? strings else { return false }
                return bytes.starts(with: (name + "\0").utf8)
                    || RuntimeComposition.contains(bytes, "\0" + name + "\0")
            }
            // dlopen/dlsym also serve unrelated plugins. Chrome's launcher
            // stores the framework path as a static array, while CEF's loader
            // resolves its process and shutdown APIs alongside initialization.
            let dynamicChrome = references("ChromeMain")
            let constants = dynamicChrome ? AppRuntimeDetector.constants(at: executable) : nil
            let dynamicCEF = references("cef_initialize") && references("cef_execute_process")
                && references("cef_shutdown")
            var selected: Engine?
            for name in names where hasPayload || name.hasSuffix(" Framework.framework") {
                let directory = contents.appendingPathComponent("Frameworks")
                let framework = directory.appendingPathComponent(name)
                let stem = framework.deletingPathExtension().lastPathComponent
                let data = framework.appendingPathComponent("Resources")
                let binary = framework.appendingPathComponent(stem)
                func linked(_ symbol: String) -> Bool {
                    imports[symbol]?.contains { path in
                        guard libraries.contains(path) else { return false }
                        for prefix in ["@rpath/", "@executable_path/../Frameworks/", "@loader_path/../Frameworks/"]
                        where path.hasPrefix(prefix + name + "/") && path.hasSuffix("/" + stem) {
                            let target = directory.appendingPathComponent(String(path.dropFirst(prefix.count)))
                            return target.resolvingSymlinksInPath().path == binary.resolvingSymlinksInPath().path
                        }
                        return false
                    } == true
                }
                let electronEntry = linked("_ElectronMain") || (references("ElectronMain") &&
                    (references("\(name)/\(stem)") || references("Contents/Frameworks/\(name)/\(stem)")))
                func loadsChrome() -> Bool {
                    guard dynamicChrome else { return false }
                    for version in ["Versions/Current/", ""] {
                        let relative = "\(name)/\(version)\(stem)"
                        let path = "../Frameworks/" + relative
                        if (references(path) || references(path, in: constants)),
                           directory.appendingPathComponent(relative).resolvingSymlinksInPath().path
                            == binary.resolvingSymlinksInPath().path { return true }
                    }
                    return false
                }
                let chromiumEntry = name.hasSuffix(" Framework.framework")
                    && (linked("_ChromeMain") || linked("_cef_initialize") || loadsChrome()
                        || (name == "Chromium Embedded Framework.framework" && dynamicCEF))
                guard electronEntry || chromiumEntry,
                      Self.contains(framework, in: contents), Self.file(binary, in: framework),
                      MachOImports.loadCommands(at: binary) != nil else { continue }
                let runtime: AppRuntime
                if electronEntry {
                    guard validArchive(archive) || unpackedApplication(manifest) || validArchive(defaultApp)
                    else { continue }
                    runtime = .electron
                } else {
                    guard name != "Electron Framework.framework",
                          Self.file(data.appendingPathComponent("icudtl.dat"), in: framework),
                          Self.file(data.appendingPathComponent("resources.pak"), in: framework) else { continue }
                    // Some rebranded Electron distributions replace ElectronMain
                    // with ChromeMain. Require a matching ASAR and integrity record.
                    let integrity = info["ElectronAsarIntegrity"] as? [String: Any]
                    if linked("_ChromeMain"), let record = integrity?["Resources/app.asar"] as? [String: Any],
                       record["algorithm"] as? String == "SHA256", let hash = record["hash"] as? String,
                       hash.count == 64, validArchive(archive, digest: hash) {
                        runtime = .electron
                    } else {
                        runtime = .chromium
                    }
                }
                // Two different qualifying images cannot share one version.
                guard selected == nil else { return nil }
                selected = Engine(runtime: runtime, framework: framework)
            }
            return selected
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
