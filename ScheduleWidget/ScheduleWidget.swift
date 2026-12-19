import WidgetKit
import SwiftUI

private let widgetGroup = "П-170"

// MARK: - Данные

struct WidgetLesson: Codable, Hashable {
    let dateKey: String
    let time: String
    let lesson: String
    let room: String?

    var title: String { lesson.components(separatedBy: " · ").first ?? lesson }

    private var parts: [String] {
        time.components(separatedBy: CharacterSet(charactersIn: "–—−-"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    var startText: String { parts.first ?? time }

    var start: Date? { date(at: parts.first) }
    var end: Date? { parts.count == 2 ? date(at: parts[1]) : nil }

    private func date(at clock: String?) -> Date? {
        guard let clock else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd H:mm"
        return f.date(from: "\(dateKey) \(clock)")
    }
}

private struct WidgetResponse: Decodable {
    let schedule: [WidgetLesson]
}

private enum WidgetAPI {
    static let cacheKey = "widgetLessons"

    static func load(completion: @escaping ([WidgetLesson]?) -> Void) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd-MM-yyyy"
        let today = Date()
        let end = Calendar.current.date(byAdding: .day, value: 13, to: today) ?? today

        var components = URLComponents(string: "https://schedule-for-programmers.vercel.app/api/schedule")!
        components.queryItems = [
            URLQueryItem(name: "group", value: widgetGroup),
            URLQueryItem(name: "datebegin", value: f.string(from: today)),
            URLQueryItem(name: "dateend", value: f.string(from: end))
        ]
        let request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)

        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let data,
               (response as? HTTPURLResponse)?.statusCode == 200,
               let decoded = try? JSONDecoder().decode(WidgetResponse.self, from: data),
               !decoded.schedule.isEmpty {
                UserDefaults.standard.set(try? JSONEncoder().encode(decoded.schedule), forKey: cacheKey)
                completion(decoded.schedule)
            } else {
                // Нет сети или пустой ответ: показываем последнее сохранённое
                completion(cached())
            }
        }.resume()
    }

    static func cached() -> [WidgetLesson]? {
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode([WidgetLesson].self, from: data)
    }
}

// MARK: - Timeline

struct LessonsEntry: TimelineEntry {
    let date: Date
    let lessons: [WidgetLesson]   // ещё не закончившиеся пары ближайшего учебного дня
    let failed: Bool
}

struct LessonsProvider: TimelineProvider {
    private static let sample = [
        WidgetLesson(dateKey: "2030-01-01", time: "08:30–09:50", lesson: "Обществознание", room: "8"),
        WidgetLesson(dateKey: "2030-01-01", time: "10:00–11:20", lesson: "Русский язык", room: "2а"),
        WidgetLesson(dateKey: "2030-01-01", time: "11:40–13:00", lesson: "История", room: "3.3")
    ]

