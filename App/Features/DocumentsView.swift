import SmenaKit
import SwiftUI

/// Документы: оферта, договоры и акты по сменам, счета. Акт подписывается здесь же, любой документ — в PDF.
struct DocumentsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var model: DocumentsModel
    @State private var showOffer = false

    init(api: any SmenaAPI, apiBase: URL, onChanged: @escaping @MainActor () async -> Void) {
        _model = State(initialValue: DocumentsModel(api: api, apiBase: apiBase, onChanged: onChanged))
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let offer = app.me?.offer, offer.needsAcceptance {
                    PaperCard {
                        Text("Примите оферту сервиса")
                            .font(.smena(.headline))
                        Text(DocumentText.offerWhy)
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            showOffer = true
                        } label: {
                            Label("Посмотреть и принять", systemImage: "checkmark.seal")
                        }
                        .buttonStyle(.smena(.pink, compact: true))
                        .accessibilityIdentifier("documents.offer")
                    }
                }
                if model.awaiting > 0 {
                    InfoNote(text: "\(Format.count(model.awaiting, "акт ждёт", "акта ждут", "актов ждут")) вашей подписи.",
                             systemImage: "signature", tone: .accent)
                        .accessibilityIdentifier("documents.awaiting")
                }
                filters
                content
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 24)
        }
        .refreshable { await model.load() }
        .groundBackground()
        .navigationTitle("Документы")
        .task { if !model.loaded { await model.load() } }
        .noticeBanner($model.notice)
        .onChange(of: model.externalURL) {
            // PDF открывается по короткоживущей ссылке в Safari: там его можно сохранить или отправить.
            guard let url = model.externalURL else { return }
            model.externalURL = nil
            openURL(url)
        }
        .sheet(item: $model.opened) { doc in
            DocumentSheet(model: model, document: doc)
        }
        .sheet(isPresented: $showOffer) {
            if let offer = app.me?.offer { OfferSheet(offer: offer) }
        }
        .onChange(of: app.me?.offer?.accepted) {
            if app.me?.offer?.accepted == true { Task { await model.load() } }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DocumentText.filters) { filter in
                    let selected = model.filter == filter.kind
                    Button {
                        Haptics.selection()
                        Task { await model.select(filter.kind) }
                    } label: {
                        Text(filter.title)
                    }
                    .buttonStyle(ChipButtonStyle(isSelected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("documents.filter.\(filter.id)")
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 4)
        }
        .padding(.horizontal, -Theme.gutter)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Вид документа")
    }

    @ViewBuilder
    private var content: some View {
        if !model.loaded, let error = model.errorMessage {
            ErrorState(message: error) { await model.load() }
        } else if !model.loaded {
            LoadingState()
        } else if model.items.isEmpty {
            InfoNote(text: model.filter == nil ? DocumentText.empty : "Таких документов пока нет.", systemImage: "doc.text")
        } else {
            ForEach(model.items) { doc in
                DocumentRow(document: doc) { model.opened = doc }
            }
            if model.hasMore {
                AsyncButton {
                    await model.loadMore()
                } label: {
                    Text("Показать ещё")
                }
                .buttonStyle(.smena(.ghost, compact: true))
                .accessibilityIdentifier("documents.more")
            }
        }
    }
}

private struct DocumentRow: View {
    let document: SmenaDocument
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            PaperCard {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: document.kind.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(document.title)
                            .font(.smena(.headline))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let counterparty = document.counterparty, !counterparty.isEmpty {
                            Text(counterparty)
                                .font(.smena(.callout))
                        }
                        Text(DocumentText.subtitle(document))
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    }
                    Spacer(minLength: 8)
                    StatusBadge(title: document.isSignable ? "Подпишите" : DocumentText.status(document),
                                tone: document.status.tone)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Открыть документ")
        .accessibilityIdentifier("documents.row")
    }
}

/// Карточка документа: реквизиты, подписи сторон, подписать акт, открыть PDF.
private struct DocumentSheet: View {
    let model: DocumentsModel
    let document: SmenaDocument
    @Environment(\.dismiss) private var dismiss

