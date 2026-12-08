#if os(macOS)
import SwiftUI
import PeekKit

/// Draws a peek's declarative cards in MacPeek's theme. Built-in widgets and third-party peeks use the same views,
/// so a plugin looks native on every theme without writing UI.
struct PeekCardStack: View {
    let cards: [PeekCard]
    let size: WidgetSize
    /// Runs a tool with arguments (a button, or a list row's action).
    var perform: (String, JSONValue) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: size.rows > 1 ? 10 : 6) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                PeekCardView(card: card, size: size, perform: perform)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct PeekCardView: View {
    let card: PeekCard
    let size: WidgetSize
    var perform: (String, JSONValue) -> Void = { _, _ in }

    var body: some View {
        switch card {
        case .stat(let stat): StatCardView(stat: stat, size: size)
        case .gauge(let gauge): GaugeCardView(gauge: gauge, size: size)
        case .list(let list): ListCardView(list: list, size: size, perform: perform)
        case .table(let table): TableCardView(table: table, size: size)
        case .chart(let chart): ChartCardView(chart: chart, size: size)
        case .keyValue(let pairs): KeyValueCardView(card: pairs, size: size)
        case .text(let text): TextCardView(card: text)
        case .actions(let actions): ActionsCardView(card: actions, perform: perform)
        case .notice(let notice): NoticeCardView(card: notice)
        }
    }
}

/// Rows that fit a widget size: S and M show few, L and XL show more.
private func rowLimit(_ size: WidgetSize) -> Int {
    switch size {
    case .s: return 2
    case .m: return 3
    case .w: return 3
    case .l: return 7
    case .xl: return 7
    }
}

