import Foundation
import SwiftUI

// MARK: - Decimal 精确计算辅助

extension Decimal {
    var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }

    func rounded(_ scale: Int = 2, mode: NSDecimalNumber.RoundingMode = .plain) -> Decimal {
        var result = Decimal()
        var value = self
        NSDecimalRound(&result, &value, scale, mode)
        return result
    }
}

extension Double {
    var decimal: Decimal { Decimal(string: String(self), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(self) }
}

// MARK: - 日期工具

enum DateHelpers {
    /// 统一使用公历 + 当前时区，保证账期切分一致。
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "zh_CN")
        c.timeZone = .current
        return c
    }

    /// 每月预算起始日（1...31，默认 1 号；当月天数不足时自动取该月最后一天）。
    static var monthStartDay: Int {
        let saved = UserDefaults.standard.integer(forKey: AppStorageKeys.monthStartDay)
        return clampStartDay(saved == 0 ? 1 : saved)
    }

    static func clampStartDay(_ day: Int) -> Int {
        min(max(day, 1), 31)
    }

    /// 指定自然年月的总天数（28~31）。
    static func calendarDaysInMonth(year: Int, month: Int) -> Int {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = 1
        guard let date = calendar.date(from: comps) else { return 30 }
        return calendar.range(of: .day, in: .month, for: date)?.count ?? 30
    }

    /// 指定自然年月按 startDay 截断后的起始日 00:00:00。
    static func cycleStartDate(year: Int, month: Int, startDay: Int = monthStartDay) -> Date {
        let maxDay = calendarDaysInMonth(year: year, month: month)
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = min(clampStartDay(startDay), maxDay)
        return calendar.date(from: comps) ?? Date()
    }

    /// date 所属预算月度的 key（"YYYY-MM"）。
    /// 例如 startDay = 15 时，12月15日~1月14日 属于 "2026-12"，12月1日~12月14日 属于 "2026-11"。
    static func monthKey(for date: Date, startDay: Int = monthStartDay) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let clamped = clampStartDay(startDay)
        if clamped == 1 {
            return String(format: "%04d-%02d", year, month)
        }
        let currentStart = cycleStartDate(year: year, month: month, startDay: clamped)
        if date >= currentStart {
            return String(format: "%04d-%02d", year, month)
        }
        let totalMonths = year * 12 + (month - 1) - 1
        let prevYear = totalMonths / 12
        let prevMonth = totalMonths % 12 + 1
        return String(format: "%04d-%02d", prevYear, prevMonth)
    }

    /// date 所属预算月度的起始时间（00:00:00）。
    static func startOfMonth(for date: Date, startDay: Int = monthStartDay) -> Date {
        let key = monthKey(for: date, startDay: startDay)
        return monthInterval(forMonthKey: key, startDay: startDay).start
    }

    static func startOfDay(for date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    /// 某 monthKey 对应的预算月度区间 [start, end)
    static func monthInterval(forMonthKey key: String, startDay: Int = monthStartDay) -> DateInterval {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        let year = parts.count > 0 ? parts[0] : 1970
        let month = parts.count > 1 ? parts[1] : 1
        let clamped = clampStartDay(startDay)
        let start = cycleStartDate(year: year, month: month, startDay: clamped)
        let nextTotal = year * 12 + (month - 1) + 1
        let nextYear = nextTotal / 12
        let nextMonth = nextTotal % 12 + 1
        let end = cycleStartDate(year: nextYear, month: nextMonth, startDay: clamped)
        return DateInterval(start: start, end: end)
    }

    static func daysInMonth(for date: Date) -> Int {
        calendar.range(of: .day, in: .month, for: date)?.count ?? 30
    }

    /// 某预算月度区间包含的天数
    static func daysInCycle(forMonthKey key: String, startDay: Int = monthStartDay) -> Int {
        let interval = monthInterval(forMonthKey: key, startDay: startDay)
        return max(calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 30, 1)
    }

    static func shiftMonthKey(_ key: String, by offset: Int) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        let year = parts.count > 0 ? parts[0] : 1970
        let month = parts.count > 1 ? parts[1] : 1
        let total = year * 12 + (month - 1) + offset
        let newYear = Int(floor(Double(total) / 12.0))
        let newMonth = total - newYear * 12 + 1
        return String(format: "%04d-%02d", newYear, newMonth)
    }

    /// 当前预算月度剩余天数（含今日）
    static func daysLeftInMonth(from now: Date, startDay: Int = monthStartDay) -> Int {
        let key = monthKey(for: now, startDay: startDay)
        let interval = monthInterval(forMonthKey: key, startDay: startDay)
        let todayStart = startOfDay(for: now)
        let totalDays = max(calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 30, 1)
        let elapsed = calendar.dateComponents([.day], from: interval.start, to: todayStart).day ?? 0
        return max(totalDays - elapsed, 0)
    }

    /// 预算周期的日期区间文案，如 "12月15日 – 1月14日"
    static func cycleRangeText(forMonthKey key: String, startDay: Int = monthStartDay) -> String {
        let interval = monthInterval(forMonthKey: key, startDay: startDay)
        let endInclusive = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let s = calendar.dateComponents([.month, .day], from: interval.start)
        let e = calendar.dateComponents([.month, .day], from: endInclusive)
        return "\(s.month ?? 1)月\(s.day ?? 1)日 – \(e.month ?? 1)月\(e.day ?? 1)日"
    }

    /// 紧凑区间文案，如 "12/15–1/14"
    static func compactCycleRangeText(forMonthKey key: String, startDay: Int = monthStartDay) -> String {
        let interval = monthInterval(forMonthKey: key, startDay: startDay)
        let endInclusive = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let s = calendar.dateComponents([.month, .day], from: interval.start)
        let e = calendar.dateComponents([.month, .day], from: endInclusive)
        return "\(s.month ?? 1)/\(s.day ?? 1)–\(e.month ?? 1)/\(e.day ?? 1)"
    }

    /// "2026年12月"（自然月）；若起始日非 1 号可附带周期区间
    static func monthTitle(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return key }
        return "\(parts[0])年\(parts[1])月"
    }

    /// 带周期说明的标题：1 号起返回 "2026年12月"，非 1 号起返回 "12月15日 – 1月14日"
    static func cycleTitle(_ key: String, startDay: Int = monthStartDay) -> String {
        if clampStartDay(startDay) == 1 {
            return monthTitle(key)
        }
        return cycleRangeText(forMonthKey: key, startDay: startDay)
    }

    /// "12月"（自然月）或 "12/15–1/14"（自定义起始日）
    static func shortMonthTitle(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return key }
        return "\(parts[1])月"
    }

    static func shortCycleTitle(_ key: String, startDay: Int = monthStartDay) -> String {
        if clampStartDay(startDay) == 1 {
            return shortMonthTitle(key)
        }
        return compactCycleRangeText(forMonthKey: key, startDay: startDay)
    }

    static func date(fromDayString string: String) -> Date? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        return calendar.date(from: comps)
    }

    static func dayString(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// 今天 / 昨天 / 前天 / 12月14日 周日
    static func friendlyDay(_ date: Date, relativeTo now: Date = .now) -> String {
        let cal = calendar
        if cal.isDate(date, inSameDayAs: now) { return "今天" }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: yesterday) { return "昨天" }
        if let before = cal.date(byAdding: .day, value: -2, to: now), cal.isDate(date, inSameDayAs: before) { return "前天" }
        let comps = cal.dateComponents([.month, .day, .weekday], from: date)
        let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wd = weekdayNames[max(0, min(6, (comps.weekday ?? 1) - 1))]
        return "\(comps.month ?? 1)月\(comps.day ?? 1)日 \(wd)"
    }

    static func timeString(_ date: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// 周一为一周起点
    static func startOfWeek(for date: Date) -> Date {
        var cal = calendar
        cal.firstWeekday = 2
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return cal.date(from: comps) ?? startOfDay(for: date)
    }

    static func isWeekend(_ date: Date) -> Bool {
        let wd = calendar.component(.weekday, from: date)
        return wd == 1 || wd == 7
    }
}

