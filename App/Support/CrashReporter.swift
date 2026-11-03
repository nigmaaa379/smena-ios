import Foundation
import MetricKit
import SmenaKit

/// Свои отчёты о падениях без сторонних SDK. MetricKit отдаёт диагностику падений и зависаний при следующем
/// запуске (или раз в сутки): сохраняем её в очередь на телефоне и отправляем на наш сервер (`POST /api/v1/crashes`).
/// Стек не символизирован — адреса и смещения в бинарнике расшифровываются по dSYM сборки.
final class CrashReporter: NSObject, MXMetricManagerSubscriber, Sendable {
    static let shared = CrashReporter()

    let queue: CrashQueue

    private override init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        queue = CrashQueue(directory: base.appendingPathComponent("CrashReports", isDirectory: true))
        super.init()
    }

    /// Подписаться на диагностику. В UI-тестах не подписываемся: отчёты симулятора не нужны.
    func install() {
        guard !AppEnvironment.isUITesting else { return }
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for report in Self.reports(from: payload) {
                queue.save(report)
            }
        }
    }

    private static func reports(from payload: MXDiagnosticPayload) -> [CrashReport] {
        let at = payload.timeStampEnd
        let crashes: [CrashReport] = (payload.crashDiagnostics ?? []).map { diagnostic in
            let reason = diagnostic.exceptionReason
            return CrashReports.crash(
                exceptionType: diagnostic.exceptionType?.intValue, exceptionCode: diagnostic.exceptionCode?.intValue,
                signal: diagnostic.signal?.intValue, terminationReason: diagnostic.terminationReason,
                objcName: reason?.exceptionName, objcMessage: reason?.composedMessage,
                callStack: diagnostic.callStackTree.jsonRepresentation(), appVersion: version(diagnostic),
                osVersion: diagnostic.metaData.osVersion, device: diagnostic.metaData.deviceType, at: at)
        }
        let hangs: [CrashReport] = (payload.hangDiagnostics ?? []).map { diagnostic in
            CrashReports.hang(
                seconds: diagnostic.hangDuration.converted(to: .seconds).value,
                callStack: diagnostic.callStackTree.jsonRepresentation(), appVersion: version(diagnostic),
                osVersion: diagnostic.metaData.osVersion, device: diagnostic.metaData.deviceType, at: at)
        }
        return crashes + hangs
    }

    /// «1.0.0 (57)» — как `AppEnvironment.appVersion`, чтобы сервер сравнивал версии.
    private static func version(_ diagnostic: MXDiagnostic) -> String {
        "\(diagnostic.applicationVersion) (\(diagnostic.metaData.applicationBuildVersion))"
    }
}