private struct CardTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .kerning(0.4)
            .foregroundStyle(PeekTheme.muted)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct StatCardView: View {
    let stat: PeekCard.Stat
    let size: WidgetSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if let icon = stat.icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(PeekTheme.muted) }
                CardTitle(text: stat.title)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(stat.value)
                    .font(.system(size: size == .s ? 22 : 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(stat.tone == nil || stat.tone == .neutral ? PeekTheme.text : PeekTheme.color(for: stat.tone))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit = stat.unit {
                    Text(unit).font(.system(size: 12, weight: .medium)).foregroundStyle(PeekTheme.muted)
                }
            }
            if let detail = stat.detail {
                Text(detail).font(.system(size: 11)).foregroundStyle(PeekTheme.muted).lineLimit(size.rows > 1 ? 2 : 1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct GaugeCardView: View {
    let gauge: PeekCard.Gauge
    let size: WidgetSize

    var body: some View {
        let tint = PeekTheme.color(for: gauge.tone ?? .accent)
        if size == .s || size == .l || size == .xl {
            VStack(spacing: 6) {
                RingGauge(fraction: gauge.clampedValue, color: tint, lineWidth: size == .s ? 6 : 8) {
                    Text(gauge.label ?? "\(Int((gauge.clampedValue * 100).rounded()))%")
                        .font(.system(size: size == .s ? 12 : 16, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                }
                .frame(width: size == .s ? 50 : 84, height: size == .s ? 50 : 84)
                Text(gauge.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                if let detail = gauge.detail, size != .s {
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(PeekTheme.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    CardTitle(text: gauge.title)
                    Spacer()
                    Text(gauge.label ?? "\(Int((gauge.clampedValue * 100).rounded()))%")
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                }
                ProgressBar(fraction: gauge.clampedValue, tint: tint)
                if let detail = gauge.detail {
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(PeekTheme.muted).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct ProgressBar: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(PeekTheme.track)
                Capsule().fill(tint).frame(width: max(height, geometry.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private struct ListCardView: View {
    let list: PeekCard.List
    let size: WidgetSize
    let perform: (String, JSONValue) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = list.title {
                HStack {
                    CardTitle(text: title)
                    Spacer()
                    if list.items.count > rowLimit(size) {
                        Text("\(list.items.count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(PeekTheme.muted).monospacedDigit()
                    }
                }
            }
            if list.items.isEmpty {
                Text(list.emptyText ?? "Nothing here").font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            }
            ForEach(list.items.prefix(rowLimit(size))) { item in
                ListRow(item: item, perform: perform)
            }
        }
    }
}

private struct ListRow: View {
    let item: PeekCard.List.Item
    let perform: (String, JSONValue) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if let icon = item.icon {
                    Image(systemName: icon).font(.system(size: 11)).foregroundStyle(PeekTheme.color(for: item.tone ?? .accent))
                        .frame(width: 14)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    if let subtitle = item.subtitle {
                        Text(subtitle).font(.system(size: 10.5)).foregroundStyle(PeekTheme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let action = item.action, hovering {
                    Button(item.actionTitle ?? "Run") { perform(action, item.actionArguments) }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PeekTheme.red)
                } else if let trailing = item.trailing {
                    Text(trailing).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                        .foregroundStyle(item.tone == nil ? PeekTheme.muted : PeekTheme.color(for: item.tone))
                }
            }
            if let progress = item.progress {
                ProgressBar(fraction: progress, tint: PeekTheme.color(for: item.tone ?? .accent), height: 3)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text(item.actionTitle ?? "Run")) {
            if let action = item.action { perform(action, item.actionArguments) }
        }
    }
}

private struct TableCardView: View {
    let table: PeekCard.Table
    let size: WidgetSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = table.title { CardTitle(text: title) }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                GridRow {
                    ForEach(Array(table.columns.enumerated()), id: \.offset) { _, column in
                        Text(column).font(.system(size: 10, weight: .semibold)).foregroundStyle(PeekTheme.muted)
                    }
                }
                ForEach(Array(table.rows.prefix(rowLimit(size)).enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(cell).font(.system(size: 11.5)).monospacedDigit().lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}

private struct ChartCardView: View {
    let chart: PeekCard.Chart
    let size: WidgetSize

    private var maximum: Double {
        chart.maximum ?? max(chart.series.flatMap(\.values).max() ?? 1, 0.0001)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = chart.title {
                HStack {
                    CardTitle(text: title)
                    Spacer()
                    ForEach(Array(chart.series.prefix(3).enumerated()), id: \.offset) { index, series in
                        HStack(spacing: 3) {
                            LegendDot(color: color(series, index), size: 6)
                            Text(series.name).font(.system(size: 9.5)).foregroundStyle(PeekTheme.muted)
                        }
                    }
                }
            }
            ZStack {
                ForEach(Array(chart.series.enumerated()), id: \.offset) { index, series in
                    if chart.style == .bar {
                        Bars(values: series.values, maximum: maximum).fill(color(series, index))
                    } else {
                        if chart.style == .area || chart.style == nil {
                            Sparkline(values: series.values, maximum: maximum, closed: true)
                                .fill(LinearGradient(colors: [color(series, index).opacity(0.28), color(series, index).opacity(0.02)],
                                                     startPoint: .top, endPoint: .bottom))
                        }
                        Sparkline(values: series.values, maximum: maximum, closed: false)
                            .stroke(color(series, index), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 28, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chart.title ?? "Chart")
        .accessibilityValue(chart.series.map { "\($0.name) \($0.values.last.map { String(format: "%.1f", $0) } ?? "")\(chart.unit ?? "")" }.joined(separator: ", "))
    }

    private func color(_ series: PeekCard.Chart.Series, _ index: Int) -> Color {
        if let tone = series.tone { return PeekTheme.color(for: tone) }
        return index == 0 ? PeekTheme.accent : (index == 1 ? PeekTheme.accentEnd : PeekTheme.teal)
    }
}

struct Sparkline: Shape {
    let values: [Double]
    let maximum: Double
    var closed = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1, maximum > 0 else { return path }
        let step = rect.width / CGFloat(values.count - 1)
        func point(_ index: Int) -> CGPoint {
            let fraction = min(max(values[index] / maximum, 0), 1)
            return CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - CGFloat(fraction) * rect.height)
        }
        path.move(to: point(0))
        for index in 1..<values.count { path.addLine(to: point(index)) }
        if closed {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

private struct Bars: Shape {
    let values: [Double]
    let maximum: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard !values.isEmpty, maximum > 0 else { return path }
        let slot = rect.width / CGFloat(values.count)
        for (index, value) in values.enumerated() {
            let height = CGFloat(min(max(value / maximum, 0), 1)) * rect.height
            path.addRoundedRect(in: CGRect(x: rect.minX + CGFloat(index) * slot + slot * 0.15, y: rect.maxY - height,
                                           width: slot * 0.7, height: height),
                                cornerSize: CGSize(width: 1.5, height: 1.5))
        }
        return path
    }
}

private struct KeyValueCardView: View {
    let card: PeekCard.KeyValue
    let size: WidgetSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = card.title { CardTitle(text: title) }
            ForEach(Array(card.pairs.prefix(rowLimit(size) + 1).enumerated()), id: \.offset) { _, pair in
                HStack {
                    Text(pair.key).foregroundStyle(PeekTheme.muted)
                    Spacer(minLength: 6)
                    Text(pair.value).monospacedDigit().lineLimit(1).textSelection(.enabled)
                    if pair.copyable == true { CopyButton(text: pair.value, label: pair.key) }
                }
                .font(.system(size: 11.5))
            }
        }
    }
}

private struct TextCardView: View {
    let card: PeekCard.Text

    var body: some View {
        switch card.style ?? .body {
        case .body: Text(card.text).font(.system(size: 12))
        case .caption: Text(card.text).font(.system(size: 10.5)).foregroundStyle(PeekTheme.muted)
        case .mono: Text(card.text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
        case .headline: Text(card.text).font(.system(size: 14, weight: .semibold))
        }
    }
}

private struct ActionsCardView: View {
    let card: PeekCard.Actions
    let perform: (String, JSONValue) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(card.buttons) { button in
                Button {
                    perform(button.id, button.arguments ?? .object([:]))
                } label: {
                    Label(button.title, systemImage: button.icon ?? "play.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }
}

private struct NoticeCardView: View {
    let card: PeekCard.Notice

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: card.tone == .bad ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(PeekTheme.color(for: card.tone ?? .neutral))
            Text(card.text).font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
