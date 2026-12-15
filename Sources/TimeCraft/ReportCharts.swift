import SwiftUI
import Charts

/// One coloured share of the time (a client, project or task).
struct ChartSlice: Identifiable {
    let id: String
    let name: String
    let color: Color
    var seconds: Double
}

enum ChartBucket: String, CaseIterable, Identifiable {
    case day = "Day"
    case month = "Month"
    case year = "Year"
    var id: String { rawValue }
    var unit: Calendar.Component {
        switch self {
        case .day: return .day
        case .month: return .month
        case .year: return .year
        }
    }
}

struct BarPoint: Identifiable {
    let bucket: Date
    let slice: ChartSlice
    var id: String { "\(bucket.timeIntervalSince1970)-\(slice.id)" }
}

enum ChartData {
    /// Which slice an entry belongs to. "Day" grouping is charted by project.
    static func sliceKey(_ e: TimeEntry, by grouping: ReportGrouping, store: Store) -> ChartSlice? {
        guard let t = store.task(e.taskID) else { return nil }
        let p = store.project(t.projectID)
        let c = store.client(p?.clientID)
        let projectColor = Color(hex: p?.colorHex ?? "#888888")
        switch grouping {
        case .client:
            let color: Color
            if let c, let first = store.allProjectsSorted.first(where: { $0.clientID == c.id }) {
                color = Color(hex: first.colorHex)
            } else {
                color = .gray
            }
            return ChartSlice(id: c?.id.uuidString ?? "none", name: c?.name ?? "No client", color: color, seconds: 0)
        case .project, .day:
            return ChartSlice(id: p?.id.uuidString ?? "none", name: p?.name ?? "—", color: projectColor, seconds: 0)
        case .role:
            let r = store.roleSlice(for: e)
            return ChartSlice(id: r.id, name: r.name, color: r.color, seconds: 0)
        case .source:
            let r = store.sourceSlice(for: e)
            return ChartSlice(id: r.id, name: r.name, color: r.color, seconds: 0)
        case .task:
            // Tasks share their project's colour, in lighter shades so they stay apart.
            let siblings = p.map { store.tasks(for: $0.id) } ?? []
            let index = siblings.firstIndex(where: { $0.id == t.id }) ?? 0
            let shades: [Double] = [1.0, 0.72, 0.5, 0.35]
            return ChartSlice(id: t.id.uuidString, name: "\(p?.name ?? "—") › \(t.name)",
                              color: projectColor.opacity(shades[index % shades.count]), seconds: 0)
        }
    }

    static func slices(_ entries: [TimeEntry], by grouping: ReportGrouping, store: Store) -> [ChartSlice] {
        var dict: [String: ChartSlice] = [:]
        for e in entries {
            guard var s = sliceKey(e, by: grouping, store: store) else { continue }
            s.seconds = (dict[s.id]?.seconds ?? 0) + store.duration(e)
            dict[s.id] = s
        }
        return dict.values.filter { $0.seconds > 0 }.sorted { $0.seconds > $1.seconds }
    }

    static func bars(_ entries: [TimeEntry], by grouping: ReportGrouping, bucket: ChartBucket, store: Store) -> [BarPoint] {
        let cal = Calendar.current
        var dict: [String: BarPoint] = [:]
        for e in entries {
            guard var s = sliceKey(e, by: grouping, store: store),
                  let start = cal.dateInterval(of: bucket.unit, for: e.start)?.start else { continue }
            let key = "\(start.timeIntervalSince1970)-\(s.id)"
            s.seconds = (dict[key]?.slice.seconds ?? 0) + store.duration(e)
            dict[key] = BarPoint(bucket: start, slice: s)
        }
        // Biggest shares at the bottom of each stack.
        return dict.values.sorted {
            $0.bucket != $1.bucket ? $0.bucket < $1.bucket : $0.slice.seconds > $1.slice.seconds
        }
    }

    static func defaultBucket(for interval: DateInterval?, entries: [TimeEntry]) -> ChartBucket {
        let span: TimeInterval
        if let interval {
            span = interval.duration
        } else if let first = entries.map(\.start).min(), let last = entries.map(\.start).max() {
            span = last.timeIntervalSince(first)
        } else {
            span = 0
        }
        if span <= 45 * 86400 { return .day }
        if span <= 2 * 366 * 86400 { return .month }
        return .year
    }
}

private func percent(_ part: Double, of total: Double) -> String {
    total > 0 ? String(format: "%.0f%%", part / total * 100) : "–"
}

// MARK: - Donut chart

struct DistributionPie: View {
    @EnvironmentObject var store: Store
    let slices: [ChartSlice]
    @State private var hovered: String?

