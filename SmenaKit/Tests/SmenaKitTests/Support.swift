import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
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

/// Транспорт-заглушка: отвечает заготовками по «МЕТОД путь» и запоминает запросы.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [String: [HTTPResponse]] = [:]
    private(set) var requests: [URLRequest] = []
    var failure: Error?

    func stub(_ method: String, _ path: String, status: Int = 200, fixture: String? = nil, body: String? = nil) throws {
        let data = try fixture.map(Fixture.data) ?? Data((body ?? "").utf8)
        lock.withLock { routes["\(method) /api/v1\(path)", default: []].append(HTTPResponse(status: status, body: data)) }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        try lock.withLock {
            requests.append(request)
            if let failure { throw failure }
            let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
            guard var queue = routes[key], !queue.isEmpty else {
                return HTTPResponse(status: 404, body: Data(#"{"error":{"code":"not_found","message":"Нет заглушки"}}"#.utf8))
            }
            let response = queue.count > 1 ? queue.removeFirst() : queue[0]
            routes[key] = queue
            return response
        }
    }

    var lastRequest: URLRequest? { lock.withLock { requests.last } }

    func lastBody() throws -> [String: Any] {
        let data = try #require(lastRequest?.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

/// Счётчик вызовов из `@Sendable`-замыканий.
actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

/// Управляемые часы для тестов демо-сервера и моделей.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Make.now) {
        current = start
    }

    var now: Date { lock.withLock { current } }

    func advance(minutes: Double) {
        lock.withLock { current = current.addingTimeInterval(minutes * 60) }
    }

    var closure: @Sendable () -> Date { { [self] in now } }
}
