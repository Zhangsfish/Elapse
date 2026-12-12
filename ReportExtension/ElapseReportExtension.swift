import Charts
import DeviceActivity
import FamilyControls
import ManagedSettings
import SwiftUI

@main
struct ElapseReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        TodayReportScene()
    }
}

private struct TodayReportScene: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .elapseToday
    let content: (TodayReportConfiguration) -> TodayReportView

    init() {
        content = { configuration in
            TodayReportView(configuration: configuration)
        }
    }

    func makeConfiguration(
        representing data: DeviceActivityResults<DeviceActivityData>
    ) async -> TodayReportConfiguration {
        let observedAt = Date()
        let calendar = Calendar.current
        var aggregation = TodayReportAggregation<ApplicationToken>()
        var deviceRecordCount = 0
        var hasCurrentSegment = false
        var isCurrentIPhone = false
        var hasUnattributedActivity = false
        var lastUpdatedDate: Date?

        for await deviceData in data {
            deviceRecordCount += 1
            guard deviceRecordCount == 1 else { continue }
            isCurrentIPhone = deviceData.device.model == .iPhone
            lastUpdatedDate = deviceData.lastUpdatedDate
            for await segment in deviceData.activitySegments {
                let hourStart = segment.dateInterval.start
                guard TodayReportAggregation<ApplicationToken>.includesHour(
                    hourStart, now: observedAt, calendar: calendar
                ) else { continue }
                hasCurrentSegment = true
                for await category in segment.categories {
                    for await applicationActivity in category.applications {
                        let duration = applicationActivity.totalActivityDuration
                        guard let token = applicationActivity.application.token else {
                            if duration != 0 { hasUnattributedActivity = true }
                            continue
                        }
                        aggregation.add(
                            application: token,
                            duration: duration,
                            hourStart: hourStart
                        )
                    }
                }
            }
        }

        let state = TodayReportState.classify(
            deviceRecordCount: deviceRecordCount,
            isCurrentIPhone: isCurrentIPhone,
            hasUnattributedActivity: hasUnattributedActivity || aggregation.hasInvalidDuration,
            totalDuration: aggregation.totalDuration,
            hasUsableInterval: hasCurrentSegment
        )
        guard state == .content else {
            return TodayReportConfiguration(
                state: state,
                totalDuration: 0,
                applications: [],
                chart: TodayHourlyChartPlan(buckets: [:], now: observedAt, calendar: calendar),
                lastUpdatedDate: state == .zeroUsage ? lastUpdatedDate : nil
            )
        }

        let applications = aggregation.byApplication
            .map { ApplicationUsage(token: $0.key, duration: $0.value) }
            .sorted { $0.duration > $1.duration }
        return TodayReportConfiguration(
            state: state,
            totalDuration: aggregation.totalDuration,
            applications: applications,
            chart: TodayHourlyChartPlan(buckets: aggregation.byHour, now: observedAt, calendar: calendar),
            lastUpdatedDate: lastUpdatedDate
        )
    }
}

private struct TodayReportConfiguration {
    let state: TodayReportState
    let totalDuration: TimeInterval
    let applications: [ApplicationUsage]
    let chart: TodayHourlyChartPlan
    let lastUpdatedDate: Date?
}

private struct ApplicationUsage: Identifiable {
    let token: ApplicationToken
    let duration: TimeInterval

    var id: ApplicationToken { token }
}

