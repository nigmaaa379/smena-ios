import Foundation
import Testing
@testable import SmenaKit

@Suite("Декодирование ответов API")
struct DecodingTests {
    @Test func meta() throws {
        let meta = try Fixture.payload(Meta.self, "meta")
        #expect(meta.regions.map(\.name) == ["Крым", "ДНР", "ЛНР"])
        #expect(meta.cities.count == 20)
        #expect(meta.city(named: "Мариуполь")?.lat == 47.097)
        #expect(meta.region(ofCity: "Ялта")?.name == "Крым")
        #expect(meta.category("warehouse")?.title == "Склад и сборка заказов")
        #expect(meta.rules == Rules())
        #expect(meta.consentText.contains("152-ФЗ"))
    }

    @Test func loginFlow() throws {
        let start = try Fixture.payload(LoginStart.self, "login_start")
        #expect(start.deepLink.absoluteString.hasPrefix("https://t.me/smena_test_bot?start=login_"))
        #expect(start.appLink.scheme == "tg")
        let session = try Fixture.payload(SessionToken.self, "login_session")
        #expect(session.telegramId == 100 && session.tokenType == "Bearer" && !session.accessToken.isEmpty)
    }

    @Test func me() throws {
        let worker = try Fixture.payload(Me.self, "me_worker")
        let profile = try #require(worker.profile)
        #expect(profile.role == .worker && profile.isWorker)
        #expect(profile.innMasked.hasSuffix("2259") && profile.payoutBank == "Т-Банк")
        #expect(profile.birthDate == "2001-03-05")
        let fresh = try Fixture.payload(Me.self, "me_unregistered")
        #expect(!fresh.registered && fresh.profile == nil && !fresh.isAdmin)
    }

    @Test func shiftsPage() throws {
        let (items, meta) = try Fixture.list(Shift.self, "shifts_page")
        let shift = try #require(items.first)
        #expect(meta?.hasMore == true)
        #expect(shift.startsAt == msk(2027, 6, 2, 9))
        #expect(shift.hours == 8 && shift.freeSlots == shift.slots - shift.booked)
        #expect(shift.employer?.name == "ООО Ромашка" && shift.checkinCode == nil)
        #expect(shift.hourlyPay == 375)
    }

    @Test func shiftDetailWithMyBooking() throws {
        let detail = try Fixture.payload(ShiftDetail.self, "shift_detail")
        #expect(detail.shift.title == "Сборщик заказов")
        let booking = try #require(detail.myBooking)
        #expect(booking.status == .booked)
        #expect(booking.checkinOpensAt == msk(2027, 6, 2, 8, 30))
        let owner = try Fixture.payload(ShiftDetail.self, "shift_owner")
        #expect(owner.shift.checkinCode?.count == 4 && owner.myBooking == nil)
    }

    @Test func bookings() throws {
        let booking = try Fixture.payload(Booking.self, "booking")
        #expect(booking.status == .booked && booking.employerPhone == "+79787654321")
        #expect(booking.record.rated == false && booking.shift.pay == 3000)
        let (list, _) = try Fixture.list(Booking.self, "my_bookings")
        #expect(list.map(\.id) == [booking.id])
        let checkedIn = try Fixture.payload(Booking.self, "check_in")
        #expect(checkedIn.status == .checkedIn && checkedIn.record.checkinAt == msk(2027, 6, 2, 9))
        let cancellation = try Fixture.payload(BookingCancellation.self, "cancel_booking")
        #expect(cancellation.late && cancellation.strikes == 1 && cancellation.booking.status == .lateCancel)
        #expect(cancellation.booking.employerPhone == nil)
    }

    @Test func employerSide() throws {
        let (roster, _) = try Fixture.list(RosterEntry.self, "roster")
        #expect(roster.first?.worker.name == "Иван Петров" && roster.first?.status == .checkedIn)
        let confirmed = try Fixture.payload(BookingRecord.self, "confirm")
        #expect(confirmed.status == .completed)
        let (shifts, _) = try Fixture.list(Shift.self, "employer_shifts")
        #expect(shifts.allSatisfy { $0.checkinCode != nil })
        let cancelled = try Fixture.payload(ShiftCancellation.self, "cancel_shift")
        #expect(cancelled.shift.status == .cancelled && cancelled.notified == 0)
        let rating = try Fixture.payload(RatingResult.self, "rating")
        #expect(rating.score == 5)
    }

    @Test func earnings() throws {
        let earnings = try Fixture.payload(Earnings.self, "earnings")
        #expect(earnings.pending == 3000 && earnings.paid == 0 && earnings.completed == 1)
        #expect(earnings.recent.first?.status == .pending && earnings.recent.first?.shift.title == "Сборщик заказов")
    }

    @Test func admin() throws {
        let stats = try Fixture.payload(AdminStats.self, "admin_stats")
        #expect(stats.workers == 1 && stats.employersPending == 1 && stats.bookings30d["completed"] == 1)
        #expect(stats.bookings30d["late_cancel"] == 1 && stats.workersByRegion["Крым"] == 1)
        let (employers, _) = try Fixture.list(AdminUser.self, "admin_employers")
        #expect(employers.map(\.companyName) == ["ИП Новиков"])
        let (payouts, meta) = try Fixture.list(AdminPayout.self, "admin_payouts")
        #expect(payouts.first?.worker.bank == "Т-Банк" && meta?.total == 3000 && meta?.count == 1)
    }

    @Test func errors() throws {
        let validation = try SmenaJSON.decoder().decode(ErrorEnvelope.self, from: Fixture.data("error_validation"))
        #expect(validation.error.code == "validation_failed")
        #expect(validation.error.details?.contains { $0.field == "consent" } == true)
        let conflict = try SmenaJSON.decoder().decode(ErrorEnvelope.self, from: Fixture.data("error_conflict"))
        #expect(conflict.error.code == "conflict")
        #expect(!conflict.error.message.isEmpty)
    }

    @Test func encodesDraftInSnakeCaseWithISODates() throws {
        let draft = ShiftDraft(title: "Грузчик", category: "warehouse", city: "Мариуполь", address: "пр. Мира, 40",
                               lat: 47.1, lon: 37.5, startsAt: msk(2027, 6, 2, 9), endsAt: msk(2027, 6, 2, 17),
                               pay: 3500, slots: 2)
        let json = String(decoding: try SmenaJSON.encoder().encode(draft), as: UTF8.self)
        #expect(json.contains(#""starts_at":"2027-06-02T06:00:00Z""#))
        #expect(json.contains(#""ends_at":"2027-06-02T14:00:00Z""#))
        let update = String(decoding: try SmenaJSON.encoder().encode(ProfileUpdate(notifyNew: false)), as: UTF8.self)
        #expect(update == #"{"notify_new":false}"#)
    }
}
