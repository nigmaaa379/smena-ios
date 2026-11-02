import Foundation

/// Кодеки API: snake_case ↔ camelCase, даты ISO 8601 со смещением.
public enum SmenaJSON {
    /// `lateCancel` → `late_cancel`; already snake-cased strings are returned unchanged.
    public static func snakeCased(_ value: String) -> String {
        var result = ""
        for character in value {
            if character.isUppercase, character.isASCII {
                if !result.isEmpty { result.append("_") }
                result.append(contentsOf: character.lowercased())
            } else {
                result.append(character)
            }
        }
        return result
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

/// Конверт успешного ответа: `{"data": ..., "meta": ...}`.
struct DataEnvelope<Payload: Decodable>: Decodable {
    let data: Payload
}

struct ListMeta: Decodable {
    let hasMore: Bool?
    let offset: Int?
    let count: Int?
    let total: Int?
    let open: Int?
    /// Документы: сколько актов ждут подписи.
    let awaiting: Int?
    /// Поддержка: обращения с непрочитанным ответом.
    let unread: Int?
}

struct ListEnvelope<Item: Decodable>: Decodable {
    let data: [Item]
    let meta: ListMeta?
}

struct ErrorEnvelope: Decodable {
    struct Body: Decodable {
        let code: String
        let message: String
        let details: [FieldError]?
    }

    let error: Body
}
