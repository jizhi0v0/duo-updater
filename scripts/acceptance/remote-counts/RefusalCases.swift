
// The real SSH read reports a refused mux channel only when the dispatcher
// requests it. A final refusal is the terminal command failure.
extension RemoteLinuxClient {
    public static func exerciseRefusals() async throws {
        actor Attempts {
            var flags: [String: [Bool]] = [:]
            var delivered: [String] = []
            func run(_ query: LinuxSourceQuery, refusal: Bool) -> Result<LinuxPackageSnapshot, any Error> {
                let key = query.source.id + "-" + query.operation.rawValue
                flags[key, default: []].append(refusal)
                if refusal { return .failure(SSHSession.ChannelRefused()) }
                return .failure(RemoteLinuxError.commandFailed(stage: query.operation.rawValue, status: 255))
            }
            func receive(_ source: String, operation: LinuxPackageOperation, result: Result<LinuxPackageSnapshot, any Error>) {
                if case .failure(let error) = result, case RemoteLinuxError.commandFailed(_, 255) = error {
                    delivered.append(source + "-" + operation.rawValue)
                }
            }
            func matches(_ expected: [String: [Bool]]) -> Bool {
                flags == expected && delivered.sorted() == expected.keys.sorted()
            }
        }
        let retry = [true, true, true, false]
        let second = LinuxPackageSource(id: "other", group: "Other", operations: ["check": [2]])
        for operations in [[LinuxPackageOperation.check], [.list, .check], [.list]] {
            let attempts = Attempts()
            let sources: [LinuxPackageSource] = operations == [.check] ? [.legacy, second] : [.legacy]
            try await dispatchQueries(sources, operations: operations, run: { query, refusal in
                await attempts.run(query, refusal: refusal)
            }, missingInventory: { ["apt"] }, receive: { source, operation, result in
                await attempts.receive(source, operation: operation, result: result)
            })
            var expected = ["apt-list": operations.count == 2 ? retry : [false]]
            if operations.contains(.check) { expected["apt-check"] = retry }
            if operations == [.check] { expected["other-check"] = retry }
            guard await attempts.matches(expected) else { throw RemoteLinuxError.invalidResponse }
        }
    }
}