private struct TodayReportView: View {
    let configuration: TodayReportConfiguration
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .caption) private var chartHeight: CGFloat = 156
    @ScaledMetric(relativeTo: .largeTitle) private var totalSize: CGFloat = 54

    private var isDark: Bool { colorScheme == .dark }
    private var paper: Color {
        isDark ? Color(red: 0.063, green: 0.102, blue: 0.141)
               : Color(red: 0.965, green: 0.961, blue: 0.941)
    }
    private var ink: Color {
        isDark ? Color(red: 0.95, green: 0.96, blue: 0.94)
               : Color(red: 0.063, green: 0.169, blue: 0.239)
    }
    private var tide: Color {
        isDark ? Color(red: 0.45, green: 0.82, blue: 0.82)
               : Color(red: 0.071, green: 0.4, blue: 0.467)
    }
    private var amber: Color {
        isDark ? Color(red: 0.96, green: 0.675, blue: 0.408)
               : Color(red: 0.76, green: 0.355, blue: 0.118)
    }
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if configuration.state == .unavailable {
                    ContentUnavailableView(
                        "report.unavailable.title",
                        systemImage: "hourglass",
                        description: Text("report.unavailable.detail")
                    )
                    .frame(maxWidth: .infinity)
                } else {
                    summary
                    if configuration.state == .content {
                        Divider()
                        hourly(configuration.chart)
                        Divider()
                        applications
                    } else {
                        Text("report.zero")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("today.systemLoading")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(ink)
        }
        .background(paper)
    }

    private var summary: some View {
        let total = durationText(configuration.totalDuration)
        return VStack(alignment: .leading, spacing: 6) {
            Text("report.total")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(tide)
            ViewThatFits(in: .horizontal) {
                Text(verbatim: total).fixedSize()
                // Both supported duration formats separate hours and minutes
                // with a space. Keep each number next to its own unit.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(total.split(separator: " "), id: \.self) { unit in
                        Text(verbatim: String(unit))
                            .minimumScaleFactor(0.68)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.system(size: totalSize, weight: .medium, design: .rounded))
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: total))
            if let updated = configuration.lastUpdatedDate {
                rowLayout {
                    Text("report.updated")
                    if Calendar.current.isDate(updated, inSameDayAs: configuration.chart.start) {
                        Text(updated, format: .dateTime.hour().minute())
                    } else {
                        Text(updated, format: .dateTime.month().day().hour().minute())
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func hourly(_ plan: TodayHourlyChartPlan) -> some View {
        let peak = plan.peak
        let width = max(5, min(20, 162 / max(1, plan.end.timeIntervalSince(plan.start) / 3600)))
        return VStack(alignment: .leading, spacing: 14) {
            Text("report.hourly")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Chart(plan.bars, id: \.start) { bucket in
                BarMark(
                    x: .value(String(localized: "report.hour"), bucket.start, unit: .hour),
                    y: .value(String(localized: "report.duration"), bucket.seconds),
                    width: .fixed(CGFloat(width))
                )
                .cornerRadius(3)
                .foregroundStyle(bucket.start == peak?.start ? amber : tide)
                .accessibilityLabel(hourLabel(bucket.start, plan: plan))
                .accessibilityValue(durationText(bucket.seconds))
            }
            .chartXScale(domain: plan.start...plan.end)
            .chartYScale(domain: 0...plan.maximumSeconds)
            .chartXAxis {
                AxisMarks(values: plan.hourTicks) { tick in
                    AxisValueLabel {
                        if let date = tick.as(Date.self) {
                            VStack(spacing: 1) {
                                Text(date, format: .dateTime.hour())
                                if plan.repeatedHourStarts.contains(date) {
                                    Text(date, format: .dateTime.timeZone(.localizedGMT(.short)))
                                }
                            }
                            .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: plan.yAxisTicks) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
                        .foregroundStyle(ink.opacity(0.22))
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(durationText(seconds))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(height: chartHeight)
            .accessibilityLabel(Text("report.hourly"))
            if let peak {
                rowLayout {
                    HStack(spacing: 7) {
                        Circle().fill(amber).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text("report.peak").foregroundStyle(.secondary)
                    }
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
                    Text(verbatim: "\(hourLabel(peak.start, plan: plan)) · \(durationText(peak.seconds))")
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
            Text("report.hourlyNote")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func hourLabel(_ date: Date, plan: TodayHourlyChartPlan) -> String {
        if plan.hasClockChange {
            return date.formatted(.dateTime.hour().timeZone(.localizedGMT(.short)))
        }
        return date.formatted(.dateTime.hour())
    }

    private var applications: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("report.apps")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            ForEach(configuration.applications) { item in
                VStack(alignment: .leading, spacing: 9) {
                    rowLayout {
                        Label(item.token)
                            .fixedSize(horizontal: false, vertical: true)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
                        Text(durationText(item.duration))
                            .font(.body.weight(.medium).monospacedDigit())
                            .foregroundStyle(tide)
                            .layoutPriority(1)
                    }
                    // Width is the fraction of all selected-app time, never a goal.
                    GeometryReader { proxy in
                        Capsule().fill(tide.opacity(0.12))
                            .overlay(alignment: .leading) {
                                Capsule().fill(tide)
                                    .frame(width: proxy.size.width * CGFloat(item.duration / configuration.totalDuration))
                            }
                    }
                    .frame(height: 4)
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func durationText(_ duration: TimeInterval) -> String {
        UsageDurationFormatter.format(duration, language: .forBundle())
    }
}

private extension DeviceActivityReport.Context {
    static let elapseToday = Self("elapse.today")
}
