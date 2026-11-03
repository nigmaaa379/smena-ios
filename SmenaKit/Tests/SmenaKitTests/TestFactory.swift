import Foundation
@testable import SmenaKit

/// Сборщики тестовых данных: значения по умолчанию + точечные изменения в тесте.
enum Make {
    static let now = msk(2025, 7, 14, 10, 0)

    static func shift(id: Int = 1, startsAt: Date = msk(2025, 7, 15, 8), hours: Double = 12, pay: Int = 2800,
                      slots: Int = 3, booked: Int = 0, status: ShiftStatus = .open, city: String = "Симферополь",
                      lat: Double = 44.952, lon: Double = 34.102) -> Shift {
        Shift(id: id, title: "Сборщик заказов", category: "warehouse", categoryTitle: "Склад и сборка заказов",
              region: "Крым", city: city, address: "ул. Киевская, 1", lat: lat, lon: lon, startsAt: startsAt,
              endsAt: startsAt.addingTimeInterval(hours * 3600), pay: pay, slots: slots, booked: booked,
              description: "", status: status, employer: EmployerSummary(name: "ООО Склад", rating: 4.8, ratingCount: 5))
    }

    static func record(id: Int = 10, shift: Shift, status: BookingStatus = .booked, rated: Bool? = false,
                       rules: Rules = Rules()) -> BookingRecord {
        BookingRecord(
            id: id, shiftId: shift.id, status: status, createdAt: now.addingTimeInterval(-3600),
            checkinOpensAt: shift.startsAt.addingTimeInterval(TimeInterval(-rules.checkinBeforeMin * 60)),
            checkinClosesAt: shift.startsAt.addingTimeInterval(TimeInterval(rules.checkinAfterMin * 60)),
            freeCancelUntil: shift.startsAt.addingTimeInterval(TimeInterval(-rules.freeCancelHours * 3600)),
            rateUntil: shift.endsAt.addingTimeInterval(TimeInterval(rules.ratingWindowDays * 86_400)),
            rated: rated)
    }

    static func booking(shift: Shift = Make.shift(), status: BookingStatus = .booked, rated: Bool? = false) -> Booking {
        Booking(record: record(shift: shift, status: status, rated: rated), shift: shift, employerPhone: "+79780000000")
    }

    static func roster(id: Int = 20, status: BookingStatus, rated: Bool = false) -> RosterEntry {
        RosterEntry(id: id, status: status, createdAt: now, rated: rated,
                    worker: RosterWorker(name: "Иван Петров", phone: "+79781234567", rating: 4.5, ratingCount: 2))
    }
}
