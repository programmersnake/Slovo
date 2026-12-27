import Foundation

public struct HeatmapDay: Identifiable, Equatable, Sendable {
    public let id: String
    public let date: Date
    public let count: Int
    /// Intensity bucket `0...4` (0 = none, 1 = 1–4, 2 = 5–14, 3 = 15–29, 4 = 30+).
    public let intensity: Int
    /// Monday = 0 ... Sunday = 6.
    public let weekdayIndex: Int

    public init(id: String, date: Date, count: Int, intensity: Int, weekdayIndex: Int) {
        self.id = id
        self.date = date
        self.count = count
        self.intensity = intensity
        self.weekdayIndex = weekdayIndex
    }
}

public struct StageBreakdown: Equatable, Sendable {
    public let total: Int
    public let newCount: Int
    public let learningCount: Int
    public let familiarCount: Int
    public let masteredCount: Int

    public init(total: Int, newCount: Int, learningCount: Int, familiarCount: Int, masteredCount: Int) {
        self.total = total
        self.newCount = newCount
        self.learningCount = learningCount
        self.familiarCount = familiarCount
        self.masteredCount = masteredCount
    }
}

public struct ForecastDay: Identifiable, Equatable, Sendable {
    public let id: String
    public let dayOffset: Int
    public let date: Date
    public let shortLabel: String
    public let reviewCount: Int
    public let newQueuedCount: Int

    public var totalPlanned: Int {
        reviewCount + newQueuedCount
    }

    public init(id: String, dayOffset: Int, date: Date, shortLabel: String, reviewCount: Int, newQueuedCount: Int) {
        self.id = id
        self.dayOffset = dayOffset
        self.date = date
        self.shortLabel = shortLabel
        self.reviewCount = reviewCount
        self.newQueuedCount = newQueuedCount
    }
}

public enum StudyAnalytics {
    private static let ukrainianShortWeekdays = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Нд"]

    public static func intensityLevel(for count: Int) -> Int {
        if count <= 0 { return 0 }
        if count <= 4 { return 1 }
        if count <= 14 { return 2 }
        if count <= 29 { return 3 }
        return 4
    }

    /// Combines compacted `dailyReviewCounts` and detailed `reviewLogs` using `max` per study day.
    public static func dailyActivityMap(
        reviewLogs: [ReviewLogEntry],
        dailyReviewCounts: [String: Int],
        calendar: Calendar = .current
    ) -> [String: Int] {
        var logCounts: [String: Int] = [:]
        for entry in reviewLogs {
            let key = SpacedRepetition.studyDayKey(for: entry.timestamp, calendar: calendar)
            logCounts[key, default: 0] += 1
        }
        var merged: [String: Int] = [:]
        for (key, value) in dailyReviewCounts where value > 0 {
            merged[key] = value
        }
        for (key, value) in logCounts where value > 0 {
            merged[key] = max(merged[key] ?? 0, value)
        }
        return merged
    }

    /// Builds a Monday-aligned activity heatmap ending on `now`'s study day.
    public static func buildHeatmap(
        reviewLogs: [ReviewLogEntry],
        dailyReviewCounts: [String: Int],
        weeks: Int = 16,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [HeatmapDay] {
        let clampedWeeks = max(1, weeks)
        let activity = dailyActivityMap(
            reviewLogs: reviewLogs,
            dailyReviewCounts: dailyReviewCounts,
            calendar: calendar
        )
        let todayStudy = SpacedRepetition.studyDayStart(for: now, calendar: calendar)
        // Calendar weekday: Sunday = 1, Monday = 2 ... Saturday = 7 -> convert to Monday = 0 ... Sunday = 6
        let todayWeekdayIndex = (calendar.component(.weekday, from: todayStudy) + 5) % 7
        let totalOffsetDays = (clampedWeeks - 1) * 7 + todayWeekdayIndex
        guard let startDate = calendar.date(byAdding: .day, value: -totalOffsetDays, to: todayStudy) else {
            return []
        }

        var result: [HeatmapDay] = []
        result.reserveCapacity(totalOffsetDays + 1)
        for offset in 0...totalOffsetDays {
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: startDate) else { continue }
            let key = SpacedRepetition.studyDayKey(for: dayDate, calendar: calendar)
            let count = activity[key] ?? 0
            let weekdayIdx = (calendar.component(.weekday, from: dayDate) + 5) % 7
            result.append(HeatmapDay(
                id: key,
                date: dayDate,
                count: count,
                intensity: intensityLevel(for: count),
                weekdayIndex: weekdayIdx
            ))
        }
        return result
    }

    public static func stageBreakdown(cards: [WordCard]) -> StageBreakdown {
        var newCount = 0
        var learningCount = 0
        var familiarCount = 0
        var masteredCount = 0
        for card in cards {
            switch card.maturityStage {
            case .new: newCount += 1
            case .learning: learningCount += 1
            case .familiar: familiarCount += 1
            case .mastered: masteredCount += 1
            }
        }
        return StageBreakdown(
            total: cards.count,
            newCount: newCount,
            learningCount: learningCount,
            familiarCount: familiarCount,
            masteredCount: masteredCount
        )
    }

    public static func forecast(
        cards: [WordCard],
        days: Int = 7,
        dailyNewLimit: Int = 20,
        todayNewStudied: Int = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ForecastDay] {
        let clampedDays = max(1, days)
        let todayStudy = SpacedRepetition.studyDayStart(for: now, calendar: calendar)
        guard let tomorrowStudy = calendar.date(byAdding: .day, value: 1, to: todayStudy) else {
            return []
        }

        var reviewBuckets = Array(repeating: 0, count: clampedDays)
        var newDueCount = 0

        for card in cards {
            if card.reviewCount == 0 {
                if card.isDue(at: now) {
                    newDueCount += 1
                }
                continue
            }
            if card.dueDate < tomorrowStudy {
                reviewBuckets[0] += 1
            } else {
                let dueStudyDay = SpacedRepetition.studyDayStart(for: card.dueDate, calendar: calendar)
                let offset = calendar.dateComponents([.day], from: todayStudy, to: dueStudyDay).day ?? -1
                if offset >= 1 && offset < clampedDays {
                    reviewBuckets[offset] += 1
                }
            }
        }

        var remainingNew = newDueCount

        var result: [ForecastDay] = []
        result.reserveCapacity(clampedDays)
        for offset in 0..<clampedDays {
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: todayStudy) else { continue }
            let key = SpacedRepetition.studyDayKey(for: dayDate, calendar: calendar)
            let label: String
            if offset == 0 {
                label = "Сьогодні"
            } else if offset == 1 {
                label = "Завтра"
            } else {
                let weekdayIdx = (calendar.component(.weekday, from: dayDate) + 5) % 7
                label = ukrainianShortWeekdays[weekdayIdx]
            }
            let dayNew: Int
            if offset == 0 {
                dayNew = dailyNewLimit <= 0 ? remainingNew : min(remainingNew, max(0, dailyNewLimit - todayNewStudied))
            } else {
                dayNew = dailyNewLimit <= 0 ? 0 : min(remainingNew, dailyNewLimit)
            }
            remainingNew -= dayNew

            result.append(ForecastDay(
                id: key,
                dayOffset: offset,
                date: dayDate,
                shortLabel: label,
                reviewCount: reviewBuckets[offset],
                newQueuedCount: dayNew
            ))
        }
        return result
    }
}
