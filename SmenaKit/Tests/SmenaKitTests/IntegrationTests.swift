import Foundation
import Testing
@testable import SmenaKit

/// Сквозной сценарий против настоящего API бота. Запуск:
/// `python scripts/dev_api.py --port 8080 --auto-approve-as 100` в репозитории бота,
/// затем `SMENA_API_URL=http://127.0.0.1:8080 swift test`.
/// Работодатель и администратор — отдельные экземпляры с `--auto-approve-as 200` / `999`
/// в переменных `SMENA_EMPLOYER_API_URL` и `SMENA_ADMIN_API_URL`.
@Suite("Интеграция с API бота")
struct IntegrationTests {
    static func server(_ variable: String) -> URL? {
        ProcessInfo.processInfo.environment[variable].flatMap(URL.init(string:))
    }

    /// Вход через бота: dev-сервер подтверждает вход автоматически.
    static func signedIn(_ variable: String, as telegramId: Int64) async throws -> SmenaClient {
        let base = try #require(server(variable))
        let api = SmenaClient(baseURL: base, tokens: MemoryTokenStore())
        let login = try await api.startLogin()
        var token: SessionToken?
        for _ in 0..<20 where token == nil {
            if case .approved(let approved) = try await api.pollLogin(id: login.id, secret: login.secret) {
                token = approved
            } else {
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        #expect((token?.userId ?? token?.telegramId) == telegramId)
        return api
    }

    @Test(.enabled(if: server("SMENA_API_URL") != nil))
    func workerJourney() async throws {
        let api = try await Self.signedIn("SMENA_API_URL", as: 100)
        let meta = try await api.meta()
        #expect(meta.cities.count == 20)

        let me = try await api.me()
        let city = try #require(me.profile?.city)
        let page = try await api.shifts(city: city, category: nil, limit: 10, offset: 0)
        let target = try #require(page.items.first { $0.freeSlots > 0 })

        let detail = try await api.shift(id: target.id)
        #expect(detail.shift.id == target.id)

        let booking = try await api.book(shiftId: target.id)
        #expect(booking.status == .booked && booking.employerPhone != nil)
        let active = try await api.myBookings(scope: .active, limit: 20)
        #expect(active.contains { $0.id == booking.id })

        do {
            _ = try await api.book(shiftId: target.id)
            Issue.record("повторная запись должна отклоняться")
        } catch let error as APIError {
            #expect(error.status == 409)
        }

        let cancellation = try await api.cancelBooking(id: booking.id)
        #expect([.cancelled, .lateCancel].contains(cancellation.booking.status))

        let updated = try await api.updateProfile(ProfileUpdate(notifyNew: false))
        #expect(updated.profile?.notifyNew == false)
        _ = try await api.earnings()

        await api.logout()
        #expect(await !api.hasSession())
    }
}

extension IntegrationTests {
    @Test(.enabled(if: server("SMENA_EMPLOYER_API_URL") != nil))
    func employerJourney() async throws {
        let api = try await Self.signedIn("SMENA_EMPLOYER_API_URL", as: 200)
        let meta = try await api.meta()
        let me = try await api.me()
        let profile = try #require(me.profile)
        #expect(profile.isEmployer && profile.verified)
        let city = try #require(meta.city(named: profile.city))

        let start = MoscowTime.nextRoundHour(after: Date(), plusHours: 26)
        let draft = ShiftDraft(title: "Комплектовщик", category: "warehouse", city: city.name,
                               address: "ул. Интеграционная, 7", lat: city.lat + 0.01, lon: city.lon + 0.01,
                               startsAt: start, endsAt: start.addingTimeInterval(8 * 3600), pay: 3200, slots: 2,
                               description: "Проверка сквозного сценария")
        #expect(draft.issues(meta: meta, now: Date()).isEmpty)
        let created = try await api.createShift(draft)
        #expect(created.startsAt == start && created.pay == 3200 && created.title == "Комплектовщик")

        let mine = try await api.myShifts(includePast: false)
        let listed = try #require(mine.first { $0.id == created.id })
        #expect(listed.checkinCode?.count == 4)
        let detail = try await api.shift(id: created.id)
        #expect(detail.shift.checkinCode == listed.checkinCode)
        #expect(try await api.roster(shiftId: created.id).isEmpty)

        var invalid = draft
        invalid.pay = 10
        do {
            _ = try await api.createShift(invalid)
            Issue.record("сервер должен отклонить оплату ниже минимума")
        } catch let error as APIError {
            #expect(error.status == 422)
        }

        let cancelled = try await api.cancelShift(id: created.id)
        #expect(cancelled.shift.status == .cancelled)
    }

    @Test(.enabled(if: server("SMENA_ADMIN_API_URL") != nil))
    func adminJourney() async throws {
        let api = try await Self.signedIn("SMENA_ADMIN_API_URL", as: 999)
        #expect(try await api.me().isAdmin)
        let stats = try await api.adminStats()
        #expect(stats.workers >= 1)
        _ = try await api.pendingEmployers()
        let payouts = try await api.pendingPayouts()
        #expect(payouts.count == payouts.items.count)
    }
}
