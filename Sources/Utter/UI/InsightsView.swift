import AppKit
import Charts
import SwiftUI

/// What the numbers on Home are made of: everything here is worked out from `Stats` (kept even
/// when history is off) and, where it helps, the saved history.
struct Insights {
    /// The usual figure for typing on a keyboard, used for the time saved.
    static let typingWordsPerMinute = 40.0

    let stats: Stats
    let history: [HistoryEntry]
    private let calendar = Calendar.current

    var hasData: Bool { stats.dictations > 0 }

    /// Minutes saved: what typing the same words would take, less the time spent speaking.
    var minutesSaved: Double { max(0, Double(stats.words) / Self.typingWordsPerMinute - stats.seconds / 60) }

    /// How many times faster than typing.
    var speedup: Double? {
        stats.wordsPerMinute > 0 ? Double(stats.wordsPerMinute) / Self.typingWordsPerMinute : nil
    }

    func words(on day: Date) -> Int { stats.daily[Stats.key(day)] ?? 0 }

    private func words(daysBack range: Range<Int>) -> Int {
        let today = calendar.startOfDay(for: Date())
        return range.reduce(0) { $0 + words(on: calendar.date(byAdding: .day, value: -$1, to: today)!) }
    }

    var thisWeek: Int { words(daysBack: 0..<7) }
    var previousWeek: Int { words(daysBack: 7..<14) }

    /// Change against the seven days before, or nil when there is nothing to compare with.
    var weekChange: Double? {
        guard previousWeek > 0 else { return nil }
        return Double(thisWeek - previousWeek) / Double(previousWeek)
    }

    var lastSevenDays: [(day: Date, words: Int)] { stats.lastWeek }

    var bestStreak: Int {
        let days = stats.daily.filter { $0.value > 0 }.keys.compactMap { Stats.dayFormatter.date(from: $0) }.sorted()
        var best = 0, run = 0
        var previous: Date?
        for day in days {
            if let previous, calendar.dateComponents([.day], from: previous, to: day).day == 1 { run += 1 } else { run = 1 }
            best = max(best, run)
            previous = day
        }
        return best
    }

    /// "Saturdays": the weekday with the most words overall.
    var busiestWeekday: String? {
        var totals = [Int: Int]()
        for (key, count) in stats.daily where count > 0 {
            guard let day = Stats.dayFormatter.date(from: key) else { continue }
            totals[calendar.component(.weekday, from: day), default: 0] += count
        }
        guard let best = totals.max(by: { $0.value < $1.value }), totals.count > 1 else { return nil }
        return calendar.standaloneWeekdaySymbols[best.key - 1] + "s"
    }

    var peakHour: Int? {
        guard stats.hourly.contains(where: { $0 > 0 }) else { return nil }
        return stats.hourly.indices.max { stats.hourly[$0] < stats.hourly[$1] }
    }

    /// The apps with the most words, largest first.
    var topApps: [(name: String, words: Int)] {
        stats.apps.sorted { $0.value > $1.value }.prefix(4).map { ($0.key, $0.value) }
    }

    var averageLatency: Double? {
        stats.dictations > 0 && stats.latencyMs > 0 ? Double(stats.latencyMs) / Double(stats.dictations) / 1000 : nil
    }

    var longest: HistoryEntry? { history.max { $0.audioSeconds < $1.audioSeconds } }

    /// Columns of seven days (Monday first), oldest first, ending with the current week.
    func heatmap(weeks: Int) -> [[Date]] {
        var monday = Calendar(identifier: .iso8601)
        monday.timeZone = calendar.timeZone
        let today = calendar.startOfDay(for: Date())
        let thisWeek = monday.dateInterval(of: .weekOfYear, for: today)!.start
        return (0..<weeks).reversed().map { back in
            let start = calendar.date(byAdding: .day, value: -7 * back, to: thisWeek)!
            return (0..<7).map { calendar.date(byAdding: .day, value: $0, to: start)! }
        }
    }
}

// MARK: - Formatting

enum InsightFormat {
    static func duration(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        if total < 1 { return "Under a minute" }
        if total < 60 { return "\(total) min" }
        let hours = total / 60, rest = total % 60
        if hours >= 48 || rest == 0 { return "\(hours) h" }
        return "\(hours) h \(rest) min"
    }

    static func seconds(_ value: Double) -> String {
        if value < 60 { return "\(Int(value.rounded())) s" }
        return "\(Int(value) / 60) min \(Int(value) % 60) s"
    }

    static func hour(_ hour: Int) -> String {
        var components = DateComponents()
        components.hour = hour
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)))
    }

    static func compact(_ value: Int) -> String { value.formatted(.number.notation(.compactName)) }
}

// MARK: - The section on Home

