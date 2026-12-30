import Foundation

public enum Period: Int, Sendable, CaseIterable {
    case day, week, month
    public var name: String { ["日", "周", "月"][rawValue] }
    public var currentName: String { ["今日", "本周", "本月"][rawValue] }
    public var component: Calendar.Component { [.day, .weekOfYear, .month][rawValue] }
}

public struct LocalDates: Sendable {
    public let calendar: Calendar

    public init(timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        self.calendar = calendar
    }

    public func interval(_ period: Period, at date: Date) -> DateInterval {
        // Gregorian day, week and month always have a defined duration for the UI's finite dates.
        calendar.dateInterval(of: period.component, for: date)!
    }

    /// Both calendar dates are included. Git queries stop before the next local midnight.
    public func interval(from first: Date, through last: Date) -> DateInterval? {
        let start = calendar.startOfDay(for: first)
        let end = interval(.day, at: last).end
        guard start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    public func days(_ period: Period, at date: Date) -> [Date] {
        let span = interval(period, at: date)
        var day = span.start
        var result = [Date]()
        while day < span.end {
            result.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = calendar.startOfDay(for: next)
        }
        return result
    }

    public func moved(_ period: Period, by steps: Int, from date: Date) -> Date {
        calendar.date(byAdding: period.component, value: steps, to: date) ?? date
    }
}

public struct ActivitySummary: Sendable {
    public let period: Period
    public let days: [Date]
    public let counts: [Int]
    public let series: [Int]
    public var total: Int { counts.reduce(0,+) }
    public var activeDays: Int { counts.filter { $0 > 0 }.count }
}

/// A sorted timestamp index only. Switching calendar ranges is local and does not
/// cause Git to re-read a repository or keep its entire message history in memory.
public struct Activity: Sendable {
    let sorted: [Int64]
    public init(seconds: [Int64] = []) { sorted = seconds.sorted() }
    init(sortedSeconds: [Int64]) { sorted = sortedSeconds }

    func firstIndex(at date: Date) -> Int {
        let target = Int64(date.timeIntervalSince1970.rounded(.up))
        var lo = 0, hi = sorted.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if sorted[mid] < target { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    public func count(in interval: DateInterval) -> Int {
        firstIndex(at: interval.end) - firstIndex(at: interval.start)
    }

    public func summary(_ period: Period, on date: Date, dates: LocalDates) -> ActivitySummary {
        let days = dates.days(period, at: date)
        let counts = days.map { count(in: dates.interval(.day, at: $0)) }
        let series: [Int]
        if period == .day {
            let range = dates.interval(.day, at: date)
            series = stride(from: range.start, to: range.end, by: 3600).map {
                count(in: DateInterval(start: $0, end: min(range.end, $0.addingTimeInterval(3600))))
            }
        } else { series = counts }
        return ActivitySummary(period: period, days: days, counts: counts, series: series)
    }

    public func overview(on date: Date, dates: LocalDates) -> [ActivitySummary] {
        Period.allCases.map { summary($0, on: date, dates: dates) }
    }
}

extension Repository {
    public func activity(oid: String?, email: String?) throws -> Activity {
        guard let oid else { return Activity() }
        let data = try git(logArguments(scope: .revision(oid), email: email, format: "%ct", options: []))
        var seconds = [Int64]()
        seconds.reserveCapacity(data.count / 11)
        var instant: Int64 = 0
        for byte in data {
            if byte == 0 {
                if seconds.count.isMultiple(of: 4096) { try GitReadCancellation.current?.check() }
                seconds.append(instant)
                instant = 0
            } else {
                guard byte >= 48, byte <= 57, instant < 1_000_000_000_000 else { throw GitError("提交时间格式错误。") }
                instant = instant * 10 + Int64(byte - 48)
            }
        }
        return Activity(seconds: seconds)
    }

    public func records(oid: String?, email: String?, in interval: DateInterval) throws -> [Commit] {
        guard let oid else { return [] }
        return try records(scope: .revision(oid), email: email, in: interval)
    }

    /// Unique commits reachable from local branches or the current detached HEAD, newest first.
    public func localRecords(email: String?, in interval: DateInterval) throws -> [Commit] {
        try records(scope: .localBranches, email: email, in: interval)
    }

    private func records(scope: LogScope, email: String?, in interval: DateInterval) throws -> [Commit] {
        let start = Int64(interval.start.timeIntervalSince1970)
        let last = Int64(interval.end.timeIntervalSince1970) - 1
        guard last >= 0 else { return [] }
        // Git's raw date filters cannot represent dates before the Unix epoch.
        var options = ["--until=@\(last)"]
        // --since-as-filter still walks older ancestors when commit clocks are skewed.
        if start > 0 { options.append("--since-as-filter=@\(start)") }
        let items = try commits(scope: scope, email: email, options: options)
        return items.filter { $0.date >= interval.start && $0.date < interval.end }.sorted { $0.date > $1.date }
    }
}
