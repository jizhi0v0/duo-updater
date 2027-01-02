
extension LinuxPackageSource {
    public static let countCheckOnly = Self(id: "apt", group: "APT", operations: ["check": [1]])
    public static let countNewSchema = Self(id: "apt", group: "APT", operations: ["list": [2]])
    public static let countOther = Self(id: "tools", group: "Tools", operations: ["list": [1]])
}

extension LinuxPackageSnapshot {
    public static func inventorySample(_ name: String, date: Date, sensitive: Bool = false) throws -> Self {
        let row = LinuxPackageRow(name: name, architecture: "arm64", installedVersion: "2.0",
                                  held: true, candidateVersion: sensitive ? "private-version" : nil,
                                  candidateSources: sensitive ? ["private-repo"] : nil)
        var list = Self(sourceID: "apt", peer: try countSecurity().peer, operation: .list, schema: 1,
                        cli: .init(version: "0.5.0", build: nil, channel: nil), receivedAt: date,
                        packages: [row], summary: nil, wireOutput: sensitive ? Data("private-wire".utf8) : nil)
        if sensitive {
            let output = "/private-bin/apt\nSTATUS='/private-status'\nLISTS='/private-lists'\n"
            guard let paths = LinuxAPTPaths(Data(output.utf8)) else { throw RemoteLinuxError.invalidResponse }
            list.aptPaths = paths
        }
        return list
    }
}

extension LinuxPackageSnapshot {
    public static func otherAccount() throws -> RemoteLinuxClient.Security {
        try .init(diagnostic: """
        debug1: Authenticating to host:22 as 'another'
        debug1: Server host key: ssh-ed25519 SHA256:fixture
        """)
    }
}
