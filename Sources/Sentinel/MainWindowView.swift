import SwiftUI
import SentinelCore

// MARK: - Design tokens
//
// Deliberately not NavigationSplitView/List: those two components *are* the
// generic "default macOS app" look this was built to get away from — their
// vibrancy materials, selection highlight and row chrome are system-drawn
// and can't be fully restyled. Everything below is drawn by us instead, flat,
// with one signature device (the status rail) carrying all the color, and
// monospace reserved strictly for genuine data (hosts, bytes, counts) —
// never used decoratively on labels or prose.
extension Color {
    /// Near-black, not pure black — a VAPT/terminal console base rather than
    /// the earlier navy-tinted dark mode.
    static let stalkrBase = Color(red: 0.027, green: 0.027, blue: 0.035)
    static let stalkrSurface = Color(red: 0.055, green: 0.055, blue: 0.067)
    static let stalkrSurfaceRaised = Color(red: 0.086, green: 0.082, blue: 0.102)
    static let stalkrTextPrimary = Color(red: 0.93, green: 0.93, blue: 0.95)
    static let stalkrTextSecondary = Color(red: 0.55, green: 0.56, blue: 0.62)
    static let stalkrHairline = Color.white.opacity(0.07)
    /// Nominal/clean status — a cold cyan, not the generic SaaS acid-green.
    static let stalkrNominal = Color(red: 0.24, green: 0.74, blue: 0.80)
    /// A tracker/medium-severity finding — amber, matched to real SOC dashboards.
    static let stalkrWarning = Color(red: 0.88, green: 0.62, blue: 0.22)
    /// The signature glow accent — a pentest-report violet, used for emphasis
    /// and the active/selected state, never for severity (that stays
    /// cyan/amber/crimson so color keeps one consistent meaning).
    static let stalkrViolet = Color(red: 0.60, green: 0.40, blue: 0.98)
    static let stalkrViolet2 = Color(red: 0.90, green: 0.42, blue: 0.70)
}

/// The backdrop the glass panels actually refract against — plain flat black
/// behind a glass material looks identical to a solid fill, so this gives it
/// something to show through: a dark radial glow in the corners, violet and
/// the brand crimson, very low intensity.
struct BackdropGlow: View {
    var body: some View {
        ZStack {
            Color.stalkrBase
            RadialGradient(
                colors: [Color.stalkrViolet.opacity(0.16), .clear],
                center: .topLeading, startRadius: 0, endRadius: 420
            )
            RadialGradient(
                colors: [Color.chip.opacity(0.10), .clear],
                center: .bottomTrailing, startRadius: 0, endRadius: 480
            )
        }
    }
}

