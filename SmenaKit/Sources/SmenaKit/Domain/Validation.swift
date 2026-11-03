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
    public static func email(_ raw: String, field: String = "destination") -> Result<String, FieldIssue> {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let issue = FieldIssue(field: field, message: "Проверьте адрес почты, например name@yandex.ru.")
        guard value.count <= 254, !value.contains(where: \.isWhitespace), !value.contains("..") else {
            return .failure(issue)
        }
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

// MARK: - Реквизиты компании: те же правила, что у сервера (поля `company.<имя>`)

extension Validation {
    private static let accountWeights = [7, 1, 3]

    private static func digitsOnly(_ raw: String) -> String { raw.filter { !$0.isWhitespace && $0 != "-" } }

    private static func isDigits(_ value: String) -> Bool { value.allSatisfy { $0.isASCII && $0.isNumber } }

    private static func accountSum(_ value: String) -> Int {
        value.compactMap(\.wholeNumberValue).enumerated().reduce(0) { $0 + $1.element * accountWeights[$1.offset % 3] }
    }

    private static func keyPrefix(_ bik: String, corr: Bool) -> String {
        let digits = Array(bik)
        return corr ? "0" + String(digits[4...5]) : String(digits.suffix(3))
    }

    /// Контрольный ключ счёта (579-П): 3 цифры из БИК + 20 цифр счёта, веса 7-1-3.
    public static func accountKeyOK(bik: String, account: String, corr: Bool = false) -> Bool {
        guard bik.count == 9, account.count == 20, isDigits(bik + account) else { return false }
        return accountSum(keyPrefix(bik, corr: corr) + account) % 10 == 0
    }

    /// Счёт с верным ключом (9-я цифра) — для демо-данных и тестов.
    public static func withAccountKey(bik: String, account: String, corr: Bool = false) -> String {
        var chars = Array(account)
        chars[8] = "0"
        let base = String(chars)
        let key = (10 - accountSum(keyPrefix(bik, corr: corr) + base) % 10) % 10 * 7 % 10
        chars[8] = Character(String(key))
        return String(chars)
    }

    private static func bad(_ field: String, _ message: String) -> Result<String, FieldIssue> {
        .failure(FieldIssue(field: "company.\(field)", message: message))
    }

    public static func companyINN(_ raw: String, individual: Bool) -> Result<String, FieldIssue> {
        let inn = digitsOnly(raw)
        guard inn.count == (individual ? 12 : 10) else {
            return bad("inn", individual ? "ИНН ИП — 12 цифр." : "ИНН юрлица — 10 цифр.")
        }
        guard isValidINN(inn) else { return bad("inn", "Некорректный ИНН: проверьте цифры.") }
        return .success(inn)
    }

    public static func bik(_ raw: String) -> Result<String, FieldIssue> {
        let bik = digitsOnly(raw)
        guard bik.count == 9, isDigits(bik) else { return bad("bik", "БИК состоит из 9 цифр.") }
        guard bik.hasPrefix("04") else { return bad("bik", "БИК российского банка начинается с 04.") }
        return .success(bik)
    }

    public static func account(_ raw: String, bik: String) -> Result<String, FieldIssue> {
        let account = digitsOnly(raw)
        guard account.count == 20, isDigits(account) else { return bad("account", "Расчётный счёт состоит из 20 цифр.") }
        guard ["405", "406", "407", "408"].contains(String(account.prefix(3))) else {
            return bad("account", "Расчётный счёт организации начинается с 405–408.")
        }
        guard accountKeyOK(bik: bik, account: account) else {
            return bad("account", "Счёт не сходится с БИК: проверьте цифры счёта и БИК.")
        }
        return .success(account)
    }

    public static func corrAccount(_ raw: String, bik: String) -> Result<String, FieldIssue> {
        let corr = digitsOnly(raw)
        guard corr.count == 20, isDigits(corr), corr.hasPrefix("30101") else {
            return bad("corr_account", "Корр. счёт: 20 цифр, начинается с 30101.")
        }
        guard corr.suffix(3) == bik.suffix(3), accountKeyOK(bik: bik, account: corr, corr: true) else {
            return bad("corr_account", "Корр. счёт не сходится с БИК.")
        }
        return .success(corr)
    }

    public static func isValidOGRN(_ ogrn: String) -> Bool {
        guard isDigits(ogrn) else { return false }
        switch ogrn.count {
        case 13:
            guard let head = Int64(ogrn.prefix(12)), let last = ogrn.last?.wholeNumberValue else { return false }
            return Int(head % 11 % 10) == last
        case 15:
            guard let head = Int64(ogrn.prefix(14)), let last = ogrn.last?.wholeNumberValue else { return false }
            return Int(head % 13 % 10) == last
        default:
            return false
        }
    }

    public static func ogrn(_ raw: String, individual: Bool) -> Result<String, FieldIssue> {
        let ogrn = digitsOnly(raw)
        let (need, title) = individual ? (15, "ОГРНИП") : (13, "ОГРН")
        guard ogrn.count == need, isDigits(ogrn) else { return bad("ogrn", "\(title) состоит из \(need) цифр.") }
        guard isValidOGRN(ogrn) else { return bad("ogrn", "Некорректный \(title): проверьте цифры.") }
        return .success(ogrn)
    }

    public static func kpp(_ raw: String) -> Result<String, FieldIssue> {
        let kpp = Array(digitsOnly(raw).uppercased())
        let ok = kpp.count == 9 && kpp.enumerated().allSatisfy { index, ch in
            guard ch.isASCII else { return false }
            return (4...5).contains(index) ? (ch.isNumber || ("A"..."Z").contains(ch)) : ch.isNumber
        }
        guard ok else { return bad("kpp", "КПП состоит из 9 символов, например 910201001.") }
        return .success(String(kpp))
    }

    /// Обязательный текст реквизитов: адрес, наименование, должность, доверенность.
    public static func text(_ raw: String, field: String, label: String, minLength: Int = 2, maxLength: Int = 300)
        -> Result<String, FieldIssue> {
        let text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let length = text.unicodeScalars.count
        if length == 0 { return bad(field, "Обязательное поле.") }
        if length < minLength { return bad(field, "\(label): слишком коротко.") }
        if length > maxLength { return bad(field, "\(label): не длиннее \(maxLength) символов.") }
        return .success(text)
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
