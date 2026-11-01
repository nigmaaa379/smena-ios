import Foundation

/// Сервис работает по московскому времени — даты показываем и считаем в нём,
/// независимо от часового пояса телефона.
public enum MoscowTime {
    public static let timeZone: TimeZone = TimeZone(identifier: "Europe/Moscow")
        ?? TimeZone(secondsFromGMT: 3 * 3600)!

    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "ru_RU")
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Дата и время в Москве → `Date`.
    public static func date(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
    }

    /// Ближайшая «круглая» отметка: удобное начало смены по умолчанию в форме.
    public static func nextRoundHour(after date: Date, plusHours: Int) -> Date {
        let shifted = date.addingTimeInterval(TimeInterval(plusHours * 3600))
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: shifted)
        let floored = calendar.date(from: parts) ?? shifted
        return floored < shifted ? floored.addingTimeInterval(3600) : floored
    }
}