struct InsightsSection: View {
    @ObservedObject var state: AppState
    @Binding var confirmReset: Bool

    private var insights: Insights { Insights(stats: state.stats, history: state.history) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Your dictation") {
                Menu {
                    Button("Reset Statistics…", role: .destructive) { confirmReset = true }
                        .disabled(state.stats.dictations == 0)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Statistics options")
                .accessibilityLabel("Statistics options")
            }
            if insights.hasData {
                TimeSavedCard(insights: insights)
                HStack(alignment: .top, spacing: 12) {
                    WeekTile(insights: insights)
                    PaceTile(insights: insights)
                    StreakTile(insights: insights)
                }
                .fixedSize(horizontal: false, vertical: true)
                ActivityCard(insights: insights)
                HStack(alignment: .top, spacing: 12) {
                    TimeOfDayCard(insights: insights)
                    AppsCard(insights: insights)
                }
                .fixedSize(horizontal: false, vertical: true)
                BehindTheScenesCard(insights: insights)
            } else {
                emptyState
            }
        }
        .animation(.snappy, value: state.stats)
    }

    private var emptyState: some View {
        HStack(spacing: 14) {
            Image(systemName: "chart.bar.xaxis")
                .font(.title)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Your numbers start with your first dictation").font(.body.weight(.medium))
                Text("Time saved, your speaking pace, when and where you dictate, and what cleanup fixed.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .grouped(padding: 18)
    }
}

/// A small heading inside a card, in the same style everywhere.
private struct CardLabel: View {
    let text: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
            Text(text)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
    }
}

// MARK: Time saved

private struct TimeSavedCard: View {
    let insights: Insights

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                CardLabel(text: "Time saved by speaking", systemImage: "hourglass")
                Text(InsightFormat.duration(minutes: insights.minutesSaved))
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            SpeedComparison(insights: insights)
                .frame(width: 210)
        }
        .padding(20)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color.accentColor.opacity(0.16), Color.accentColor.opacity(0.04)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.accentColor.opacity(0.15)))
        .help("Compared with typing the same words at \(Int(Insights.typingWordsPerMinute)) words per minute, a typical typing speed.")
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let words = insights.stats.words.formatted()
        let dictations = insights.stats.dictations
        return "\(words) words in \(dictations.formatted()) \(dictations == 1 ? "dictation" : "dictations"), against typing them out."
    }
}

/// Two bars: your speaking pace against typing.
private struct SpeedComparison: View {
    let insights: Insights

    var body: some View {
        let pace = Double(insights.stats.wordsPerMinute)
        let top = max(pace, Insights.typingWordsPerMinute)
        VStack(alignment: .leading, spacing: 10) {
            bar("You, speaking", value: pace, top: top, tint: .accentColor)
            bar("Typing", value: Insights.typingWordsPerMinute, top: top, tint: .secondary.opacity(0.5))
        }
    }

    private func bar(_ label: String, value: Double, top: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(value)) wpm").font(.caption.weight(.medium)).monospacedDigit()
            }
            GeometryReader { proxy in
                Capsule().fill(Color.primary.opacity(0.07))
                    .overlay(alignment: .leading) {
                        Capsule().fill(tint).frame(width: max(6, proxy.size.width * value / max(top, 1)))
                    }
            }
            .frame(height: 7)
        }
    }
}

// MARK: Three tiles

