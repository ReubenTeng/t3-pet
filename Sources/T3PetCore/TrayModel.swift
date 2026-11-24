public struct TraySection: Identifiable {
    public var id: ThreadState { state }
    public let state: ThreadState
    public let rows: [ThreadSummary]
    public let hiddenCount: Int
}

public struct TrayModel {
    public let sections: [TraySection]

    public static func build(_ snapshot: PetSnapshot, runningLimit: Int = 5) -> TrayModel {
        let groups = Dictionary(grouping: snapshot.threads, by: \.state)
        let stale = (groups[.idle] ?? []).filter(\.isStale).sorted { $0.updatedAt > $1.updatedAt }
        let order: [ThreadState] = [.needsInput, .blocked, .ready, .running]
        return TrayModel(sections: order.compactMap { state in
            let rows = (groups[state] ?? []).sorted { $0.updatedAt > $1.updatedAt }
            guard !rows.isEmpty || (state == .running && !stale.isEmpty) else { return nil }
            let visible = state == .running ? Array(rows.prefix(max(0, runningLimit))) : rows
            return TraySection(state: state, rows: state == .running ? visible + stale : visible,
                               hiddenCount: rows.count - visible.count)
        })
    }
}