/// A faint dot-matrix field, the kind of background texture a vulnerability
/// scan's topology map or terminal output leaves behind — pure texture, at
/// low enough opacity that it never competes with real data on top of it.
struct ScanGrid: View {
    var tint: Color = .stalkrViolet
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 14
            var x: CGFloat = 0
            while x < size.width {
                var y: CGFloat = 0
                while y < size.height {
                    let rect = CGRect(x: x, y: y, width: 1, height: 1)
                    context.fill(Path(ellipseIn: rect), with: .color(tint.opacity(0.14)))
                    y += spacing
                }
                x += spacing
            }
        }
        .allowsHitTesting(false)
    }
}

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
    @State private var selectedSender: String? = nil  // nil = all apps
    @State private var filter: ConnectionFilter = .all
    @State private var selectedConnection: ConnectionRecord.ID? = nil
    @State private var started = false
    @State private var sidebarCollapsed = false

    /// The one element that carries color in this whole design: an ambient
    /// rail down the window's left edge, reflecting the worst thing
    /// currently true about the system — the way a recording light or a
    /// network tap's LED would.
    private var systemStatusColor: Color {
        if state.connections.contains(where: \.isThreat) { return .chipDeep }
        if state.connections.contains(where: \.isFlagged) { return .stalkrWarning }
        return .stalkrNominal
    }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(systemStatusColor)
                .shadow(color: systemStatusColor.opacity(0.8), radius: 4)
                .frame(width: 3)

            if !sidebarCollapsed {
                SenderSidebar(selectedSender: $selectedSender)
                    .frame(width: 220)
            }

            VStack(spacing: 0) {
                topStrip
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                HStack(spacing: 0) {
                    ConnectionListPane(
                        selectedSender: selectedSender,
                        filter: $filter,
                        selectedConnection: $selectedConnection
                    )
                    .frame(minWidth: 380, idealWidth: 460)

                    Group {
                        if let id = selectedConnection, let record = state.connections.first(where: { $0.id == id }) {
                            ConnectionDetailPane(record: record)
                        } else {
                            emptyDetail
                        }
                    }
                    .frame(minWidth: 300)
                }
            }
        }
        .background(BackdropGlow())
        .frame(minWidth: 860, minHeight: 520)
        .task {
            guard !started else { return }
            started = true
            state.startAll()
        }
    }

    private var topStrip: some View {
        GlassEffectContainer {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { sidebarCollapsed.toggle() }
                } label: {
                    Image(systemName: "sidebar.left")
                        .foregroundStyle(Color.stalkrTextSecondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 8))
                .help(sidebarCollapsed ? "Show the app list" : "Hide the app list")

                PredatorMark(color: .chip, size: 16)
                Text("STALKR")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.stalkrTextPrimary)
                    .tracking(0.5)
                    .shadow(color: Color.stalkrViolet.opacity(0.5), radius: 6)

                Spacer()
                domainVisibilityToggle
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular.tint(systemStatusColor.opacity(0.14)), in: .rect(cornerRadius: 14))
            .animation(.easeInOut(duration: 0.4), value: systemStatusColor)
            .overlay(alignment: .bottom) {
                if let error = state.domainVisibilityError {
                    Text(error)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.stalkrTextSecondary)
                        .padding(.bottom, 2)
                        .offset(y: 18)
                }
            }
        }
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
            .foregroundStyle(state.domainVisibilityOn ? Color.stalkrNominal : Color.stalkrTextSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .glassEffect(
            state.domainVisibilityOn ? .regular.tint(.stalkrNominal.opacity(0.3)).interactive() : .regular.interactive(),
            in: .rect(cornerRadius: 7)
        )
        .disabled(state.domainVisibilityBusy)
        .help("Runs a local DNS proxy so connections show the real domain queried, not just the IP. Requires an admin prompt to change your DNS settings.")
    }

    private var emptyDetail: some View {
        VStack(spacing: 10) {
            PredatorMark(color: Color.stalkrTextSecondary.opacity(0.5), size: 36)
            Text("Select a connection")
                .font(.system(size: 12))
                .foregroundStyle(Color.stalkrTextSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 0))
    }
}

// MARK: - Sidebar

struct SenderSidebar: View {
    @EnvironmentObject var state: AppState
    @Binding var selectedSender: String?

    private var totalBytes: Int64 {
        state.senders.reduce(0) { $0 + $1.bytesSent + $1.bytesReceived }
    }

    private var totalFlagged: Int {
        state.senders.reduce(0) { $0 + $1.flaggedCount }
    }

    private var sortedSenders: [SenderSummary] {
        state.senders.sorted { ($0.bytesSent + $0.bytesReceived) > ($1.bytesSent + $1.bytesReceived) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                SenderRow(
                    name: "All apps",
                    bytes: totalBytes,
                    badgeCount: totalFlagged,
                    isEverything: true,
                    isSelected: selectedSender == nil
                )
                .onTapGesture { selectedSender = nil }

                Divider().overlay(Color.stalkrHairline).padding(.vertical, 6)

                Text("\(state.senders.count) applications")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.stalkrTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 2)

                ForEach(sortedSenders) { sender in
                    SenderRow(
                        name: sender.processName,
                        bytes: sender.bytesSent + sender.bytesReceived,
                        badgeCount: sender.flaggedCount,
                        isEverything: false,
                        isSelected: selectedSender == sender.processName
                    )
                    .onTapGesture { selectedSender = sender.processName }
                }
            }
            .padding(.vertical, 10)
        }
        .background {
            ScanGrid().opacity(0.5)
        }
        .glassEffect(.regular.tint(.stalkrViolet.opacity(0.05)), in: .rect(cornerRadius: 0))
    }
}

