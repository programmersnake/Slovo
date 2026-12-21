import Foundation

public enum SpacedRepetition {
    public static let rolloverHour: Int = 4
    private static let tenMinutesInDays: Double = 10.0 / 1440.0
    private static let secondsPerDay: TimeInterval = 86_400

    public static func studyDayStart(for date: Date, calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.hour], from: date)
        var anchorDay = calendar.startOfDay(for: date)
        if (comps.hour ?? 0) < rolloverHour {
            anchorDay = calendar.date(byAdding: .day, value: -1, to: anchorDay) ?? anchorDay
        }
        return calendar.date(bySettingHour: rolloverHour, minute: 0, second: 0, of: anchorDay)
            ?? anchorDay.addingTimeInterval(TimeInterval(rolloverHour * 3600))
    }

    public static func studyDayKey(for date: Date, calendar: Calendar = .current) -> String {
        let studyDay = studyDayStart(for: date, calendar: calendar)
        let comps = calendar.dateComponents([.year, .month, .day], from: studyDay)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func nextStudyDayDueDate(from now: Date, intervalDays: Double, calendar: Calendar = .current) -> Date {
        let base = studyDayStart(for: now, calendar: calendar)
        let wholeDays = max(1, Int(intervalDays.rounded()))
        return calendar.date(byAdding: .day, value: wholeDays, to: base)
            ?? now.addingTimeInterval(Double(wholeDays) * secondsPerDay)
    }

    public static func schedule(
        card: WordCard,
        grade: ReviewGrade,
        now: Date = Date()
    ) -> WordCard {
        var updated = card
        updated.reviewCount += 1
        updated.lastReviewedAt = now

        switch grade {
        case .again:
            updated.repetition = 0
            updated.easeFactor = max(1.3, card.easeFactor - 0.2)
            updated.intervalDays = tenMinutesInDays
            updated.dueDate = now.addingTimeInterval(600)
            if card.reviewCount > 0 {
                updated.lapseCount += 1
            }

        case .hard:
            updated.easeFactor = max(1.3, card.easeFactor - 0.15)
            if card.repetition == 0 {
                updated.intervalDays = 0.5
            } else {
                let raw = max(1.0, card.intervalDays) * 1.2
                updated.intervalDays = max(1.0, (raw * 10).rounded() / 10)
            }
            updated.repetition += 1
            if updated.intervalDays < 1.0 {
                updated.dueDate = now.addingTimeInterval(updated.intervalDays * secondsPerDay)
            } else {
                updated.dueDate = nextStudyDayDueDate(from: now, intervalDays: updated.intervalDays)
            }

        case .good:
            if card.repetition == 0 {
                updated.intervalDays = 1.0
            } else if card.repetition == 1 {
                updated.intervalDays = 3.0
            } else {
                updated.intervalDays = max(1.0, (card.intervalDays * card.easeFactor).rounded())
            }
            updated.repetition += 1
            updated.dueDate = nextStudyDayDueDate(from: now, intervalDays: updated.intervalDays)

        case .easy:
            updated.easeFactor = card.easeFactor + 0.15
            if card.repetition == 0 {
                updated.intervalDays = 4.0
            } else if card.repetition == 1 {
                updated.intervalDays = 7.0
            } else {
                updated.intervalDays = max(1.0, (card.intervalDays * card.easeFactor * 1.3).rounded())
            }
            updated.repetition += 1
            updated.dueDate = nextStudyDayDueDate(from: now, intervalDays: updated.intervalDays)
        }

        return updated
    }

    public static func previewIntervalText(card: WordCard, grade: ReviewGrade) -> String {
        let now = Date()
        let next = schedule(card: card, grade: grade, now: now)
        return formatInterval(days: next.intervalDays)
    }

    public static func formatInterval(days: Double) -> String {
        if days < 1.0 / 24.0 {
            let minutes = max(1, Int((days * 1440.0).rounded()))
            return "\(minutes) хв"
        } else if days < 1.0 {
            let hours = max(1, Int((days * 24.0).rounded()))
            return "\(hours) год"
        } else if days < 14.0 {
            let roundedDays = Int(days.rounded())
            return "\(roundedDays) дн"
        } else if days < 30.0 {
            let weeks = max(2, Int((days / 7.0).rounded()))
            return "\(weeks) тиж"
        } else {
            let months = (days / 30.0 * 10.0).rounded() / 10.0
            if months == months.rounded() {
                return "\(Int(months)) міс"
            }
            return "\(months) міс"
        }
    }
}