    func placeholder(in context: Context) -> LessonsEntry {
        LessonsEntry(date: Date(), lessons: Self.sample, failed: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (LessonsEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(entry(at: Date(), from: WidgetAPI.cached()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LessonsEntry>) -> Void) {
        WidgetAPI.load { all in
            let now = Date()
            // Новые кадры: начало и конец каждой пары и момент за 3 часа до неё (старт отсчёта)
            let moments = (all ?? []).flatMap { lesson in
                [lesson.start?.addingTimeInterval(-3 * 3600), lesson.start, lesson.end].compactMap { $0 }
            }
            let future = Set(moments.filter { $0 > now }).sorted().prefix(24)
            let entries = ([now] + future).map { entry(at: $0, from: all) }
            let refresh = now.addingTimeInterval(all == nil ? 15 * 60 : 60 * 60)
            completion(Timeline(entries: entries, policy: .after(refresh)))
        }
    }

    private func entry(at date: Date, from all: [WidgetLesson]?) -> LessonsEntry {
        let upcoming = (all ?? [])
            .filter { ($0.end ?? .distantPast) > date }
            .sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
        let day = upcoming.first?.dateKey
        return LessonsEntry(date: date, lessons: upcoming.filter { $0.dateKey == day }, failed: all == nil)
    }
}

// MARK: - Вид

struct LessonsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LessonsEntry

    var body: some View {
        if let first = entry.lessons.first {
            switch family {
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text(first.title).font(.headline).lineLimit(1)
                    Text(first.time)
                    Text(roomText(first))
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            case .systemSmall:
                small(first)
            default:
                list(limit: family == .systemLarge ? 6 : 3)
            }
        } else {
            Text(entry.failed ? "Не удалось загрузить расписание" : "Занятий пока нет")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    private func small(_ lesson: WidgetLesson) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(dayText(lesson)).font(.caption.bold()).foregroundStyle(.blue)
            Spacer(minLength: 0)
            Text(lesson.title).font(.headline).lineLimit(3).minimumScaleFactor(0.8)
            Text(lesson.time).font(.subheadline.monospacedDigit())
            Text(roomText(lesson)).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func list(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 12 : 7) {
            Text(entry.lessons.first.map(dayText) ?? "")
                .font(.caption.bold())
                .foregroundStyle(.blue)
            ForEach(entry.lessons.prefix(limit), id: \.self) { lesson in
                HStack(spacing: 8) {
                    Text(lesson.startText)
                        .font(.subheadline.monospacedDigit().bold())
                        .frame(width: 48, alignment: .leading)
                    Text(lesson.title).font(.subheadline).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(roomText(lesson)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func roomText(_ lesson: WidgetLesson) -> String {
        guard let room = lesson.room, !room.isEmpty else { return "" }
        return "ауд. \(room)"
    }

    private func dayText(_ lesson: WidgetLesson) -> String {
        guard let date = lesson.start else { return "Расписание" }
        let text = date.formatted(.dateTime.locale(Locale(identifier: "ru")).weekday(.abbreviated).day().month(.abbreviated))
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

private extension View {
    @ViewBuilder
    func widgetCardBackground() -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(.background, for: .widget)
        } else {
            padding().background()
        }
    }
}

// MARK: - Widget

struct LessonsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LessonsWidget", provider: LessonsProvider()) { entry in
            LessonsWidgetView(entry: entry).widgetCardBackground()
        }
        .configurationDisplayName("Расписание")
        .description("Ближайшие пары группы П-170.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

// MARK: - Отсчёт

private enum LessonState {
    case ongoing(WidgetLesson, ClosedRange<Date>)   // пара идёт
    case soon(WidgetLesson, ClosedRange<Date>)      // до начала меньше 3 часов
    case later(WidgetLesson)                        // ещё нескоро
    case none

    init(_ entry: LessonsEntry) {
        guard let lesson = entry.lessons.first, let start = lesson.start, let end = lesson.end, start <= end else {
            self = .none
            return
        }
        if start <= entry.date && entry.date < end {
            self = .ongoing(lesson, start...end)
        } else if start > entry.date && start.timeIntervalSince(entry.date) <= 3 * 3600 {
            self = .soon(lesson, entry.date...start)
        } else {
            self = .later(lesson)
        }
    }

    var lesson: WidgetLesson? {
        switch self {
        case .ongoing(let l, _), .soon(let l, _), .later(let l): return l
        case .none: return nil
        }
    }

    var interval: ClosedRange<Date>? {
        switch self {
        case .ongoing(_, let r), .soon(_, let r): return r
        default: return nil
        }
    }

    var caption: String {
        switch self {
        case .ongoing: return "До конца пары"
        case .soon: return "До начала пары"
        case .later: return "Следующая пара"
        case .none: return "Занятий пока нет"
        }
    }
}

// Крупные цифры с названием пары и полоской прогресса
struct CountdownView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LessonsEntry

    var body: some View {
        let state = LessonState(entry)
        switch family {
        case .accessoryInline:
            if let range = state.interval {
                Text(timerInterval: range, countsDown: true)
            } else {
                Text(state.lesson.map { "Пара в \($0.startText)" } ?? state.caption)
            }
        default:
            VStack(alignment: .leading, spacing: 3) {
                Text(state.caption).font(.caption.bold()).foregroundStyle(.blue)
                if let range = state.interval {
                    Text(timerInterval: range, countsDown: true)
                        .font(family == .accessoryRectangular ? .headline.monospacedDigit()
                              : .system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                } else if let lesson = state.lesson {
                    Text(lesson.startText).font(.title2.bold())
                }
                if let lesson = state.lesson {
                    Text(lesson.title).font(.caption).lineLimit(family == .systemSmall ? 2 : 1)
                }
                if let range = state.interval, family != .accessoryRectangular {
                    ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(.blue)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// Круговой прогресс
struct RingView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LessonsEntry

    var body: some View {
        let state = LessonState(entry)
        if let range = state.interval {
            ProgressView(timerInterval: range, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                Text(timerInterval: range, countsDown: true)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
            }
            .progressViewStyle(.circular)
            .tint(.blue)
        } else {
            VStack(spacing: 2) {
                Image(systemName: "clock")
                Text(state.lesson?.startText ?? "—")
                    .font(family == .accessoryCircular ? .caption : .title2.bold())
            }
        }
    }
}

// Сколько осталось до конца всех пар
struct DayEndView: View {
    let entry: LessonsEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("До конца учёбы").font(.caption.bold()).foregroundStyle(.blue)
            if let first = entry.lessons.first?.start,
               let end = entry.lessons.compactMap(\.end).max(),
               let last = entry.lessons.last {
                if first.timeIntervalSince(entry.date) <= 3 * 3600, end > entry.date {
                    Text(timerInterval: entry.date...end, countsDown: true)
                        .font(.title.bold().monospacedDigit())
                } else {
                    Text("Начало в \(entry.lessons.first?.startText ?? "")").font(.headline)
                }
                Text("Пар осталось: \(entry.lessons.count)").font(.caption)
                Text("Последняя: \(last.title)").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            } else {
                Text("Занятий пока нет").font(.headline)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CountdownWidget", provider: LessonsProvider()) { entry in
            CountdownView(entry: entry).widgetCardBackground()
        }
        .configurationDisplayName("До конца пары")
        .description("Отсчёт до конца или начала пары.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct RingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RingWidget", provider: LessonsProvider()) { entry in
            RingView(entry: entry).widgetCardBackground()
        }
        .configurationDisplayName("Кольцо пары")
        .description("Круговой прогресс пары.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct DayEndWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DayEndWidget", provider: LessonsProvider()) { entry in
            DayEndView(entry: entry).widgetCardBackground()
        }
        .configurationDisplayName("До конца учёбы")
        .description("Сколько осталось до конца всех пар.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct ScheduleWidgets: WidgetBundle {
    var body: some Widget {
        LessonsWidget()
        CountdownWidget()
        RingWidget()
        DayEndWidget()
    }
}
