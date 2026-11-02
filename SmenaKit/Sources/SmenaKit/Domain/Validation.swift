import Foundation

/// Ошибка конкретного поля формы. `field` совпадает с именем поля в API,
/// поэтому серверные `details` и локальные проверки показываются одинаково.
public struct FieldIssue: Error, Sendable, Equatable, Hashable {
    public var field: String
    public var message: String

    public init(field: String, message: String) {
        self.field = field
        self.message = message
    }
}

/// Проверки ввода — те же правила, что у сервера (`services/validation.py`),
/// чтобы ошибка была видна сразу, до отправки формы.
public enum Validation {
    private static let inn10Weights = [2, 4, 10, 3, 5, 9, 4, 6, 8]
    private static let inn11Weights = [7, 2, 4, 10, 3, 5, 9, 4, 6, 8]
    private static let inn12Weights = [3, 7, 2, 4, 10, 3, 5, 9, 4, 6, 8]

    private static func checkDigit(_ digits: [Int], _ weights: [Int]) -> Int {
        zip(digits, weights).reduce(0) { $0 + $1.0 * $1.1 } % 11 % 10
    }

    /// ИНН по контрольным цифрам: 10 цифр — организация, 12 — физлицо или ИП.
    public static func isValidINN(_ inn: String) -> Bool {
        guard inn.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        let digits = inn.compactMap { $0.wholeNumberValue }
        switch digits.count {
        case 10:
            return checkDigit(digits, inn10Weights) == digits[9]
        case 12:
            return checkDigit(digits, inn11Weights) == digits[10] && checkDigit(digits, inn12Weights) == digits[11]
        default:
            return false
        }
    }

    public static func inn(_ raw: String, personOnly: Bool) -> Result<String, FieldIssue> {
        let inn = raw.filter { !$0.isWhitespace }
        if personOnly && inn.count != 12 {
            return .failure(FieldIssue(field: "inn", message: "ИНН самозанятого состоит из 12 цифр."))
        }
        guard isValidINN(inn) else {
            return .failure(FieldIssue(field: "inn", message: "Некорректный ИНН: проверьте цифры."))
        }
        return .success(inn)
    }

    /// Адрес почты: обрезка пробелов, нижний регистр, простая проверка формы (как на сервере).
    public static func email(_ raw: String) -> Result<String, FieldIssue> {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let issue = FieldIssue(field: "destination", message: "Проверьте адрес почты, например name@yandex.ru.")
        guard value.count <= 254, !value.contains(where: \.isWhitespace) else { return .failure(issue) }
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...64).contains(parts[0].count) else { return .failure(issue) }
        let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }), let last = labels.last, last.count >= 2 else {
            return .failure(issue)
        }
        return .success(value)
    }

    /// Российский номер в виде `+7XXXXXXXXXX`. Принимает +7…, 7…, 8… и 10 цифр без кода.
    public static func phone(_ raw: String) -> Result<String, FieldIssue> {
        var digits = raw.filter { $0.isASCII && $0.isNumber }
        if digits.count == 11, let first = digits.first, first == "7" || first == "8" {
            digits = "7" + digits.dropFirst()
        } else if digits.count == 10 {
            digits = "7" + digits
        } else {
            return .failure(FieldIssue(field: "phone", message: "Номер телефона должен быть российским: +7XXXXXXXXXX."))
        }
        return .success("+" + digits)
    }

    /// Схлопывает пробелы и проверяет длину (в символах Unicode, как сервер).
    public static func name(_ raw: String, field: String, label: String = "Имя", maxLength: Int = 100)
        -> Result<String, FieldIssue> {
        let name = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let length = name.unicodeScalars.count
        if length < 2 {
            return .failure(FieldIssue(field: field, message: "\(label): слишком коротко."))
        }
        if length > maxLength {
            return .failure(FieldIssue(field: field, message: "\(label): не длиннее \(maxLength) символов."))
        }
        return .success(name)
    }

    private static let bankAllowed = CharacterSet(charactersIn:
        "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
        + "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюя"
        + " «»\"'().-")

    /// Название банка для выплат по СБП. Номер карты не принимаем — переводим по телефону.
    public static func bankName(_ raw: String) -> Result<String, FieldIssue> {
        let named = name(raw, field: "payout_bank", label: "Название банка", maxLength: 40)
        guard case .success(let bank) = named else { return named }
        guard bank.unicodeScalars.allSatisfy(bankAllowed.contains) else {
            return .failure(FieldIssue(field: "payout_bank",
                                       message: "Название банка: только буквы, цифры, пробелы и дефис."))
        }
        if bank.filter(\.isNumber).count >= 6 {
            return .failure(FieldIssue(field: "payout_bank",
                                       message: "Не указывайте номер карты или счёта — достаточно названия банка."))
        }
        return .success(bank)
    }

    /// Дата рождения → ISO `ГГГГ-ММ-ДД` по московскому календарю. Смены — с 18 лет.
    public static func birthDate(_ born: Date, today: Date, minAge: Int = 18) -> Result<String, FieldIssue> {
        let calendar = MoscowTime.calendar
        let bornParts = calendar.dateComponents([.year, .month, .day], from: born)
        let todayParts = calendar.dateComponents([.year, .month, .day], from: today)
        guard let bornYear = bornParts.year, let bornMonth = bornParts.month, let bornDay = bornParts.day,
              let year = todayParts.year, let month = todayParts.month, let day = todayParts.day else {
            return .failure(FieldIssue(field: "birth_date", message: "Проверьте дату рождения."))
        }
        let hadBirthday = (month, day) >= (bornMonth, bornDay)
        let age = year - bornYear - (hadBirthday ? 0 : 1)
        if age > 100 || born > today {
            return .failure(FieldIssue(field: "birth_date", message: "Проверьте дату рождения."))
        }
        if age < minAge {
            return .failure(FieldIssue(field: "birth_date", message: "Брать смены можно с \(minAge) лет."))
        }
        return .success(String(format: "%04d-%02d-%02d", bornYear, bornMonth, bornDay))
    }
}

extension Result where Failure == FieldIssue {
    /// Значение или `nil`, а ошибка записывается в словарь ошибок формы.
    public func value(collectingInto issues: inout [String: String]) -> Success? {
        switch self {
        case .success(let value):
            return value
        case .failure(let issue):
            issues[issue.field] = issues[issue.field] ?? issue.message
            return nil
        }
    }
}
