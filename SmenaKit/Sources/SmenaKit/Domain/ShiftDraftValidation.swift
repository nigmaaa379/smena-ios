import Foundation

extension ShiftDraft {
    /// Обрезает пробелы по краям текстовых полей перед отправкой.
    public func trimmed() -> ShiftDraft {
        var copy = self
        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    /// Проверяет черновик по правилам сервиса. Пустой словарь — можно публиковать.
    /// Ключи — имена полей API (`title`, `address`, `starts_at`, …).
    public func issues(meta: Meta, now: Date) -> [String: String] {
        let draft = trimmed()
        let rules = meta.rules
        var issues: [String: String] = [:]

        if meta.category(draft.category) == nil {
            issues["category"] = "Выберите категорию."
        }
        if !(3...100).contains(draft.title.unicodeScalars.count) {
            issues["title"] = "Название смены — от 3 до 100 символов."
        }
        if !(5...200).contains(draft.address.unicodeScalars.count) {
            issues["address"] = "Адрес — от 5 до 200 символов."
        }
        if draft.description.unicodeScalars.count > 1000 {
            issues["description"] = "Описание — не длиннее 1000 символов."
        }
        if !(rules.minPay...rules.maxPay).contains(draft.pay) {
            issues["pay"] = "Оплата за смену — от \(Format.money(rules.minPay)) до \(Format.money(rules.maxPay))."
        }
        if !(1...rules.maxSlots).contains(draft.slots) {
            issues["slots"] = "Количество мест — от 1 до \(rules.maxSlots)."
        }

        let lead = TimeInterval(rules.minLeadMin * 60)
        let ahead = TimeInterval(rules.maxAheadDays * 86_400)
        if draft.startsAt < now.addingTimeInterval(lead) {
            issues["starts_at"] = "Смена должна начинаться не раньше чем через \(Format.minutes(rules.minLeadMin))."
        } else if draft.startsAt > now.addingTimeInterval(ahead) {
            issues["starts_at"] = "Публиковать смены можно не более чем на \(rules.maxAheadDays) дней вперёд."
        }
        let duration = draft.endsAt.timeIntervalSince(draft.startsAt)
        let minDuration = TimeInterval(rules.minDurationH * 3600)
        let maxDuration = TimeInterval(rules.maxDurationH * 3600)
        if !(minDuration...maxDuration).contains(duration) {
            issues["ends_at"] = "Длительность смены — от \(rules.minDurationH) до \(rules.maxDurationH) часов."
        }

        if let center = meta.city(named: draft.city) {
            let distance = Geo.distanceMeters(lat1: draft.lat, lon1: draft.lon, lat2: center.lat, lon2: center.lon)
            if distance > Double(rules.maxDistanceFromCityKm * 1000) {
                issues["location"] = "Точка на карте далеко от города \(draft.city). Поставьте метку у объекта."
            }
        } else {
            issues["city"] = "Выберите город."
        }
        return issues
    }
}