struct SenderRow: View {
    let name: String
    let bytes: Int64
    let badgeCount: Int
    let isEverything: Bool
    let isSelected: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 12, weight: isEverything || isSelected ? .semibold : .regular))
                    .foregroundStyle(Color.stalkrTextPrimary)
                Text(ByteFormat.string(bytes))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.stalkrTextSecondary)
            }
            Spacer()
            if badgeCount > 0 {
                Text("\(badgeCount)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.stalkrWarning))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background {
            if isSelected {
                Color.clear.glassEffect(.regular.tint(.stalkrViolet.opacity(0.28)), in: .rect(cornerRadius: 7))
            }
        }
        .contentShape(Rectangle())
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
            usageBar
            Divider().overlay(Color.stalkrHairline)
            filterBar
            Divider().overlay(Color.stalkrHairline)

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.stalkrTextSecondary.opacity(0.5))
                    Text(filter == .all ? "No outbound connections seen yet for this app." : "Nothing matches this filter.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.stalkrTextSecondary)
                    if filter == .all && selectedSender != nil {
                        Text("Checked every 2 seconds — some system services (like mDNSResponder) mostly talk over local multicast rather than routed connections, so they may rarely or never show one here.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.stalkrTextSecondary.opacity(0.7))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 260)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { record in
                            ConnectionRow(record: record, isSelected: selectedConnection == record.id)
                                .onTapGesture { selectedConnection = record.id }
                            Divider().overlay(Color.stalkrHairline)
                        }
                    }
                }
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 0))
    }

    private var usageBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(ByteFormat.string(headerTotal))
                .font(.system(size: 19, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.stalkrTextPrimary)
                .shadow(color: Color.stalkrViolet.opacity(0.4), radius: 5)
            Text("sent \(usageRange.rawValue.lowercased())")
                .font(.system(size: 11))
                .foregroundStyle(Color.stalkrTextSecondary)
            Spacer()
            rangeTabs
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var rangeTabs: some View {
        GlassEffectContainer {
            HStack(spacing: 8) {
                ForEach(UsageRange.allCases, id: \.self) { r in
                    Button { usageRange = r } label: {
                        Text(r.rawValue)
                            .font(.system(size: 10.5, weight: usageRange == r ? .semibold : .regular))
                            .foregroundStyle(usageRange == r ? Color.stalkrTextPrimary : Color.stalkrTextSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(
                        usageRange == r ? .regular.tint(.stalkrViolet.opacity(0.25)).interactive() : .regular.interactive(),
                        in: .rect(cornerRadius: 6)
                    )
                }
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            GlassEffectContainer {
                HStack(spacing: 8) {
                    ForEach(ConnectionFilter.allCases, id: \.self) { f in
                        let count = countFor(f)
                        Button { filter = f } label: {
                            HStack(spacing: 4) {
                                Text(f.rawValue)
                                if count > 0 {
                                    Text("\(count)")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(Color.stalkrTextSecondary)
                                }
                            }
                            .font(.system(size: 11, weight: filter == f ? .semibold : .regular))
                            .foregroundStyle(filter == f ? Color.stalkrTextPrimary : Color.stalkrTextSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(
                            filter == f ? .regular.tint(.stalkrViolet.opacity(0.25)).interactive() : .regular.interactive(),
                            in: .rect(cornerRadius: 6)
                        )
                    }
                }
            }
            Spacer()
            Text("Worst first")
                .font(.system(size: 10))
                .foregroundStyle(Color.stalkrTextSecondary.opacity(0.7))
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
    let isSelected: Bool

    private var accentColor: Color? {
        if record.isThreat { return .chipDeep }
        if record.isFlagged { return .stalkrWarning }
        return nil
    }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(accentColor ?? Color.clear)
                .frame(width: 3)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.host)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(accentColor ?? Color.stalkrTextPrimary)
                        .lineLimit(1)
                    if let company = record.trackerCompany {
                        Text("\(record.processName) → \(company)")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.stalkrWarning.opacity(0.9))
                            .lineLimit(1)
                    } else {
                        Text(record.processName)
                            .font(.system(size: 10))
                            .foregroundStyle(Color.stalkrTextSecondary)
                    }
                }

                Spacer()

                if record.isThreat {
                    badge("Threat", fill: .chipDeep)
                } else if record.isBlocked {
                    badge("Stopped", fill: Color.stalkrTextSecondary)
                } else if record.isFlagged {
                    badge("Tracker", fill: .stalkrWarning)
                } else {
                    badge("Clean", fill: .stalkrNominal.opacity(0.7))
                }

                Text(ByteFormat.string(record.bytesSent + record.bytesReceived))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.stalkrTextSecondary)
                    .frame(width: 64, alignment: .trailing)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 11)
        }
        .background {
            if isSelected {
                Color.clear.glassEffect(.regular.tint(.stalkrViolet.opacity(0.22)), in: .rect(cornerRadius: 0))
            }
        }
        .contentShape(Rectangle())
    }

    private func badge(_ text: String, fill: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.3)
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 4).fill(fill))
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
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.stalkrTextPrimary)
                    if let company = record.trackerCompany {
                        Text(company)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.stalkrTextSecondary)
                    }
                }

                if let band = record.threatBand {
                    calloutCard(
                        accent: .chipDeep,
                        title: "Reported malicious — \(band)",
                        body: "Matched the KRYPTIK threat feed. Sources: \(record.threatSources.joined(separator: ", "))"
                    )
                }

                if let company = record.trackerCompany {
                    calloutCard(
                        accent: .stalkrWarning,
                        title: "Identified: \(company)",
                        body: "A third-party service that tracks app or site usage for analytics."
                    )
                }

                Button {
                    state.toggleBlock(for: record.id)
                } label: {
                    HStack {
                        Image(systemName: record.isBlocked ? "arrow.uturn.backward" : "hand.raised.fill")
                        Text(record.isBlocked ? "Allow again" : "Stop this connection")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.stalkrTextPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .glassEffect(
                    record.isBlocked ? .regular.interactive() : .regular.tint(.chip.opacity(0.22)).interactive(),
                    in: .rect(cornerRadius: 7)
                )

                if record.isBlocked {
                    Text("Stopped system-wide via /etc/hosts. \"Allow again\" restores it immediately.")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.stalkrTextSecondary)
                }

                if let error = state.blockErrorMessage {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.stalkrTextSecondary)
                }

                Divider().overlay(Color.stalkrHairline)

                VStack(alignment: .leading, spacing: 10) {
                    statRow("Sent", ByteFormat.string(record.bytesSent))
                    statRow("Received", ByteFormat.string(record.bytesReceived))
                    statRow("Connections", "\(record.connectionCount)")
                    statRow("First seen", record.firstSeen.formatted(date: .omitted, time: .shortened))
                    statRow("Last seen", record.lastSeen.formatted(date: .omitted, time: .shortened))
                }

                Divider().overlay(Color.stalkrHairline)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Used by")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.stalkrTextPrimary)
                    Text(record.processName)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.stalkrTextSecondary)
                }
            }
            .padding(16)
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 0))
    }

    private func calloutCard(accent: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Rectangle().fill(accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text(body)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.stalkrTextSecondary)
            }
            .padding(.vertical, 2)
        }
        .padding(.trailing, 10)
        .background(accent.opacity(0.08))
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Color.stalkrTextSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.stalkrTextPrimary)
        }
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
