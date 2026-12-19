import SwiftUI
import Charts

/// 预算燃尽图：实际累计支出曲线 vs 理想匀速预算基准线，一眼看出本月消费是否过快。
struct BurndownChartCard: View {
    let summary: BudgetSummary
    let points: [BurndownPoint]
    @BPState private var hoverDate: Date?

    private var hoveredPoint: BurndownPoint? {
        guard let hoverDate else { return nil }
        return points.min { lhs, rhs in
            abs(lhs.date.timeIntervalSince(hoverDate)) < abs(rhs.date.timeIntervalSince(hoverDate))
        }
    }

    private var yMax: Double {
        let maxActual = points.compactMap(\.actual).max() ?? 0
        let base = max(summary.totalLimit.doubleValue, maxActual, 100)
        return base * 1.15
    }

    private var xDomain: ClosedRange<Date> {
        let start = points.first?.date ?? Date()
        let end = points.last?.date ?? start.addingTimeInterval(86_400)
        return start <= end ? start...end : start...start.addingTimeInterval(86_400)
    }

    private var elapsedDays: Int {
        summary.daysLeft > 0 ? max(summary.daysInMonth - summary.daysLeft + 1, 1) : summary.daysInMonth
    }

    private var projectedMonthEnd: Double {
        guard elapsedDays > 0 else { return 0 }
        return summary.spent.doubleValue / Double(elapsedDays) * Double(summary.daysInMonth)
    }

    private var paceInfo: (text: String, color: Color) {
        guard summary.totalLimit > 0, let last = points.last(where: { $0.actual != nil }), let actual = last.actual else {
            return (summary.totalLimit > 0 ? "本月尚无支出记录" : "尚未设置月度预算", .secondary)
        }
        let diff = actual - last.ideal
        let tolerance = summary.totalLimit.doubleValue * 0.03
        if diff > tolerance { return ("实际支出快于理想节奏", Theme.danger) }
        if diff < -tolerance { return ("实际支出低于理想节奏，节奏稳健", Theme.brand) }
        return ("实际支出与理想节奏基本一致", Theme.gold)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "预算燃尽图", subtitle: "实际累计支出 vs 理想匀速基准线", symbolName: "chart.line.uptrend.xyaxis", tint: Theme.brand)

            HStack(spacing: 14) {
                legendDot(color: Theme.brand, dashed: false, text: "实际累计支出")
                legendDot(color: Theme.gold, dashed: true, text: "理想节奏（预算 ÷ 天数）")
                Spacer(minLength: 8)
                if let point = hoveredPoint {
                    let comps = DateHelpers.calendar.dateComponents([.month, .day], from: point.date)
                    let dayLabel = DateHelpers.monthStartDay == 1
                        ? "\(point.day)日"
                        : "\(comps.month ?? 1)月\(comps.day ?? 1)日"
                    Text("\(dayLabel) · 实际 \(point.actual.map { Formatters.currency(Decimal($0)) } ?? "—") · 理想 \(Formatters.currency(Decimal(point.ideal)))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text("鼠标移入图表查看每日对比")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            chart
                .frame(height: 216)

            Divider().opacity(0.6)

            HStack(spacing: 0) {
                statBlock(title: "按当前节奏预计月末", value: Formatters.currency(Decimal(projectedMonthEnd.rounded())), tint: .primary)
                Divider().frame(height: 28)
                statBlock(title: "理想节奏月末", value: summary.totalLimit > 0 ? Formatters.currency(summary.totalLimit) : "—", tint: Theme.gold)
                Divider().frame(height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("消费节奏")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        Circle().fill(paceInfo.color).frame(width: 6, height: 6)
                        Text(paceInfo.text)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(paceInfo.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .cardStyle()
    }

    private func legendDot(color: Color, dashed: Bool, text: String) -> some View {
        HStack(spacing: 5) {
            if dashed {
                Rectangle().fill(color).frame(width: 16, height: 2)
                    .overlay(HStack(spacing: 3) { Color.clear }).opacity(0.9)
            } else {
                Circle().fill(color).frame(width: 7, height: 7)
            }
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }

    private func statBlock(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 8)
    }

    private var chart: some View {
        Chart {
            // 实际累计支出面积
            ForEach(points) { point in
                if let actual = point.actual {
                    AreaMark(
                        x: .value("日期", point.date),
                        y: .value("金额", actual),
                        series: .value("系列", "实际累计")
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Theme.brand.opacity(0.30), Theme.brand.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)
                }
            }
            // 实际累计支出曲线
            ForEach(points) { point in
                if let actual = point.actual {
                    LineMark(
                        x: .value("日期", point.date),
                        y: .value("金额", actual),
                        series: .value("系列", "实际累计")
                    )
                    .foregroundStyle(Theme.brand)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                }
            }
            // 理想匀速基准线
            ForEach(points) { point in
                LineMark(
                    x: .value("日期", point.date),
                    y: .value("金额", point.ideal),
                    series: .value("系列", "理想节奏")
                )
                .foregroundStyle(Theme.gold)
                .lineStyle(StrokeStyle(lineWidth: 1.8, dash: [5, 4]))
                .interpolationMethod(.linear)
            }
            // 今日（最新数据点）
            if let last = points.last(where: { $0.actual != nil }), let actual = last.actual {
                PointMark(x: .value("日期", last.date), y: .value("金额", actual))
                    .foregroundStyle(summary.status.color)
                    .symbolSize(75)
            }
            // 悬停辅助线
            if let point = hoveredPoint {
                RuleMark(x: .value("日期", point.date))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if let actual = point.actual {
                    PointMark(x: .value("日期", point.date), y: .value("金额", actual))
                        .foregroundStyle(Theme.brand)
                        .symbolSize(60)
                }
                PointMark(x: .value("日期", point.date), y: .value("金额", point.ideal))
                    .foregroundStyle(Theme.gold)
                    .symbolSize(50)
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: 0...max(yMax, 100))
        .chartXSelection(value: $hoverDate)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 5)) { value in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.05))
                AxisTick(length: 3).foregroundStyle(Color.secondary.opacity(0.4))
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        let comps = DateHelpers.calendar.dateComponents([.month, .day], from: date)
                        let label = DateHelpers.monthStartDay == 1
                            ? "\(comps.day ?? 1)日"
                            : "\(comps.month ?? 1)/\(comps.day ?? 1)"
                        Text(label)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(Formatters.axisCurrency(number))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
