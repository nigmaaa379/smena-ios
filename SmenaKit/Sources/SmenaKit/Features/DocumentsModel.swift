import Foundation
import Observation

/// Документы: оферта, договоры и акты по сменам, счета. Акт можно подписать в приложении,
/// любой документ — открыть в PDF: сервер выдаёт короткоживущую ссылку, экран открывает её в браузере (`externalURL`).
@Observable @MainActor
public final class DocumentsModel {
    public static let page = 50

    public private(set) var items: [SmenaDocument] = []
    public private(set) var filter: DocumentKind?
    public private(set) var hasMore = false
    public private(set) var awaiting = 0
    public private(set) var isLoading = false
    public private(set) var loaded = false
    public private(set) var errorMessage: String?
    public var notice: Notice?
    /// Открытый документ (лист с подписями и действиями).
    public var opened: SmenaDocument?
    /// PDF или текст оферты — экран открывает ссылку и сбрасывает.
    public var externalURL: URL?
    /// Документ, для которого запрашивается ссылка на PDF.
    public private(set) var linkingId: Int?
    /// Идёт подпись акта.
    public private(set) var isSigning = false

    private let api: any SmenaAPI
    private let apiBase: URL
    private let debugLinks: Bool
    private let onChanged: @MainActor () async -> Void

    /// - Parameters:
    ///   - apiBase: адрес API: ссылки на PDF и оферту должны вести на него.
    ///   - onChanged: после подписи — обновить профиль (счётчик актов на подпись).
    public init(api: any SmenaAPI, apiBase: URL, debugLinks: Bool = SafeLinks.allowsTestPaymentHosts,
                onChanged: @escaping @MainActor () async -> Void = {}) {
        self.api = api
        self.apiBase = apiBase
        self.debugLinks = debugLinks
        self.onChanged = onChanged
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let kind = filter
        guard let page = await attempt({ try await api.documents(kind: kind, offset: 0, limit: Self.page) },
                                       onError: { errorMessage = $0.userMessage }) else { return }
        items = page.items
        hasMore = page.hasMore
        awaiting = page.awaiting
        loaded = true
        if let current = opened { opened = page.items.first { $0.id == current.id } ?? current }
    }

    public func select(_ kind: DocumentKind?) async {
        if kind == filter && loaded { return }
        filter = kind
        await load()
    }

    public func loadMore() async {
        guard hasMore else { return }
        let kind = filter, offset = items.count
        guard let page = await attempt({ try await api.documents(kind: kind, offset: offset, limit: Self.page) },
                                       onError: { notice = .error($0) }) else { return }
        let known = Set(items.map(\.id))
        items += page.items.filter { !known.contains($0.id) }
        hasMore = page.hasMore
        awaiting = page.awaiting
    }

    /// Подписать акт. `true` — подписан.
    @discardableResult
    public func sign(_ doc: SmenaDocument) async -> Bool {
        guard doc.isSignable, !isSigning else { return false }
        isSigning = true
        defer { isSigning = false }
        guard let signed = await attempt({ try await api.signDocument(id: doc.id) }, onError: { notice = .error($0) }) else {
            return false
        }
        if let index = items.firstIndex(where: { $0.id == signed.id }) { items[index] = signed }
        opened = signed
        awaiting = max(0, awaiting - 1)
        notice = Notice("\(DocumentText.kind(signed)) № \(signed.number) подписан.")
        await onChanged()
        return true
    }

    /// PDF документа: короткоживущая ссылка с сервера → браузер.
    public func openPDF(_ doc: SmenaDocument) async { await openPDF(id: doc.id) }

    public func openPDF(id: Int) async {
        guard linkingId == nil else { return }
        linkingId = id
        defer { linkingId = nil }
        guard let link = await attempt({ try await api.documentLink(id: id) }, onError: { notice = .error($0) }) else { return }
        guard let url = SafeLinks.documentURL(link.url, apiBase: apiBase, allowHTTP: debugLinks) else {
            notice = Notice("Сервер вернул некорректную ссылку на документ. Обратитесь в поддержку.", style: .error)
            return
        }
        externalURL = url
    }
}
