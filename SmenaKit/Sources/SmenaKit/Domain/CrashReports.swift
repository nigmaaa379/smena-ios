import Foundation

/// Отчёты о падениях из диагностики MetricKit: заголовок, понятное сообщение и стек в формате Apple
/// («0  Smena  0x0000000100f2c3a4 + 181156») — сервер группирует одинаковые падения по кадрам стека.
/// Без MetricKit: приложение передаёт сюда числа и JSON дерева вызовов, поэтому логика проверяется тестами.
public enum CrashReports {
    /// Сервер принимает тело до 64 КБ, стек — до 48 КБ.
    public static let stackMax = 32_000
    public static let messageMax = 2_000
    static let framesMax = 80

    /// Отчёт о падении из `MXCrashDiagnostic`.
    /// - Parameters:
    ///   - exceptionType: тип исключения Mach (`EXC_BAD_ACCESS` = 1 …).
    ///   - signal: сигнал BSD (`SIGSEGV` = 11 …).
    ///   - objcName: имя исключения Objective-C (`NSInvalidArgumentException`), если оно было.
    ///   - callStack: `MXCallStackTree.jsonRepresentation()`.
    public static func crash(exceptionType: Int?, exceptionCode: Int?, signal: Int?, terminationReason: String?,
                             objcName: String?, objcMessage: String?, callStack: Data, appVersion: String,
                             osVersion: String, device: String, at date: Date) -> CrashReport {
        let title: String
        if let objcName, !objcName.isEmpty {
            title = objcName
        } else {
            let exception = exceptionType.map(exceptionName)
            let signalTitle = signal.map(signalName)
            switch (exception, signalTitle) {
            case let (e?, s?): title = "\(e) (\(s))"
            case let (e?, nil): title = e
            case let (nil, s?): title = s
            default: title = "Падение приложения"
            }
        }
        var parts: [String] = []
        if let objcMessage, !objcMessage.isEmpty { parts.append(objcMessage) }
        if let terminationReason, !terminationReason.isEmpty { parts.append(terminationReason) }
        if let exceptionCode, exceptionCode != 0 { parts.append("Код исключения: \(exceptionCode)") }
        return CrashReport(kind: .crash, title: title, message: clip(parts.joined(separator: "\n"), messageMax),
                           stack: stack(fromCallStackTree: callStack), appVersion: appVersion, osVersion: osVersion,
                           device: device, occurredAt: date)
    }

    /// Отчёт о зависании из `MXHangDiagnostic`: длительность — в сообщении, чтобы зависания группировались.
    public static func hang(seconds: Double, callStack: Data, appVersion: String, osVersion: String, device: String,
                            at date: Date) -> CrashReport {
        let duration = String(format: "%.1f", locale: Locale(identifier: "ru_RU"), max(seconds, 0))
        return CrashReport(kind: .hang, title: "Зависание главного потока",
                           message: "Приложение не отвечало \(duration) с.",
                           stack: stack(fromCallStackTree: callStack), appVersion: appVersion, osVersion: osVersion,
                           device: device, occurredAt: date)
    }

    public static func exceptionName(_ type: Int) -> String {
        switch type {
        case 1: "EXC_BAD_ACCESS"
        case 2: "EXC_BAD_INSTRUCTION"
        case 3: "EXC_ARITHMETIC"
        case 4: "EXC_EMULATION"
        case 5: "EXC_SOFTWARE"
        case 6: "EXC_BREAKPOINT"
        case 10: "EXC_CRASH"
        case 11: "EXC_RESOURCE"
        case 12: "EXC_GUARD"
        default: "EXC_\(type)"
        }
    }

    public static func signalName(_ signal: Int) -> String {
        switch signal {
        case 4: "SIGILL"
        case 5: "SIGTRAP"
        case 6: "SIGABRT"
        case 8: "SIGFPE"
        case 9: "SIGKILL"
        case 10: "SIGBUS"
        case 11: "SIGSEGV"
        case 13: "SIGPIPE"
        default: "SIG\(signal)"
        }
    }

