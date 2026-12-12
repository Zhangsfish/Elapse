import Foundation

struct TodayHourlyBar: Equatable {
    let start: Date
    let seconds: TimeInterval
}

/// Keeps the chart faithful to the report: no invented empty hours or sessions.
struct TodayHourlyChartPlan {
    let bars: [TodayHourlyBar]
    let start: Date
    let end: Date
    let hourTicks: [Date]
    let hasClockChange: Bool
    let repeatedHourStarts: Set<Date>

    /// In a tie, show the first actual peak. Repeated civil hours remain
    /// distinct, since their absolute Date values differ.
    var peak: TodayHourlyBar? { bars.max { $0.seconds < $1.seconds } }

    init(buckets: [Date: TimeInterval], now: Date, calendar: Calendar = .current) {
        let dayStart = calendar.startOfDay(for: now)
        start = dayStart
        // A mark for the current hour represents the whole hour. Ending the
        // domain at "now" can cut its bar off at the trailing edge.
        let hourEnd = calendar.dateInterval(of: .hour, for: now)?.end
            ?? max(now, dayStart.addingTimeInterval(1))
        end = hourEnd
        hasClockChange = calendar.timeZone.secondsFromGMT(for: dayStart)
            != calendar.timeZone.secondsFromGMT(for: now)
        // Labels use elapsed hours along the date scale, including DST days.
        // Keep the domain edge clear of a tick for an hour that hasn't begun.
        let span = hourEnd.timeIntervalSince(dayStart) / 3600
        let step = span <= 5 ? 1 : span <= 10 ? 2 : span <= 20 ? 4 : 6
        let hours = (0..<Int(ceil(span))).compactMap { offset in
            calendar.date(byAdding: .hour, value: offset, to: dayStart)
        }
        // Use every elapsed hour to detect an ambiguous tick, even when only
        // one of the repeated local hours survives the sparse axis stride.
        let civilHours = Dictionary(grouping: hours) { calendar.component(.hour, from: $0) }
        repeatedHourStarts = Set(civilHours.values.filter { $0.count > 1 }.joined())
        hourTicks = stride(from: 0, to: hours.count, by: step).map { hours[$0] }
        bars = buckets.compactMap { hour, seconds in
            guard hour >= dayStart, hour <= now, seconds.isFinite, seconds > 0 else { return nil }
            return TodayHourlyBar(start: hour, seconds: seconds)
        }.sorted { $0.start < $1.start }
    }

    /// Axis ceiling only; bar heights retain the original seconds.
    /// Whole-minute ticks avoid labelling a fractional minute as a rounded value.
    var maximumSeconds: TimeInterval {
        let seconds = peak?.seconds ?? 0
        guard seconds > 60 else { return 60 }
        let step: TimeInterval = seconds <= 600 ? 120 : 600
        return ceil(seconds / step) * step
    }

    var yAxisTicks: [TimeInterval] {
        let ceiling = maximumSeconds
        return ceiling == 60 ? [0, ceiling] : [0, ceiling / 2, ceiling]
    }
}
