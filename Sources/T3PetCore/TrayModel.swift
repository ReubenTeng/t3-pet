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
        let order: [ThreadState] = [.needsInput, .blocked, .ready, .running]
        return TrayModel(sections: order.compactMap { state in
            guard let group = groups[state] else { return nil }
            let rows = group.sorted { $0.updatedAt > $1.updatedAt }
            let visible = state == .running ? Array(rows.prefix(max(0, runningLimit))) : rows
            return TraySection(state: state, rows: visible, hiddenCount: rows.count - visible.count)
        })
    }
}
