import Foundation

/// Вид сбоя — как на сервере (`POST /api/v1/crashes`).
public enum CrashKind: String, Codable, Sendable, CaseIterable {
    /// Приложение упало (MetricKit: `MXCrashDiagnostic`).
    case crash
    /// Главный поток долго не отвечал (MetricKit: `MXHangDiagnostic`).
    case hang
}

/// Отчёт о падении. MetricKit отдаёт диагностику при следующем запуске (или раз в сутки); отчёт
/// сохраняется на телефоне и уходит на наш сервер без сторонних сервисов: стек, версия приложения и iOS,
/// модель телефона. Личных данных нет.
public struct CrashReport: Codable, Sendable, Equatable {
    public var platform: String
    public var kind: CrashKind
    public var title: String
    public var message: String
    public var stack: String
    public var appVersion: String
    public var osVersion: String
    public var device: String
    /// Когда отчёт получен — слишком старые выбрасываются, не отправляясь.
    public var occurredAt: Date

    public init(kind: CrashKind = .crash, title: String, message: String = "", stack: String = "", appVersion: String = "",
                osVersion: String = "", device: String = "", occurredAt: Date = Date(), platform: String = "ios") {
        self.platform = platform
        self.kind = kind
        self.title = title
        self.message = message
        self.stack = stack
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.device = device
        self.occurredAt = occurredAt
    }
}

/// Ответ сервера: номер группы и новая ли это ошибка (одинаковые сбои группируются).
public struct CrashAck: Codable, Sendable, Equatable {
    public var id: Int
    public var isNew: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case isNew = "new"
    }

    public init(id: Int = 0, isNew: Bool = false) {
        self.id = id
        self.isNew = isNew
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        isNew = try c.decodeIfPresent(Bool.self, forKey: .isNew) ?? false
    }
}
