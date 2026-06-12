import Foundation

public final class TrustPolicyStore: @unchecked Sendable {
    private let url: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(rootDirectory: URL) {
        self.url = rootDirectory.appendingPathComponent("trust-policy.json")
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.decoder = JSONDecoder()
    }

    public func load() -> TrustPolicy {
        guard let data = try? Data(contentsOf: url),
              let policy = try? decoder.decode(TrustPolicy.self, from: data) else {
            return TrustPolicy()
        }
        return policy
    }

    public func save(_ policy: TrustPolicy) {
        try? encoder.encode(policy).write(to: url, options: [.atomic])
    }
}
