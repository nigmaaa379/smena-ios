import Foundation
@testable import SmenaKit

/// Фикстуры — настоящие ответы API бота (scripts/export-fixtures.py).
enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw FixtureError.missing(name)
        }
        return try Data(contentsOf: url)
    }

    static func payload<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try SmenaJSON.decoder().decode(DataEnvelope<T>.self, from: data(name)).data
    }

    static func list<T: Decodable>(_ type: T.Type, _ name: String) throws -> (items: [T], meta: ListMeta?) {
        let envelope = try SmenaJSON.decoder().decode(ListEnvelope<T>.self, from: data(name))
        return (envelope.data, envelope.meta)
    }
}

enum FixtureError: Error { case missing(String) }

let moscow = TimeZone(identifier: "Europe/Moscow")!

/// Дата в часовом поясе сервиса (МСК) — как в фикстурах.
func msk(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = moscow
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}
