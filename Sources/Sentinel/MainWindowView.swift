import SwiftUI
import SentinelCore

enum ConnectionFilter: String, CaseIterable {
    case all = "All"
    case flagged = "Flagged"
    case blocked = "Blocked"
}

enum UsageRange: String, CaseIterable {
    case today = "Today"
    case yesterday = "Yesterday"
    case allTime = "All time"
}

struct MainWindowView: View {
    @EnvironmentObject var state: AppState
    @State private var selectedSender: String? = nil  // nil = "All Apps"
    @State private var filter: ConnectionFilter = .all
    @State private var selectedConnection: ConnectionRecord.ID? = nil
    @State private var started = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SenderSidebar(selectedSender: $selectedSender)
        } content: {
            ConnectionListPane(
                selectedSender: selectedSender,
                filter: $filter,
                selectedConnection: $selectedConnection
            )
        } detail: {
            if let id = selectedConnection, let record = state.connections.first(where: { $0.id == id }) {
                ConnectionDetailPane(record: record)
            } else {
                emptyDetail
            }
        }
        .navigationSplitViewStyle(.balanced)
        // NavigationSplitView already provides its own native sidebar-toggle
        // button in the toolbar once given a columnVisibility binding — an
        // extra manual one here just duplicated it (two icons shown side by
        // side). Removed; the native one already does the hover/tooltip
        // behavior that was asked for.
        .task {
            guard !started else { return }
            started = true
            state.startAll()
        }
    }

    private var emptyDetail: some View {
        VStack(spacing: 10) {
            PredatorMark(color: .chip.opacity(0.4), size: 36)
            Text("Select a connection")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}

// MARK: - Sidebar ("Who's sending")

struct SenderSidebar: View {
    @EnvironmentObject var state: AppState
    @Binding var selectedSender: String?

    private var totalBytes: Int64 {
        state.senders.reduce(0) { $0 + $1.bytesSent + $1.bytesReceived }
    }

    private var totalFlagged: Int {
        state.senders.reduce(0) { $0 + $1.flaggedCount }
    }

    var body: some View {
        List(selection: $selectedSender) {
            Section {
                SenderRow(
                    name: "All Apps",
                    bytes: totalBytes,
                    badgeCount: totalFlagged,
                    isEverything: true
                )
                .tag(String?.none)
            }

            Section("Applications · \(state.senders.count)") {
                ForEach(state.senders.sorted { ($0.bytesSent + $0.bytesReceived) > ($1.bytesSent + $1.bytesReceived) }) { sender in
                    SenderRow(
                        name: sender.processName,
                        bytes: sender.bytesSent + sender.bytesReceived,
                        badgeCount: sender.flaggedCount,
                        isEverything: false
                    )
                    .tag(String?.some(sender.processName))
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 230)
    }
}

struct SenderRow: View {
    let name: String
    let bytes: Int64
    let badgeCount: Int
    let isEverything: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 12, weight: isEverything ? .bold : .medium))
                Text(ByteFormat.string(bytes))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if badgeCount > 0 {
                Text("\(badgeCount)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(isEverything ? Color.chip : Color.chip.opacity(0.75)))
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Content (connection list)

struct ConnectionListPane: View {
    @EnvironmentObject var state: AppState
    let selectedSender: String?
    @Binding var filter: ConnectionFilter
    @Binding var selectedConnection: ConnectionRecord.ID?

    private var scoped: [ConnectionRecord] {
        state.connections.filter { selectedSender == nil || $0.processName == selectedSender }
    }

    private var filtered: [ConnectionRecord] {
        let byFilter: [ConnectionRecord]
        switch filter {
        case .all: byFilter = scoped
        case .flagged: byFilter = scoped.filter(\.isFlagged)
        case .blocked: byFilter = scoped.filter(\.isBlocked)
        }
        return byFilter.sorted { ($0.bytesSent + $0.bytesReceived) > ($1.bytesSent + $1.bytesReceived) }
    }

    @State private var usageRange: UsageRange = .today

    private var headerTotal: Int64 {
        switch usageRange {
        case .today: return state.dailyUsage.today()
        case .yesterday: return state.dailyUsage.yesterday()
        case .allTime: return state.dailyUsage.allTime()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                usageBar
            }
            .background(.regularMaterial)
            Divider()
            filterBar
            Divider()

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text("Nothing here yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(selection: $selectedConnection) {
                    ForEach(filtered) { record in
                        ConnectionRow(record: record)
                            .tag(record.id)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationSplitViewColumnWidth(min: 380, ideal: 480)
    }

    // Identity strip: who we are and whether we're watching. Nothing else —
    // the usage number gets its own row below instead of competing for
    // space here.
    private var header: some View {
        HStack(spacing: 8) {
            PredatorMark(color: .chip, size: 18)
            Text("STALKR")
                .font(.system(size: 13, weight: .bold, design: .rounded))
            HStack(spacing: 4) {
                Circle().fill(.green).frame(width: 5, height: 5)
                Text("Watching")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            domainVisibilityToggle
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) {
            if let error = state.domainVisibilityError {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // Usage gets its own quiet row, not stacked into the title bar.
    private var usageBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(ByteFormat.string(headerTotal))
                .font(.system(size: 20, weight: .bold, design: .rounded))
            Text(usageRange.rawValue.lowercased())
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Picker("", selection: $usageRange) {
                ForEach(UsageRange.allCases, id: \.self) { r in
                    Text(r.rawValue).tag(r)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
            .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var domainVisibilityToggle: some View {
        Button {
            if state.domainVisibilityOn {
                state.disableDomainVisibility()
            } else {
                state.enableDomainVisibility()
            }
        } label: {
            HStack(spacing: 5) {
                if state.domainVisibilityBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: state.domainVisibilityOn ? "eye.fill" : "eye.slash")
                }
                Text(state.domainVisibilityOn ? "Real domains: On" : "Real domains: Off")
            }
            .font(.system(size: 10.5, weight: .medium))
        }
        .buttonStyle(.bordered)
        .tint(state.domainVisibilityOn ? .green : .secondary)
        .disabled(state.domainVisibilityBusy)
        .help("Runs a local DNS proxy so connections show the real domain queried, not just the IP. Requires an admin prompt to change your DNS settings.")
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            ForEach(ConnectionFilter.allCases, id: \.self) { f in
                let count = countFor(f)
                Button {
                    filter = f
                } label: {
                    HStack(spacing: 4) {
                        Text(f.rawValue)
                        if count > 0 {
                            Text("\(count)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 11, weight: filter == f ? .semibold : .regular))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(filter == f ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.clear))
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("Worst first")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func countFor(_ f: ConnectionFilter) -> Int {
        switch f {
        case .all: return scoped.count
        case .flagged: return scoped.filter(\.isFlagged).count
        case .blocked: return scoped.filter(\.isBlocked).count
        }
    }
}

struct ConnectionRow: View {
    let record: ConnectionRecord

    private var isSuspicious: Bool { record.isBlocked || record.isFlagged }

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(isSuspicious ? Color.chip : Color.clear)
                .frame(width: 3)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.host)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSuspicious ? Color.chip : .primary)
                        .lineLimit(1)
                    if let company = record.trackerCompany {
                        Text("\(record.processName) → \(company)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.chip.opacity(0.85))
                            .lineLimit(1)
                    } else {
                        Text(record.processName)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if record.isThreat {
                    Text("Threat")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.3)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.chipDeep))
                } else if record.isBlocked {
                    Text("Stopped")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.3)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.chip))
                } else if record.isFlagged {
                    Text("Tracker")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.3)
                        .foregroundStyle(Color.chip)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.chip.opacity(0.4), lineWidth: 1))
                }

                Text(ByteFormat.string(record.bytesSent + record.bytesReceived))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .trailing)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 10)
        }
        .background(isSuspicious ? Color.chip.opacity(0.06) : Color.clear)
    }
}

// MARK: - Detail pane

struct ConnectionDetailPane: View {
    @EnvironmentObject var state: AppState
    let record: ConnectionRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.host)
                        .font(.system(size: 16, weight: .bold))
                    if let company = record.trackerCompany {
                        Text(company)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                if let band = record.threatBand {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.chipDeep)
                            .frame(width: 3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reported malicious — \(band)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.chipDeep)
                            Text("Matched the KRYPTIK threat feed. Sources: \(record.threatSources.joined(separator: ", "))")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.chipDeep.opacity(0.1)))
                }

                if let company = record.trackerCompany {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.chip)
                            .frame(width: 3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Identified: \(company)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.chip)
                            Text("A third-party service that tracks app or site usage for analytics.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.chip.opacity(0.08)))
                }

                Button {
                    state.toggleBlock(for: record.id)
                } label: {
                    HStack {
                        Image(systemName: record.isBlocked ? "arrow.uturn.backward" : "hand.raised.fill")
                        Text(record.isBlocked ? "Allow again" : "Stop this connection")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Color.chip)

                if record.isBlocked {
                    Text("Stopped system-wide via /etc/hosts. \"Allow again\" restores it immediately.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                if let error = state.blockErrorMessage {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                }

                Divider()

                VStack(alignment: .leading, spacing: 10) {
                    statRow("Sent", ByteFormat.string(record.bytesSent))
                    statRow("Received", ByteFormat.string(record.bytesReceived))
                    statRow("Connections", "\(record.connectionCount)")
                    statRow("First seen", record.firstSeen.formatted(date: .omitted, time: .shortened))
                    statRow("Last seen", record.lastSeen.formatted(date: .omitted, time: .shortened))
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("Used by")
                        .font(.system(size: 11, weight: .semibold))
                    Text(record.processName)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .background(.regularMaterial)
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
        }
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
