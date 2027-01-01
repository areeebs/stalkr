import SwiftUI
import SentinelCore

enum SentinelTab: String, CaseIterable {
    case alerts = "Alerts"
    case feed = "Live Feed"
    case network = "Network"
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

    var body: some View {
        ZStack {
            // Water-finish base: layered translucent materials read correctly
            // in both light and dark mode automatically (no manual color math).
            Rectangle()
                .fill(.regularMaterial)
            LinearGradient(
                colors: [Color.chip.opacity(0.10), Color.clear, Color.chipDeep.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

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
                    .fill(.ultraThinMaterial)
                    .frame(width: 26, height: 26)
                Circle()
                    .strokeBorder(Color.chip.opacity(0.5), lineWidth: 1)
                    .frame(width: 26, height: 26)
                PredatorMark(color: .chip, size: 14)
            }
            Text("STALKR")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .tracking(0.5)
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
                    .background(Capsule().fill(.red))
            }
        }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            StatusBadge(label: "Network", status: state.networkStatus)
            StatusBadge(label: "DNS", status: state.dnsStatus)
            StatusBadge(label: "Files", status: state.fileStatus)
            StatusBadge(label: "Behavior", status: state.eslStatus)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(SentinelTab.allCases, id: \.self) { t in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { tab = t }
                } label: {
                    Text(t.rawValue)
                        .font(.system(size: 12, weight: tab == t ? .semibold : .medium))
                        .foregroundStyle(tab == t ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(tab == t ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.clear))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(tab == t ? Color.chip.opacity(0.4) : Color.clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.05)))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .alerts:
            alertsList
        case .feed:
            feedList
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
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Clear") { state.clearAlerts() }
                            .font(.system(size: 10.5))
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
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

    private var feedList: some View {
        Group {
            if state.behaviorEvents.isEmpty && state.fileEvents.isEmpty {
                emptyState(icon: "waveform.path.ecg", text: state.eslStatus == .permissionDenied
                    ? "Behavior feed needs root + Full Disk Access. See setup."
                    : "Waiting for activity…")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(state.behaviorEvents.reversed()) { e in
                            FeedRow(eventType: e.eventType, processName: e.processName, detail: e.targetPath)
                        }
                    }
                    .padding(12)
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
                    .fill(.ultraThinMaterial)
                    .frame(width: 52, height: 52)
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(Color.chip.opacity(0.8))
            }
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
            Spacer()
        }
    }
}

struct StatusBadge: View {
    let label: String
    let status: MonitorStatus

    private var color: Color {
        switch status {
        case .running: return .green
        case .stopped: return .gray
        case .permissionDenied: return .orange
        case .error: return .red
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
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(.ultraThinMaterial)
        )
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

struct FeedRow: View {
    let eventType: String
    let processName: String
    let detail: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(eventType.uppercased())
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.chipDeep)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.chip.opacity(0.15)))
                .frame(minWidth: 46, alignment: .leading)
            Text(processName)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.04)))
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
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    Text(processName)
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer()
                    Text("\(events.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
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
                            .foregroundStyle(.secondary)
                            .padding(.leading, 26)
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.04)))
    }
}

struct AlertRow: View {
    let alert: SentinelAlert

    private var color: Color {
        switch alert.severity {
        case .critical: return .red
        case .warning: return .orange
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
                Text(alert.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(color.opacity(0.25), lineWidth: 1)
        )
    }
}
