import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SmenaKit

/// Дерево вызовов в формате `MXCallStackTree.jsonRepresentation()`: упал второй поток.
private let tree = """
{"callStackPerThread":true,"callStacks":[
  {"threadAttributed":false,"callStackRootFrames":[{"binaryName":"libsystem_kernel.dylib","address":7000,
    "offsetIntoBinaryTextSegment":10,"sampleCount":1}]},
  {"threadAttributed":true,"callStackRootFrames":[{"binaryUUID":"A1","offsetIntoBinaryTextSegment":181156,"sampleCount":1,
    "binaryName":"Smena","address":4310942628,
    "subFrames":[{"binaryName":"SwiftUI","address":7516192768,"offsetIntoBinaryTextSegment":4096,"sampleCount":1,
      "subFrames":[{"binaryName":"dyld","address":4295000000,"offsetIntoBinaryTextSegment":20,"sampleCount":1}]}]}]}]}
"""

@Suite("Отчёты о падениях")
struct CrashTests {
    @Test func stackFromMetricKitTreeUsesCrashedThread() {
        let lines = CrashReports.stack(fromCallStackTree: Data(tree.utf8)).split(separator: "\n").map(String.init)
        #expect(lines.count == 3)
        #expect(lines.first == "0  Smena  0x0000000100f3c3a4 + 181156")
        #expect(lines[1].hasPrefix("1  SwiftUI  0x") && lines[2].hasPrefix("2  dyld  0x"))
        #expect(CrashReports.stack(fromCallStackTree: Data("not json".utf8)).isEmpty)
    }

    @Test func titlesAndMessages() {
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        let swift = CrashReports.crash(exceptionType: 6, exceptionCode: 1, signal: 5, terminationReason: nil, objcName: nil,
                                       objcMessage: nil, callStack: Data(tree.utf8), appVersion: "1.0.0 (7)",
                                       osVersion: "iPhone OS 17.5 (21F79)", device: "iPhone15,2", at: at)
        #expect(swift.title == "EXC_BREAKPOINT (SIGTRAP)" && swift.kind == .crash && swift.platform == "ios")
        #expect(swift.message == "Код исключения: 1" && swift.occurredAt == at && swift.stack.hasPrefix("0  Smena"))
        let objc = CrashReports.crash(exceptionType: 10, exceptionCode: 0, signal: 6, terminationReason: "Namespace SIGNAL, Code 6",
                                      objcName: "NSInvalidArgumentException", objcMessage: "-[NSNull length]: unrecognized selector",
                                      callStack: Data(), appVersion: "", osVersion: "", device: "", at: at)
        #expect(objc.title == "NSInvalidArgumentException")
        #expect(objc.message == "-[NSNull length]: unrecognized selector\nNamespace SIGNAL, Code 6" && objc.stack.isEmpty)
        let unknown = CrashReports.crash(exceptionType: nil, exceptionCode: nil, signal: nil, terminationReason: nil, objcName: nil,
                                         objcMessage: nil, callStack: Data(), appVersion: "", osVersion: "", device: "", at: at)
        #expect(unknown.title == "Падение приложения")
        let hang = CrashReports.hang(seconds: 3.4, callStack: Data(tree.utf8), appVersion: "1.0.0 (7)", osVersion: "17.5",
                                     device: "iPhone15,2", at: at)
        #expect(hang.kind == .hang && hang.title == "Зависание главного потока" && hang.message == "Приложение не отвечало 3,4 с.")
    }

    @Test func clientSendsReportAnonymouslyOrWithToken() async throws {
        let transport = FakeTransport()
        try transport.stub("POST", "/crashes", status: 201, body: #"{"data":{"id":5,"new":true}}"#)
        let tokens = MemoryTokenStore()
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: tokens, now: { Make.now })
        let report = CrashReport(kind: .hang, title: "Зависание главного потока", message: "m", stack: "0  Smena  0x1 + 1",
                                 appVersion: "1.0.0 (7)", osVersion: "17.5", device: "iPhone15,2", occurredAt: Make.now)
        #expect(try await client.reportCrash(report) == CrashAck(id: 5, isNew: true))
        #expect(transport.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
        let sent = try transport.lastBody()
        #expect(sent["platform"] as? String == "ios" && sent["kind"] as? String == "hang")
        #expect(sent["app_version"] as? String == "1.0.0 (7)" && sent["os_version"] as? String == "17.5")
        #expect(sent["occurred_at"] == nil)
        await tokens.save(SessionToken(accessToken: "tok-1", expiresAt: Make.now.addingTimeInterval(3600)))
        _ = try await client.reportCrash(report)
        #expect(transport.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer tok-1")
        #expect(try await DemoAPI().reportCrash(report) == CrashAck())
    }

    @Test func queueKeepsOnNetworkErrorsAndDropsRejected() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crash-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = TestClock(Make.now)
        let queue = CrashQueue(directory: dir, maxFiles: 3, maxAge: 86_400, now: clock.closure)
        for i in 0..<5 {
            #expect(queue.save(CrashReport(title: "E\(i)", occurredAt: Make.now.addingTimeInterval(Double(i)))))
        }
        // Лишние старые отчёты выброшены.
        #expect(queue.pending().map(\.title) == ["E2", "E3", "E4"])

        let transport = FakeTransport()
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: MemoryTokenStore(),
                                 now: clock.closure)
        transport.failure = APIError.transport("offline")
        #expect(await queue.flush(using: client) == 0 && queue.count == 3)
        transport.failure = nil
        try transport.stub("POST", "/crashes", status: 503, body: #"{"error":{"code":"unavailable","message":"Сервер занят"}}"#)
        try transport.stub("POST", "/crashes", status: 422, body: #"{"error":{"code":"validation_failed","message":"Нет стека"}}"#)
        try transport.stub("POST", "/crashes", status: 201, body: #"{"data":{"id":1,"new":false}}"#)
        // 5xx — повторим позже; 422 — сервер не примет никогда, выбрасываем.
        #expect(await queue.flush(using: client) == 0 && queue.count == 3)
        #expect(await queue.flush(using: client) == 2 && queue.count == 0)

        // Отчёт старше двух недель (здесь — суток) не отправляется.
        queue.save(CrashReport(title: "Old", occurredAt: Make.now))
        clock.advance(minutes: 2 * 24 * 60)
        #expect(queue.pending().isEmpty && queue.count == 0)
    }
}
