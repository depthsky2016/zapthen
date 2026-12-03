import SwiftUI

// 0.37.0（卡 37）：健康统计。今天和近 7 天的条形图：喝水杯数、休息次数（含点了「我起来了」、自然休息、护眼看了远处、手动「现在休息」）。
// 数据来自现有的 `HealthStore`（`ReminderEngine.days`，保留 90 天）。语气：只说数字，没有红色失败态，不拿目标责备人。

public struct HealthDayStat: Equatable, Sendable, Identifiable {
    public var id: String { key }
    public var key: String
    public var date: Date
    public var cups: Int
    public var rests: Int
    public var isToday: Bool
}

public enum HealthStats {
    /// 近 7 天（含今天），旧的在前
    public static func week(days: [String: HealthDay], now: Date, calendar: Calendar) -> [HealthDayStat] {
        let today = calendar.startOfDay(for: now)
        return (0..<7).reversed().compactMap { back -> HealthDayStat? in
            guard let d = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let c = calendar.dateComponents([.year, .month, .day], from: d)
            let key = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            let day = days[key]
            return HealthDayStat(key: key, date: d, cups: day?.cups ?? 0, rests: day?.rests ?? 0, isToday: back == 0)
        }
    }

    public static func weekdayLabel(_ d: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("E")
        return f.string(from: d)
    }
}

/// 一组条形：每天一根，今天用墨蓝，其余用灰；没有数据的日子画一根极矮的灰条，不标红
struct HealthBars: View {
    let title: String
    let unit: String
    let values: [Int]
    let labels: [String]
    let todayIndex: Int
    private let maxBar: CGFloat = 74

    var body: some View {
        let top = max(values.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: ZSize.body, weight: .medium)).foregroundStyle(ZapthenStyle.text1)
                Spacer()
                Text(L("今天 %1$lld %2$@", values.indices.contains(todayIndex) ? values[todayIndex] : 0, unit)).font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text2)
            }
            HStack(alignment: .bottom, spacing: ZSpace.s2) {
                ForEach(values.indices, id: \.self) { i in
                    VStack(spacing: ZSpace.s1) {
                        Text(values[i] > 0 ? "\(values[i])" : " ").font(.system(size: ZSize.label).monospacedDigit()).foregroundStyle(ZapthenStyle.text3)
                        RoundedRectangle(cornerRadius: ZRadius.key)
                            .fill(i == todayIndex ? ZapthenStyle.switchOn : ZapthenStyle.text3.opacity(0.45))
                            .frame(height: max(3, maxBar * CGFloat(values[i]) / CGFloat(top)))
                        Text(labels[i]).font(.system(size: ZSize.label)).foregroundStyle(i == todayIndex ? ZapthenStyle.text1 : ZapthenStyle.text3)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: maxBar + 34, alignment: .bottom)
        }
    }
}

public struct HealthStatsView: View {
    public let stats: [HealthDayStat]
    public let calendar: Calendar
    public init(stats: [HealthDayStat], calendar: Calendar = .current) { self.stats = stats; self.calendar = calendar }

    public var body: some View {
        let labels = stats.map { $0.isToday ? L("今天") : HealthStats.weekdayLabel($0.date, calendar: calendar) }
        let today = stats.firstIndex { $0.isToday } ?? max(0, stats.count - 1)
        VStack(alignment: .leading, spacing: ZSpace.s5) {
            Text(L("健康统计")).font(.system(size: ZSize.result, weight: .semibold)).foregroundStyle(ZapthenStyle.text1)
            HealthBars(title: L("喝水"), unit: L("杯"), values: stats.map(\.cups), labels: labels, todayIndex: today)
            HealthBars(title: L("休息"), unit: L("次"), values: stats.map(\.rests), labels: labels, todayIndex: today)
            Text(L("休息次数包括站起来走动、自然离开座位和看远处。记录只存在这台电脑上。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(ZSpace.s5)
        .frame(width: 400)
    }
}
