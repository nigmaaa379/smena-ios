import Foundation

/// Форматирование для интерфейса. Реализовано вручную, а не через локаль системы,
/// чтобы строки были одинаковыми на любом телефоне и в тестах.
public enum Format {
    /// Неразрывный пробел: «2 800 ₽» не разорвётся переносом строки.
    public static let nbsp = "\u{00A0}"

    /// `2800` → «2 800 ₽».
    public static func money(_ rubles: Int) -> String {
        grouped(rubles) + nbsp + "₽"
    }

    /// `12500` → «12 500».
    public static func grouped(_ value: Int) -> String {
        let digits = String(value.magnitude)
        var groups: [Substring] = []
        var end = digits.endIndex
        while end > digits.startIndex {
            let start = digits.index(end, offsetBy: -3, limitedBy: digits.startIndex) ?? digits.startIndex
            groups.insert(digits[start..<end], at: 0)
            end = start
        }
        return (value < 0 ? "−" : "") + groups.joined(separator: nbsp)
    }

    /// Русское множественное число: `plural(5, "место", "места", "мест")` → «мест».
    public static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n = count.magnitude % 100
        if (11...14).contains(n) { return many }
        switch n % 10 {
        case 1: return one
        case 2, 3, 4: return few
        default: return many
        }
    }

    /// «3 места».
    public static func count(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        "\(count)\(nbsp)\(plural(count, one, few, many))"
    }

    /// Часы смены: `12` → «12 ч», `7.5` → «7,5 ч».
    public static func hours(_ hours: Double) -> String {
        decimal(hours) + nbsp + "ч"
    }

    /// `60` → «1 час», `90` → «1 ч 30 мин», `30` → «30 минут».
    public static func minutes(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        if h == 0 { return count(m, "минуту", "минуты", "минут") }
        if m == 0 { return count(h, "час", "часа", "часов") }
        return "\(h)\(nbsp)ч \(m)\(nbsp)мин"
    }

    /// `4.8` → «4,8»; целые без дробной части.
    public static func decimal(_ value: Double, digits: Int = 1) -> String {
        let factor = pow(10, Double(digits))
        let rounded = (value * factor).rounded() / factor
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.\(digits)f", rounded).replacingOccurrences(of: ".", with: ",")
    }

    /// Рейтинг с количеством оценок: «4,8 · 12 оценок» или «Новый».
    public static func rating(_ rating: Double?, count: Int) -> String {
        guard let rating, count > 0 else { return "Новый" }
        return "\(decimal(rating)) · \(Format.count(count, "оценка", "оценки", "оценок"))"
    }

    /// `350` → «350 м», `1234` → «1,2 км».
    public static func distance(meters: Double) -> String {
        if meters < 1000 { return "\(Int(meters.rounded()))\(nbsp)м" }
        return decimal(meters / 1000) + nbsp + "км"
    }

    // MARK: Даты (московское время)

    private static let monthsGenitive = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля",
                                         "августа", "сентября", "октября", "ноября", "декабря"]
    private static let weekdaysShort = ["вс", "пн", "вт", "ср", "чт", "пт", "сб"]

    /// «08:00».
    public static func time(_ date: Date) -> String {
        let parts = MoscowTime.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// «15 июля».
    public static func dayMonth(_ date: Date) -> String {
        let parts = MoscowTime.calendar.dateComponents([.day, .month], from: date)
        return "\(parts.day ?? 1)\(nbsp)\(monthsGenitive[(parts.month ?? 1) - 1])"
    }

    /// «Сегодня», «Завтра», «Вчера» или «пт, 15 июля».
    public static func day(_ date: Date, now: Date) -> String {
        let calendar = MoscowTime.calendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "Сегодня"
        case 1: return "Завтра"
        case -1: return "Вчера"
        default:
            let weekday = calendar.component(.weekday, from: date)
            return "\(weekdaysShort[weekday - 1]), \(dayMonth(date))"
        }
    }

    /// «Сегодня, 08:00–20:00».
    public static func shiftWhen(start: Date, end: Date, now: Date) -> String {
        "\(day(start, now: now)), \(time(start))–\(time(end))"
    }

    /// «15 июля, 08:00».
    public static func dateTime(_ date: Date) -> String {
        "\(dayMonth(date)), \(time(date))"
    }

    /// Обратный отсчёт: «через 2 ч 15 мин», «через 40 мин», «через 3 дня».
    public static func countdown(to date: Date, now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "сейчас" }
        if minutes < 60 { return "через \(minutes)\(nbsp)мин" }
        if minutes < 24 * 60 {
            let h = minutes / 60
            let m = minutes % 60
            return m == 0 ? "через \(h)\(nbsp)ч" : "через \(h)\(nbsp)ч \(m)\(nbsp)мин"
        }
        return "через " + count(minutes / (24 * 60), "день", "дня", "дней")
    }

    /// `+79781234567` → «+7 978 123-45-67».
    public static func phone(_ phone: String) -> String {
        let digits = Array(phone.filter(\.isNumber))
        guard digits.count == 11 else { return phone }
        let s = digits.map(String.init)
        return "+\(s[0]) \(s[1...3].joined()) \(s[4...6].joined())-\(s[7...8].joined())-\(s[9...10].joined())"
    }
}
