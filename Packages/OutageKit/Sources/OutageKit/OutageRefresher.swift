import Foundation

public struct RefreshResult: Sendable {
    /// The snapshot before the update (`nil` at the first start).
    public let previous: Snapshot?
    public let snapshot: Snapshot
}

/// One update cycle: load → save. Gives the old snapshot for the comparison.
public struct OutageRefresher: Sendable {
    public let api: OutageAPI
    public let store: SharedStore

    public init(api: OutageAPI = OutageAPI(), store: SharedStore) {
        self.api = api
        self.store = store
    }

    public func refresh(now: Date = .now) async throws -> RefreshResult {
        let old = store.loadSnapshot()
        let new = try await api.fetchSnapshot(now: now)
        try store.saveSnapshot(new)
        return RefreshResult(previous: old, snapshot: new)
    }
}