    private var total: Double { slices.reduce(0) { $0 + $1.seconds } }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            Chart(slices) { s in
                SectorMark(angle: .value("Time", s.seconds), innerRadius: .ratio(0.58), angularInset: 1.2)
                    .foregroundStyle(s.color)
                    .opacity(hovered == nil || hovered == s.id ? 1 : 0.3)
            }
            .chartLegend(.hidden)
            .chartOverlay { _ in
                GeometryReader { geo in
                    Rectangle().fill(Color.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let p): hovered = sliceID(at: p, in: geo.size)
                            case .ended: hovered = nil
                            }
                        }
                }
            }
            .overlay { centreLabel }
            .frame(width: 240, height: 240)

            legend
        }
    }

    @ViewBuilder
    private var centreLabel: some View {
        if let id = hovered, let s = slices.first(where: { $0.id == id }) {
            VStack(spacing: 2) {
                Text(s.name).readingFont(-2, bold: true).lineLimit(2).multilineTextAlignment(.center)
                Text(store.fmt(s.seconds)).readingFont(3, bold: true, digits: true)
                Text(percent(s.seconds, of: total)).readingFont(-2).foregroundStyle(.secondary)
            }
            .frame(width: 120)
            .allowsHitTesting(false)
        } else {
            VStack(spacing: 2) {
                Text("Total").readingFont(-2).foregroundStyle(.secondary)
                Text(store.fmt(total)).readingFont(3, bold: true, digits: true)
            }
            .allowsHitTesting(false)
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(slices) { s in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(s.color).frame(width: 12, height: 12)
                    Text(s.name).lineLimit(1)
                    Spacer(minLength: 12)
                    Text(store.fmt(s.seconds)).monospacedDigit().foregroundStyle(.secondary)
                    Text(percent(s.seconds, of: total)).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(hovered == s.id ? Color.secondary.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                .onHover { inside in hovered = inside ? s.id : (hovered == s.id ? nil : hovered) }
            }
        }
        .frame(maxWidth: 420)
    }

    /// Slice under the mouse. Swift Charts draws sectors clockwise from 12 o'clock.
    private func sliceID(at p: CGPoint, in size: CGSize) -> String? {
        let cx = size.width / 2, cy = size.height / 2
        let dx = p.x - cx, dy = p.y - cy
        let radius = min(size.width, size.height) / 2
        let dist = (dx * dx + dy * dy).squareRoot()
        guard dist <= radius, dist >= radius * 0.5, total > 0 else { return nil }
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        let target = angle / (2 * .pi) * total
        var running = 0.0
        for s in slices {
            running += s.seconds
            if target <= running { return s.id }
        }
        return slices.last?.id
    }
}

// MARK: - Stacked bars

struct DistributionBars: View {
    @EnvironmentObject var store: Store
    let points: [BarPoint]
    let bucket: ChartBucket
    @State private var hoverBucket: Date?
    @State private var hoverX: CGFloat = 0

    var body: some View {
        Chart {
            ForEach(points) { p in
                BarMark(x: .value("Period", p.bucket, unit: bucket.unit),
                        y: .value("Hours", p.slice.seconds / 3600))
                    .foregroundStyle(p.slice.color)
                    .opacity(hoverBucket == nil || hoverBucket == p.bucket ? 1 : 0.45)
            }
            if bucket == .day && store.data.settings.workingDayHours > 0 {
                RuleMark(y: .value("Working day", store.data.settings.workingDayHours))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartLegend(.hidden)
        .chartYAxisLabel("Hours")
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            guard let frame = proxy.plotFrame else { return }
                            let plot = geo[frame]
                            let x = loc.x - plot.origin.x
                            if let d: Date = proxy.value(atX: x),
                               let start = Calendar.current.dateInterval(of: bucket.unit, for: d)?.start,
                               points.contains(where: { $0.bucket == start }) {
                                hoverBucket = start
                                hoverX = loc.x
                            } else {
                                hoverBucket = nil
                            }
                        case .ended:
                            hoverBucket = nil
                        }
                    }
                if let b = hoverBucket {
                    tooltip(for: b)
                        .fixedSize()
                        .position(x: min(max(hoverX, 120), geo.size.width - 120), y: 70)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: 240)
    }

    private func title(for date: Date) -> String {
        switch bucket {
        case .day: return date.formatted(date: .complete, time: .omitted)
        case .month: return date.formatted(.dateTime.month(.wide).year())
        case .year: return date.formatted(.dateTime.year())
        }
    }

    private func tooltip(for b: Date) -> some View {
        let items = points.filter { $0.bucket == b }
        let total = items.reduce(0) { $0 + $1.slice.seconds }
        return VStack(alignment: .leading, spacing: 4) {
            Text(title(for: b)).readingFont(-2, bold: true)
            ForEach(items) { p in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(p.slice.color).frame(width: 9, height: 9)
                    Text(p.slice.name).readingFont(-2).lineLimit(1)
                    Spacer(minLength: 10)
                    Text(store.fmt(p.slice.seconds)).readingFont(-2, digits: true)
                    Text(percent(p.slice.seconds, of: total)).readingFont(-2, digits: true).foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack {
                Text("Total").readingFont(-2, bold: true)
                Spacer()
                Text(store.fmt(total)).readingFont(-2, bold: true, digits: true)
            }
        }
        .padding(10)
        .frame(minWidth: 200, maxWidth: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .shadow(radius: 4)
    }
}
