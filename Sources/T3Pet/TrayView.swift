import SwiftUI
import T3PetCore

struct TrayThreadUsage: Equatable, Sendable {
    var costs: [String: Double] = [:]
    var topCost: [RankedThreadSpend] = []
    var contextWarnings: [String: Int] = [:]
}

struct TrayView: View {
    let snapshot: PetSnapshot
    let usage: [UsageSummary]
    let limits: [Provider: LimitStatus]
    let usageUnavailable: Bool
    let threadUsage: TrayThreadUsage
    let openThread: (String) -> Void

    var body: some View {
        ScrollView { contents }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false) }
    }

    var contents: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch snapshot.source {
            case .ok:
                if snapshot.petState == .idle { Text("No threads need attention.").foregroundStyle(.secondary) }
            case .t3NotRunning:
                Label("T3 Code is not running", systemImage: "moon.zzz").foregroundStyle(.secondary)
            case .error(let text):
                Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            ForEach(TrayModel.build(snapshot).sections) { section in
                VStack(alignment: .leading, spacing: 3) {
                    sectionLabel(section.state.trayTitle, color: section.state.trayColor)
                    ForEach(section.rows) { thread in
                        TrayThreadRow(thread: thread, usd: threadUsage.costs[thread.id],
                                      contextPercent: threadUsage.contextWarnings[thread.id]) { openThread(thread.id) }
                    }
                    if section.hiddenCount > 0 {
                        Text("\(section.hiddenCount) more running")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !threadUsage.topCost.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    sectionLabel("Top cost (7 days)")
                    ForEach(threadUsage.topCost) { ranked in topCostRow(ranked) }
                }
            }
            Divider()
            sectionLabel("Usage")
            ForEach(Provider.allCases.filter { provider in
                provider == .claude || provider == .codex || usage.contains { $0.provider == provider && $0.week.total > 0 }
            },
                    id: \.self) { provider in
                providerUsage(provider)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func topCostRow(_ ranked: RankedThreadSpend) -> some View {
        Button { openThread(ranked.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ranked.title).font(.callout.weight(.medium)).lineLimit(1)
                    if let project = ranked.projectName {
                        Text(project).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Text(cost(ranked.usd)).font(.caption).monospacedDigit().fixedSize()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionLabel(_ title: String, color: Color = .secondary) -> some View {
        Text(title.uppercased())
            .font(.system(.caption2, design: .monospaced, weight: .semibold))
            .tracking(0.65)
            .foregroundStyle(color)
            .accessibilityAddTraits(.isHeader)
    }

    private func providerUsage(_ provider: Provider) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(provider.displayName).font(.callout.weight(.semibold))
            if provider == .antigravity || provider == .geminiCLI {
                Text("No plan limit data on this Mac").font(.caption).foregroundStyle(.secondary)
            } else {
            switch limits[provider] {
            case .ok(let windows, _):
                ForEach(windows.indices, id: \.self) { index in limitBar(windows[index]) }
            case .noData(let reason):
                Text("No data: \(reason)").font(.caption).foregroundStyle(.secondary)
            case nil:
                Text("Checking limits…").font(.caption).foregroundStyle(.secondary)
            }
            }
            if let spend = usage.first(where: { $0.provider == provider }) {
                Text("Today \(cost(spend.todayUSD)) · 7d \(cost(spend.weekUSD))")
                    .help(tokens(spend))
                    .accessibilityHint(tokens(spend))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                spendBars(spend.daily)
            } else {
                Text(usageUnavailable ? "Spend unavailable" : "Scanning…")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func spendBars(_ daily: [DailySpend]) -> some View {
        let maxUSD = daily.compactMap(\.usd).max() ?? 0
        let maxTokens = max(daily.map(\.tokens).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(daily, id: \.day) { day in
                let fraction = day.usd.map { maxUSD > 0 ? $0 / maxUSD : 0 } ?? Double(day.tokens) / Double(maxTokens)
                RoundedRectangle(cornerRadius: 1.5).fill(.secondary.opacity(0.15))
                    .overlay(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.accentColor.opacity(day.usd == nil ? 0.45 : 1))
                            .frame(height: day.tokens == 0 ? 0 : max(2, 24 * min(fraction, 1)))
                    }
                    .frame(width: 14, height: 24)
                    .help(spendDayLabel(day))
            }
        }
        .frame(height: 24, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily spend: \(daily.map(spendDayLabel).joined(separator: "; "))")
    }

    private func spendDayLabel(_ day: DailySpend) -> String {
        let date = day.day.formatted(.dateTime.month(.abbreviated).day())
        return day.usd.map { "\(date): \(cost($0))" } ?? "\(date): \(day.tokens.formatted()) tokens, cost unknown"
    }

    private func limitBar(_ window: LimitWindow) -> some View {
        let used = window.usedPercent.formatted(.number.precision(.fractionLength(0...1))) + "%"
        let fraction = min(max(window.usedPercent / 100, 0), 1)
        let warning = window.usedPercent >= 90
        return HStack(spacing: 8) {
            Text(window.name).lineLimit(1).frame(width: 95, alignment: .leading)
            GeometryReader { track in
                Capsule().fill(.secondary.opacity(0.2))
                    .overlay(alignment: .leading) {
                        Capsule().fill(warning ? Color.orange : .accentColor)
                            .frame(width: track.size.width * fraction)
                    }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
            Text(used).monospacedDigit().foregroundStyle(warning ? Color.orange : Color.primary)
            Text(window.resetsAt.map { $0.formatted(.dateTime.month(.abbreviated).day().hour().minute()) } ?? "—")
                .foregroundStyle(.secondary).lineLimit(1)
                .accessibilityLabel(window.resetsAt.map { "Resets \($0.formatted())" } ?? "No reset time")
        }
        .font(.caption)
    }

    private func tokens(_ spend: UsageSummary) -> String {
        "Today: \(spend.today.total.formatted()) tokens (\(spend.todayUnpricedTokens.formatted()) unpriced). " +
            "7 days: \(spend.week.total.formatted()) tokens (\(spend.unpricedTokens.formatted()) unpriced)."
    }
}

private func cost(_ value: Double?) -> String {
    value.map { $0.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))) } ?? "—"
}

private struct TrayThreadRow: View {
    let thread: ThreadSummary
    let usd: Double?
    let contextPercent: Int?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: thread.state.traySymbol)
                    .foregroundStyle(thread.state.trayColor)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(thread.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                        if let contextPercent, thread.state == .running || thread.state == .needsInput {
                            Text("ctx \(contextPercent)%").font(.caption).monospacedDigit().fixedSize()
                                .foregroundStyle(.orange)
                                .accessibilityLabel("Context usage: \(contextPercent)%")
                        }
                        if let usd {
                            Text(cost(usd)).font(.caption).monospacedDigit().fixedSize()
                        }
                    }
                    HStack(spacing: 5) {
                        if let project = thread.projectName { Text(project).lineLimit(1) }
                        if thread.fromSubagent { Text("(subagent)") }
                        if thread.isStale { Text("stale?") }
                        Spacer(minLength: 0)
                        Text(thread.updatedAt, style: .relative).monospacedDigit().lineLimit(1).fixedSize()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private extension ThreadState {
    var trayTitle: String {
        switch self {
        case .needsInput: "Needs input"
        case .blocked: "Blocked"
        case .ready: "Ready"
        case .running: "Running"
        case .idle, .sleeping: ""
        }
    }

    var traySymbol: String {
        switch self {
        case .needsInput: "exclamationmark.bubble.fill"
        case .blocked: "xmark.octagon.fill"
        case .ready: "checkmark.circle.fill"
        case .running: "circle.dotted"
        case .idle, .sleeping: "circle"
        }
    }

    var trayColor: Color {
        switch self {
        case .needsInput: .red
        case .blocked: .orange
        case .ready: .green
        case .running: .blue
        case .idle, .sleeping: .secondary
        }
    }
}

extension Provider {
    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .geminiCLI: "Gemini CLI"
        }
    }
}