    /// Стек потока, на котором случился сбой, из JSON дерева вызовов MetricKit:
    /// `{"callStacks":[{"threadAttributed":true,"callStackRootFrames":[{"binaryName":…,"address":…,
    /// "offsetIntoBinaryTextSegment":…,"subFrames":[…]}]}]}`. Кадры идут от вершины стека вглубь.
    public static func stack(fromCallStackTree data: Data) -> String {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]], !stacks.isEmpty else { return "" }
        let thread = stacks.first { ($0["threadAttributed"] as? Bool) == true } ?? stacks[0]
        var lines: [String] = []
        var level = thread["callStackRootFrames"] as? [[String: Any]] ?? []
        while let frame = level.first, lines.count < framesMax {
            lines.append(line(frame, index: lines.count))
            level = frame["subFrames"] as? [[String: Any]] ?? []
        }
        return clip(lines.joined(separator: "\n"), stackMax)
    }

    private static func line(_ frame: [String: Any], index: Int) -> String {
        let name = (frame["binaryName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "???"
        let address = number(frame["address"])
        let offset = number(frame["offsetIntoBinaryTextSegment"])
        let hex = String(address, radix: 16)
        let padded = String(repeating: "0", count: max(0, 16 - hex.count)) + hex
        return "\(index)  \(name)  0x\(padded) + \(offset)"
    }

    private static func number(_ value: Any?) -> UInt64 {
        switch value {
        case let n as Int: UInt64(max(n, 0))
        case let n as Double: n > 0 ? UInt64(n) : 0
        case let n as NSNumber: n.uint64Value
        case let s as String: UInt64(s) ?? 0
        default: 0
        }
    }

    static func clip(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) : text
    }
}

/// Очередь отчётов на телефоне: файл на отчёт, отправка при следующем запуске. Старые и лишние выбрасываются,
/// отчёт, который сервер отверг (4xx, кроме 429), — тоже; при сбое сети или 5xx — остаётся до следующего раза.
public struct CrashQueue: Sendable {
    public let directory: URL
    public let maxFiles: Int
    public let maxAge: TimeInterval
    private let now: @Sendable () -> Date

    public init(directory: URL, maxFiles: Int = 20, maxAge: TimeInterval = 14 * 86_400,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.directory = directory
        self.maxFiles = maxFiles
        self.maxAge = maxAge
        self.now = now
    }

    /// Сохранить отчёт. `false` — не удалось записать (нет места).
    @discardableResult
    public func save(_ report: CrashReport) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let stamp = String(max(Int64(report.occurredAt.timeIntervalSince1970 * 1000), 0))
            let padded = String(repeating: "0", count: max(0, 15 - stamp.count)) + stamp
            let name = "crash-\(padded)-\(UUID().uuidString.prefix(8)).json"
            try SmenaJSON.encoder().encode(report).write(to: directory.appendingPathComponent(name), options: .atomic)
            trim()
            return true
        } catch {
            return false
        }
    }

    /// Отчёты, ждущие отправки, от старых к новым.
    public func pending() -> [CrashReport] {
        files().compactMap(load)
    }

    public var count: Int { files().count }

    /// Отправить всё, что накопилось. Возвращает, сколько отчётов принял сервер.
    @discardableResult
    public func flush(using api: any SmenaAPI) async -> Int {
        var sent = 0
        for file in files() {
            guard let report = load(file) else { continue }
            do {
                _ = try await api.reportCrash(report)
                remove(file)
                sent += 1
            } catch let error as APIError {
                if let status = error.status, (400..<500).contains(status), status != 429 {
                    remove(file)   // сервер не примет этот отчёт и в следующий раз
                    continue
                }
                return sent
            } catch {
                return sent
            }
        }
        return sent
    }

    /// Файлы очереди по порядку; заодно удаляются испорченные и устаревшие.
    private func files() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix("crash-") && $0.hasSuffix(".json") }.sorted()
            .map { directory.appendingPathComponent($0) }
            .filter { load($0) != nil }
    }

    private func load(_ file: URL) -> CrashReport? {
        guard let data = try? Data(contentsOf: file),
              let report = try? SmenaJSON.decoder().decode(CrashReport.self, from: data) else {
            remove(file)
            return nil
        }
        if now().timeIntervalSince(report.occurredAt) > maxAge {
            remove(file)
            return nil
        }
        return report
    }

    private func trim() {
        let all = files()
        guard all.count > maxFiles else { return }
        all.prefix(all.count - maxFiles).forEach(remove)
    }

    private func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
    }
}