// MARK: - 金额与百分比格式化

enum Formatters {
    static let symbol = "¥"

    private static let decimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static func numberString(_ value: Decimal, minFraction: Int, maxFraction: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = minFraction
        f.maximumFractionDigits = maxFraction
        let absValue = value < 0 ? -value : value
        let text = f.string(from: NSDecimalNumber(decimal: absValue)) ?? "0"
        return value < 0 ? "-\(text)" : text
    }

    /// ¥1,420.00（负数显示为 -¥120.00）
    static func currency(_ value: Decimal) -> String {
        let absValue = value < 0 ? -value : value
        let text = decimalFormatter.string(from: NSDecimalNumber(decimal: absValue)) ?? "0.00"
        return "\(value < 0 ? "-" : "")\(symbol)\(text)"
    }

    /// ¥1,420（整数省略小数，非整数保留两位）——用于菜单栏等紧凑场景
    static func currencyCompact(_ value: Decimal) -> String {
        let rounded = value.rounded(2)
        let isWhole = rounded == rounded.rounded(0, mode: .down)
        let text = numberString(rounded, minFraction: isWhole ? 0 : 2, maxFraction: isWhole ? 0 : 2)
        return "\(symbol)\(text)"
    }

    /// 带正负号：+¥120.00 / -¥120.00
    static func signedCurrency(_ value: Decimal) -> String {
        if value > 0 { return "+\(currency(value))" }
        return currency(value)
    }

    /// 坐标轴紧凑显示：¥4,000 / ¥1.2万
    static func axisCurrency(_ value: Double) -> String {
        let absValue = abs(value)
        if absValue >= 10000 {
            return "\(symbol)\(String(format: "%.1f", value / 10000))万"
        }
        return "\(symbol)\(numberString(Decimal(Int(value.rounded())), minFraction: 0, maxFraction: 0))"
    }

    /// 34.2%
    static func percent(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f%%", value)
    }

    static func signedPercent(_ value: Double) -> String {
        String(format: "%+.1f%%", value)
    }
}