    private var doc: SmenaDocument {
        if let opened = model.opened, opened.id == document.id { return opened }
        return document
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(doc.title)
                        .font(.smena(.headline))
                        .fixedSize(horizontal: false, vertical: true)
                    LeaderRow(label: "Статус") {
                        StatusBadge(title: DocumentText.status(doc), tone: doc.status.tone)
                    }
                    if let amount = doc.amount, amount > 0 { LeaderRow("Сумма", value: Format.money(amount)) }
                    if let counterparty = doc.counterparty, !counterparty.isEmpty {
                        LeaderRow(doc.kind == .invoice ? "Получатель" : "Вторая сторона", value: counterparty)
                    }
                    LeaderRow("Дата", value: Format.dateTime(doc.createdAt))
                    if doc.kind != .invoice { signatures }
                    if let hash = doc.contentHash, !hash.isEmpty {
                        Text("Контрольная сумма: \(String(hash.prefix(16)))…")
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                            .textSelection(.enabled)
                    }
                    if doc.isSignable {
                        InfoNote(text: DocumentText.signExplained, systemImage: "signature", tone: .accent)
                        AsyncButton {
                            await model.sign(doc)
                        } label: {
                            Label("Подписать", systemImage: "checkmark.seal.fill")
                        }
                        .buttonStyle(.smena(.pink))
                        .accessibilityIdentifier("document.sign")
                    }
                    AsyncButton {
                        await model.openPDF(doc)
                    } label: {
                        Label(model.linkingId == doc.id ? "Готовим PDF…" : "Открыть PDF", systemImage: "arrow.down.doc")
                    }
                    .buttonStyle(.smena(doc.isSignable ? .outline : .ink))
                    .accessibilityIdentifier("document.pdf")
                }
                .padding(Theme.gutter)
                .foregroundStyle(Theme.ink)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("\(DocumentText.kind(doc)) № \(doc.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var parties: [DocumentParty] {
        doc.kind == .offer ? doc.allSignatures.map(\.party) : [.employer, .worker]
    }

    @ViewBuilder
    private var signatures: some View {
        Text("Подписи")
            .font(.smena(.captionBold))
            .textCase(.uppercase)
            .tracking(0.4)
            .foregroundStyle(Theme.inkSoft)
            .accessibilityAddTraits(.isHeader)
        ForEach(parties, id: \.self) { party in
            let signature = doc.signature(party)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: signature == nil ? "circle.dashed" : "checkmark.seal.fill")
                    .foregroundStyle(signature == nil ? Theme.inkSoft : Theme.positive)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(signature.map(DocumentText.signer) ?? party.title)
                        .font(.smena(.bodyBold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let signature {
                        Text([Format.dateTime(signature.signedAt), signature.how ?? ""].filter { !$0.isEmpty }
                            .joined(separator: " · "))
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(doc.status == .cancelled ? "Не подписан" : "Ждёт подписи")
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Принятие оферты: краткое содержание, полный текст на сервере, «Принимаю условия» или «Позже».
struct OfferSheet: View {
    let offer: OfferStatus
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    init(offer: OfferStatus) {
        self.offer = offer
    }

    private var fullTextURL: URL? {
        SafeLinks.documentURL(offer.url ?? app.meta?.documents?.offerUrl ?? SafeLinks.offerPath,
                              apiBase: AppEnvironment.serverURL, allowHTTP: AppEnvironment.isDebugBuild)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Редакция от \(offer.version.split(separator: "-").reversed().joined(separator: "."))")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                    Text(DocumentText.offerSummary)
                        .font(.smena(.body))
                        .fixedSize(horizontal: false, vertical: true)
                    InfoNote(text: DocumentText.offerWhy, systemImage: "exclamationmark.circle.fill", tone: .accent)
                    if let url = fullTextURL {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Читать полностью", systemImage: "doc.text")
                        }
                        .buttonStyle(.smena(.outline))
                        .accessibilityIdentifier("offer.read")
                    }
                    AsyncButton {
                        if await app.acceptOffer() { dismiss() }
                    } label: {
                        Label("Принимаю условия", systemImage: "checkmark.seal.fill")
                    }
                    .buttonStyle(.smena(.pink))
                    .accessibilityIdentifier("offer.accept")
                    Button {
                        app.offerPostponed = true
                        dismiss()
                    } label: {
                        Text("Позже")
                    }
                    .buttonStyle(.smena(.outline, compact: true))
                    .accessibilityIdentifier("offer.later")
                }
                .padding(Theme.gutter)
                .foregroundStyle(Theme.ink)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Оферта сервиса")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