private struct WeekTile: View {
    let insights: Insights

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardLabel(text: "This week")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(insights.thisWeek.formatted())
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("words").font(.callout).foregroundStyle(.secondary)
            }
            change
            Chart(insights.lastSevenDays, id: \.day) { item in
                BarMark(x: .value("Day", item.day, unit: .day), y: .value("Words", item.words), width: .ratio(0.6))
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                    .foregroundStyle(Calendar.current.isDateInToday(item.day) ? Color.accentColor : Color.accentColor.opacity(0.35))
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 30)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .grouped(padding: 14)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var change: some View {
        if let change = insights.weekChange {
            let up = change >= 0
            Label {
                // Past doubling, a multiple reads better than "2,035% more".
                if change >= 1 {
                    Text(String(format: "%.0f× last week", Double(insights.thisWeek) / Double(max(insights.previousWeek, 1))))
                } else {
                    Text("\(Int((abs(change) * 100).rounded()))% \(up ? "more" : "fewer") than last week")
                }
            } icon: {
                Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(up ? Color.green : Color.orange)
        } else {
            Text("Nothing to compare with yet").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PaceTile: View {
    let insights: Insights

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardLabel(text: "Speaking pace")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(insights.stats.wordsPerMinute > 0 ? "\(insights.stats.wordsPerMinute)" : "–")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("wpm").font(.callout).foregroundStyle(.secondary)
            }
            if let speedup = insights.speedup, speedup > 1 {
                Text(String(format: "%.1f× faster than typing", speedup))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            }
            Spacer(minLength: 0)
            Text("Across \(InsightFormat.duration(minutes: insights.stats.seconds / 60).lowercased()) of speech")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .grouped(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

private struct StreakTile: View {
    let insights: Insights

    var body: some View {
        let streak = insights.stats.streak
        VStack(alignment: .leading, spacing: 6) {
            CardLabel(text: "Streak")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(streak)")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(streak == 1 ? "day" : "days").font(.callout).foregroundStyle(.secondary)
                if streak >= 3 {
                    Image(systemName: "flame.fill").foregroundStyle(.orange).accessibilityHidden(true)
                }
            }
            Text(streak > 0 && insights.words(on: Date()) == 0 ? "Dictate today to keep it going" : "In a row, up to today")
                .font(.caption.weight(.medium))
                .foregroundStyle(streak > 0 && insights.words(on: Date()) == 0 ? Color.orange : Color.secondary)
            Spacer(minLength: 0)
            Text("Best: \(insights.bestStreak) \(insights.bestStreak == 1 ? "day" : "days")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .grouped(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Activity heatmap

private struct ActivityCard: View {
    let insights: Insights
    private let weeks = 30
    private let cell: CGFloat = 13
    private let gap: CGFloat = 3
    /// The day under the pointer: its square shows a bubble with that day's words.
    @State private var hovered: Date?

    var body: some View {
        let columns = insights.heatmap(weeks: weeks)
        let levels = thresholds()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                CardLabel(text: "Activity", systemImage: "calendar")
                Spacer()
                if let day = insights.busiestWeekday {
                    Text("Most active on \(day)").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .trailing, spacing: gap) {
                    Color.clear.frame(height: 12)
                    ForEach(0..<7, id: \.self) { row in
                        Text(row == 0 ? "Mon" : row == 2 ? "Wed" : row == 4 ? "Fri" : "")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(height: cell)
                    }
                }
                VStack(alignment: .leading, spacing: gap) {
                    HStack(spacing: gap) {
                        ForEach(columns.indices, id: \.self) { index in
                            Text(monthLabel(columns, index))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .frame(width: cell, height: 12, alignment: .leading)
                        }
                    }
                    HStack(spacing: gap) {
                        ForEach(columns.indices, id: \.self) { index in
                            // Bubbles near the card's edges open inwards so they stay inside it.
                            let side: HorizontalAlignment = index < 5 ? .leading : index >= columns.count - 5 ? .trailing : .center
                            VStack(spacing: gap) {
                                ForEach(columns[index], id: \.self) { day in square(day, levels: levels, bubble: side) }
                            }
                            // Draw the hovered week above its neighbours so its bubble is not covered.
                            .zIndex(columns[index].contains { $0 == hovered } ? 1 : 0)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Activity over the last \(weeks) weeks")
            HStack(spacing: 4) {
                Spacer()
                Text("Less").font(.system(size: 9)).foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color(level)).frame(width: 10, height: 10)
                }
                Text("More").font(.system(size: 9)).foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
        }
        .grouped(padding: 16)
    }

    @ViewBuilder
    private func square(_ day: Date, levels: [Int], bubble side: HorizontalAlignment) -> some View {
        let future = day > Date()
        let words = insights.words(on: day)
        let isHovered = hovered == day
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(future ? Color.clear : color(level(words, levels)))
            .frame(width: cell, height: cell)
            .overlay {
                if Calendar.current.isDateInToday(day) || isHovered {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(Color.primary.opacity(isHovered ? 0.7 : 0.35), lineWidth: isHovered ? 1.5 : 1)
                }
            }
            .overlay(alignment: Alignment(horizontal: side, vertical: .bottom)) {
                if isHovered {
                    DayBubble(day: day, words: words)
                        .fixedSize()
                        .offset(y: -(cell + 6))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .zIndex(isHovered ? 1 : 0)
            .contentShape(Rectangle())
            .onHover { inside in
                guard !future else { return }
                if inside { hovered = day } else if hovered == day { hovered = nil }
            }
            .animation(.easeOut(duration: 0.1), value: isHovered)
    }

    /// Word counts at which the colour steps up, from the days with any dictation.
    private func thresholds() -> [Int] {
        let counts = insights.stats.daily.values.filter { $0 > 0 }.sorted()
        guard !counts.isEmpty else { return [1, 1, 1] }
        return [0.25, 0.5, 0.75].map { counts[min(counts.count - 1, Int(Double(counts.count) * $0))] }
    }

    private func level(_ words: Int, _ thresholds: [Int]) -> Int {
        guard words > 0 else { return 0 }
        return 1 + thresholds.filter { words > $0 }.count
    }

    private func color(_ level: Int) -> Color {
        switch level {
        case 0: Color.primary.opacity(0.07)
        case 1: Color.accentColor.opacity(0.3)
        case 2: Color.accentColor.opacity(0.5)
        case 3: Color.accentColor.opacity(0.75)
        default: Color.accentColor
        }
    }

    /// The month's short name above the first week that starts in it.
    private func monthLabel(_ columns: [[Date]], _ index: Int) -> String {
        let calendar = Calendar.current
        let first = columns[index][0]
        guard index > 0 else { return "" }
        let previous = columns[index - 1][0]
        guard calendar.component(.month, from: first) != calendar.component(.month, from: previous) else { return "" }
        return first.formatted(.dateTime.month(.abbreviated))
    }
}

/// The small bubble over a hovered day: how many words, and which day.
private struct DayBubble: View {
    let day: Date
    let words: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(words == 0 ? "No dictation" : "\(words.formatted()) \(words == 1 ? "word" : "words")")
                .font(.caption.weight(.semibold))
            Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }
}

// MARK: When and where

private struct TimeOfDayCard: View {
    let insights: Insights

    var body: some View {
        let peak = insights.peakHour
        VStack(alignment: .leading, spacing: 8) {
            CardLabel(text: "Time of day", systemImage: "clock")
            Text(peak.map { "You talk most around \(InsightFormat.hour($0))" } ?? "Shows after a few dictations")
                .font(.body.weight(.medium))
            Chart(Array(insights.stats.hourly.enumerated()), id: \.offset) { hour, words in
                BarMark(x: .value("Hour", hour), y: .value("Words", words), width: .fixed(9))
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                    .foregroundStyle(hour == peak ? Color.accentColor : Color.accentColor.opacity(0.35))
            }
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18]) { value in
                    AxisValueLabel { Text(InsightFormat.hour(value.as(Int.self) ?? 0)).font(.caption2) }
                }
            }
            .chartYAxis(.hidden)
            .frame(height: 74)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .grouped(padding: 16)
        .accessibilityElement(children: .combine)
    }
}

private struct AppsCard: View {
    let insights: Insights

    var body: some View {
        let apps = insights.topApps
        let top = apps.first?.words ?? 1
        VStack(alignment: .leading, spacing: 8) {
            CardLabel(text: "Where you dictate", systemImage: "macwindow")
            if apps.isEmpty {
                Text("Shows the apps you dictate into, starting with your next dictation.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(apps, id: \.name) { app in
                    HStack(spacing: 8) {
                        AppIcon(name: app.name).frame(width: 18, height: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(app.name).font(.callout).lineLimit(1)
                                Spacer()
                                Text("\(InsightFormat.compact(app.words)) words")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { proxy in
                                Capsule().fill(Color.accentColor.opacity(0.75))
                                    .frame(width: max(4, proxy.size.width * Double(app.words) / Double(top)))
                            }
                            .frame(height: 4)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .grouped(padding: 16)
    }
}

/// An installed app's icon, found by its name; a plain symbol when it cannot be found.
private struct AppIcon: View {
    let name: String

    var body: some View {
        if let icon = Self.icon(for: name) {
            Image(nsImage: icon).resizable().interpolation(.high).accessibilityHidden(true)
        } else {
            Image(systemName: "app.dashed").foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor static func icon(for name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        let running = NSWorkspace.shared.runningApplications.first { $0.localizedName == name }
        let path = running?.bundleURL?.path ?? NSWorkspace.shared.fullPath(forApplication: name)
        guard let path else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[name] = icon
        return icon
    }
}

// MARK: Cleanup and speed

private struct BehindTheScenesCard: View {
    let insights: Insights

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            fact(
                icon: "wand.and.stars", title: "Cleaned up",
                value: insights.stats.dictations > 0
                    ? "\(Int((Double(insights.stats.cleaned) / Double(insights.stats.dictations) * 100).rounded()))%"
                    : "–",
                detail: "\(insights.stats.cleaned.formatted()) of \(insights.stats.dictations.formatted()) dictations changed by AI cleanup")
            Divider().padding(.vertical, 4)
            fact(
                icon: "bolt", title: "Text ready",
                value: insights.averageLatency.map { String(format: "%.2f s", $0) } ?? "–",
                detail: "on average after you let go of the key")
            Divider().padding(.vertical, 4)
            fact(
                icon: "waveform", title: "Longest dictation",
                value: insights.longest.map { InsightFormat.seconds($0.audioSeconds) } ?? "–",
                detail: insights.longest.map { "\($0.wordCount.formatted()) words, \($0.date.formatted(.dateTime.month(.abbreviated).day()))" }
                    ?? "Needs dictation history")
        }
        .grouped(padding: 0)
    }

    private func fact(icon: String, title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CardLabel(text: title, systemImage: icon)
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}
