import SwiftUI
import SentinelCore

enum SentinelTab: String, CaseIterable {
    case alerts = "Alerts"
    case network = "Network"

    var symbol: String {
        switch self {
        case .alerts: return "bell.badge.fill"
        case .network: return "dot.radiowaves.left.and.right"
        }
    }
}

/// Aggressive crimson accent, layered over the frosted "silicon" glass material.
extension Color {
    static let chip = Color(red: 0.92, green: 0.16, blue: 0.22)
    static let chipDeep = Color(red: 0.62, green: 0.08, blue: 0.14)
}

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var tab: SentinelTab = .alerts
    @State private var started = false

    private var systemStatusColor: Color {
        if state.connections.contains(where: \.isThreat) { return .chipDeep }
        if state.connections.contains(where: \.isFlagged) { return .stalkrWarning }
        return .stalkrNominal
    }

    var body: some View {
        ZStack {
            Color.stalkrBase
            BackdropGlow()

            VStack(spacing: 0) {
                header
                statusRow
                tabBar
                content
            }
        }
        .task {
            guard !started else { return }
            started = true
            state.startAll()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.stalkrSurfaceRaised)
                    .frame(width: 26, height: 26)
                PredatorMark(color: .chip, size: 14)
            }
            .glassEffect(.regular, in: .circle)
            Text("STALKR")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .tracking(0.5)
                .foregroundStyle(Color.stalkrTextPrimary)
                .shadow(color: Color.stalkrViolet.opacity(0.45), radius: 5)
            Circle()
                .fill(systemStatusColor)
                .frame(width: 5, height: 5)
                .shadow(color: systemStatusColor, radius: 3)
            Spacer()
            criticalCountBadge
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var criticalCountBadge: some View {
        let criticalCount = state.alerts.filter { $0.severity == .critical }.count
        return Group {
            if criticalCount > 0 {
                Text("\(criticalCount)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.chipDeep))
            }
        }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            StatusBadge(label: "Network", status: state.networkStatus)
            StatusBadge(label: "DNS", status: state.dnsStatus)
            StatusBadge(label: "Files", status: state.fileStatus)
            StatusBadge(label: "Behavior", status: state.eslStatus, mutedWhenInactive: true)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var tabBar: some View {
        GlassEffectContainer {
            HStack(spacing: 8) {
                ForEach(SentinelTab.allCases, id: \.self) { t in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { tab = t }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: t.symbol)
                                .font(.system(size: 11, weight: .semibold))
                            Text(t.rawValue)
                                .font(.system(size: 12, weight: tab == t ? .semibold : .medium))
                        }
                        .foregroundStyle(tab == t ? Color.stalkrTextPrimary : Color.stalkrTextSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(
                        tab == t ? .regular.tint(.stalkrViolet.opacity(0.25)).interactive() : .regular.interactive(),
                        in: .rect(cornerRadius: 7)
                    )
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .alerts:
            alertsList
        case .network:
            networkList
        }
    }

    private var alertsList: some View {
        Group {
            if state.alerts.isEmpty {
                emptyState(icon: "checkmark.shield", text: "No alerts yet. STALKR is watching.")
            } else {
                VStack(spacing: 0) {
                    HStack {
                        if let summary = state.xprotectSummary {
                            Text("Apple XProtect: \(summary)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.stalkrTextSecondary)
                        }
                        Spacer()
                        Button("Clear") { state.clearAlerts() }
                            .font(.system(size: 10.5))
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.stalkrTextSecondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(state.alerts) { alert in
                                AlertRow(alert: alert)
                            }
                        }
                        .padding(12)
                    }
                }
            }
        }
    }

    private var networkByProcess: [(name: String, events: [NetworkEvent])] {
        var grouped: [String: [NetworkEvent]] = [:]
        for e in state.networkEvents { grouped[e.processName, default: []].append(e) }
        return grouped
            .map { (name: $0.key, events: $0.value.reversed()) }
            .sorted { $0.events.count > $1.events.count }
    }

    private var networkList: some View {
        Group {
            if state.networkEvents.isEmpty {
                emptyState(icon: "network", text: "No active outbound connections seen yet.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(networkByProcess, id: \.name) { group in
                            ProcessNetworkGroup(processName: group.name, events: group.events)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func emptyState(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Color.stalkrSurfaceRaised)
                    .frame(width: 52, height: 52)
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(Color.chip.opacity(0.8))
            }
            .glassEffect(.regular, in: .circle)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Color.stalkrTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
            Spacer()
        }
    }
}

struct StatusBadge: View {
    let label: String
    let status: MonitorStatus
    /// Behavior monitoring needs root + Full Disk Access this app doesn't
    /// request, so its non-running states are an expected limitation, not
    /// something gone wrong — shown as calm and neutral instead of alarming.
    var mutedWhenInactive: Bool = false

    private var color: Color {
        if mutedWhenInactive, status != .running { return Color.stalkrTextSecondary }
        switch status {
        case .running: return .stalkrNominal
        case .stopped: return Color.stalkrTextSecondary
        case .permissionDenied: return .stalkrWarning
        case .error: return .chipDeep
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .shadow(color: color.opacity(0.7), radius: status == .running ? 3 : 0)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.stalkrTextSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: .capsule)
    }
}

struct ProcessNetworkGroup: View {
    let processName: String
    let events: [NetworkEvent]
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.12)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.stalkrTextSecondary)
                        .frame(width: 10)
                    Text(processName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.stalkrTextPrimary)
                    Spacer()
                    Text("\(events.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.stalkrTextSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.stalkrSurfaceRaised))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(events.prefix(20)) { e in
                        Text("\(e.remoteAddress):\(e.remotePort)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color.stalkrTextSecondary)
                            .padding(.leading, 26)
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.stalkrSurface))
    }
}

struct AlertRow: View {
    let alert: SentinelAlert

    private var color: Color {
        switch alert.severity {
        case .critical: return .chipDeep
        case .warning: return .stalkrWarning
        case .info: return Color.chip
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(alert.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.stalkrTextPrimary)
                    .lineLimit(1)
                Text(alert.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.stalkrTextSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
        .padding(10)
        .glassEffect(.regular.tint(color.opacity(0.08)), in: .rect(cornerRadius: 9))
        .help(alert.fullDetail ?? alert.detail)
    }
}
