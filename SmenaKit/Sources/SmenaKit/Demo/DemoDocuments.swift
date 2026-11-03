import Foundation

/// Документы демо-режима строятся из записей, смен и счетов — как на сервере: договор при записи,
/// акт после подтверждения смены, счёт к пополнению, оферта после принятия.
struct DemoDocuments {
    static let offerId = 1
    static let contractBase = 100_000
    static let actBase = 200_000
    static let invoiceBase = 300_000
    static let offerSign = "кнопка «Принимаю» в приложении"
    /// Метка «оферта принята заранее» (демо с готовым профилем): дата считается как месяц назад.
    static let acceptedEarlier = Date.distantPast

    /// Когда принята оферта; `nil` — ещё нет.
    var offerAcceptedAt: Date?
    /// Акты, которые исполнитель подписал в демо: запись → время подписи.
    var signedActs: [Int: Date] = [:]
}

extension DemoAPI {
    var offerVersion: String {
        let version = meta.documents?.offerVersion ?? ""
        return version.isEmpty ? "2026-11-01" : version
    }

    var offerRequired: Bool { meta.documents?.offerRequired ?? false }

    func offerStatus() -> OfferStatus {
        OfferStatus(version: offerVersion, accepted: store.documents.offerAcceptedAt != nil, url: meta.documents?.offerUrl,
                    acceptedAt: offerAcceptedAt(), required: offerRequired)
    }

    private func offerAcceptedAt() -> Date? {
        guard let at = store.documents.offerAcceptedAt else { return nil }
        return at == DemoDocuments.acceptedEarlier ? clock().addingTimeInterval(-30 * 86_400) : at
    }

    /// `me` с офертой и счётчиком актов на подпись — как отдаёт сервер.
    func meView() -> Me {
        var view = me
        view.supportUnread = supportUnread
        guard let profile = view.profile else { return view }
        if profile.isWorker {
            view.profile?.instantPayouts = store.business.instantPayouts
            if pricing.enabled { view.profile?.level = store.workerLevel(Self.userId, now: clock()) }
        } else if profile.isEmployer && pricing.enabled {
            view.profile?.tariff = subscription()
        }
        view.offer = offerStatus()
        view.documentsAwaiting = allDocuments().filter(\.isSignable).count
        return view
    }

    func requireOffer() throws {
        if offerRequired && store.documents.offerAcceptedAt == nil {
            throw Self.error(409, "offer_required",
                             "Примите условия оферты сервиса — это займёт минуту: «Профиль» → «Документы».")
        }
    }

    // MARK: Документы

    public func documents(kind: DocumentKind?, offset: Int, limit: Int) async throws -> DocumentList {
        try await pause()
        _ = try requireProfile()
        let all = allDocuments()
        let filtered = kind.map { kind in all.filter { $0.kind == kind } } ?? all
        let page = Array(filtered.dropFirst(max(0, offset)).prefix(max(1, limit)))
        return DocumentList(items: page, hasMore: offset + page.count < filtered.count,
                            awaiting: all.filter(\.isSignable).count)
    }

    public func document(id: Int) async throws -> SmenaDocument {
        try await pause()
        _ = try requireProfile()
        return try findDocument(id)
    }

    public func signDocument(id: Int) async throws -> SmenaDocument {
        try await pause()
        _ = try requireProfile()
        let doc = try findDocument(id)
        guard doc.isSignable, let bookingId = doc.bookingId else {
            throw Self.error(409, "conflict", "Документ уже подписан или его нельзя подписать.")
        }
        store.documents.signedActs[bookingId] = clock()
        return try findDocument(id)
    }

    public func documentLink(id: Int) async throws -> DocumentLink {
        try await pause()
        _ = try requireProfile()
        _ = try findDocument(id)
        throw Self.error(503, "method_unavailable", "В демо-режиме PDF не формируется — он появится в рабочем аккаунте.")
    }

    public func acceptOffer(version: String) async throws -> OfferAcceptance {
        try await pause()
        _ = try requireProfile()
        guard version == offerVersion else {
            throw Self.error(409, "conflict", "Оферта обновилась — откройте новую редакцию и примите её.")
        }
        if store.documents.offerAcceptedAt == nil || store.documents.offerAcceptedAt == DemoDocuments.acceptedEarlier {
            store.documents.offerAcceptedAt = clock()
        }
        guard let doc = allDocuments().first(where: { $0.kind == .offer }) else {
            throw Self.error(404, "not_found", "Документ не найден.")
        }
        return OfferAcceptance(offer: offerStatus(), document: doc)
    }

    private func findDocument(_ id: Int) throws -> SmenaDocument {
        guard let doc = allDocuments().first(where: { $0.id == id }) else {
            throw Self.error(404, "not_found", "Документ не найден.")
        }
        return doc
    }

    /// Все документы пользователя, новые сверху.
    func allDocuments() -> [SmenaDocument] {
        guard let profile = me.profile else { return [] }
        let now = clock()
        var docs: [SmenaDocument] = []
        if let signedAt = offerAcceptedAt() {
            docs.append(SmenaDocument(
                id: DemoDocuments.offerId, kind: .offer, kindTitle: "Оферта",
                number: "ОФ-\(Self.userId)-\(offerVersion.replacingOccurrences(of: "-", with: ""))",
                title: "Принятие оферты, редакция \(offerVersion)", status: .signed, statusTitle: "Подписан",
                createdAt: signedAt, contentHash: Self.demoHash("offer"),
                signatures: [DocumentSignature(party: profile.isWorker ? .worker : .employer, signer: profile.displayName,
                                               signedAt: signedAt, how: DemoDocuments.offerSign)]))
        }
        let mine = bookings.values.filter { stored in
            profile.isWorker ? stored.workerId == Self.userId : shifts[stored.record.shiftId]?.ownerId == Self.userId
        }
        for stored in mine {
            guard let shift = shifts[stored.record.shiftId]?.shift else { continue }
            let record = stored.record
            let employer = profile.isWorker ? (shift.employer?.name ?? "Компания") : profile.displayName
            let worker = profile.isWorker ? profile.fullName : (people[stored.workerId]?.profile.fullName ?? "Исполнитель")
            let counterparty = profile.isWorker ? employer : worker
            let cancelled: Bool = [BookingStatus.cancelled, .lateCancel, .shiftCancelled].contains(record.status)
            docs.append(SmenaDocument(
                id: DemoDocuments.contractBase + record.id, kind: .contract, kindTitle: "Договор",
                number: "Д-" + String(format: "%06d", record.id), title: "Договор оказания услуг: \(shift.title)",
                status: cancelled ? .cancelled : .signed, statusTitle: cancelled ? "Расторгнут" : "Подписан",
                amount: shift.pay, createdAt: record.createdAt, shiftId: shift.id, bookingId: record.id,
                counterparty: counterparty, contentHash: Self.demoHash("contract-\(record.id)"),
                signatures: [
                    DocumentSignature(party: .employer, signer: employer, signedAt: record.createdAt,
                                      how: "публикация смены в аккаунте заказчика"),
                    DocumentSignature(party: .worker, signer: worker, signedAt: record.createdAt,
                                      how: "кнопка «Записаться» на смену"),
                ]))
            guard record.status == .completed else { continue }
            let actAt = record.checkoutAt ?? shift.endsAt
            let workerSignedAt = store.documents.signedActs[record.id]
                ?? (shift.endsAt < now.addingTimeInterval(-5 * 86_400) ? actAt.addingTimeInterval(2 * 3_600) : nil)
            var signatures = [DocumentSignature(party: .employer, signer: employer, signedAt: actAt,
                                                how: "подтверждение смены в аккаунте заказчика")]
            if let workerSignedAt {
                signatures.append(DocumentSignature(party: .worker, signer: worker, signedAt: workerSignedAt,
                                                    how: "кнопка «Подписать» в приложении"))
            }
            let signed = workerSignedAt != nil
            docs.append(SmenaDocument(
                id: DemoDocuments.actBase + record.id, kind: .act, kindTitle: "Акт",
                number: "А-" + String(format: "%06d", record.id), title: "Акт об оказании услуг: \(shift.title)",
                status: signed ? .signed : .awaiting, statusTitle: signed ? "Подписан" : "Ждёт подписи",
                amount: payout(forBooking: record.id)?.amount ?? shift.pay, createdAt: actAt, shiftId: shift.id,
                bookingId: record.id, counterparty: counterparty, canSign: profile.isWorker && !signed,
                contentHash: Self.demoHash("act-\(record.id)"), signatures: signatures))
        }
        if profile.isEmployer {
            for topup in store.wallet.topups.values {
                let status: DocumentStatus
                let title: String
                switch topup.status {
                case .awaiting: status = .issued; title = "Ждёт оплаты"
                case .paid: status = .paid; title = "Оплачен"
                case .cancelled: status = .cancelled; title = "Отменён"
                }
                docs.append(SmenaDocument(
                    id: DemoDocuments.invoiceBase + topup.id, kind: .invoice, kindTitle: "Счёт", number: topup.number,
                    title: "Счёт на оплату № \(topup.number)", status: status, statusTitle: title, amount: topup.amount,
                    createdAt: topup.createdAt, topupId: topup.id, counterparty: topup.invoice.recipient?.name,
                    contentHash: Self.demoHash("invoice-\(topup.id)")))
            }
        }
        return docs.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id }
    }

    /// Похожая на SHA-256 строка (64 hex-символа): в демо содержимое не хранится.
    static func demoHash(_ seed: String) -> String {
        var state: UInt64 = 0xcbf2_9ce4_8422_2325
        var out = ""
        for round in 0..<4 {
            for byte in "demo:\(seed):\(round)".utf8 {
                state ^= UInt64(byte)
                state = state &* 0x0000_0100_0000_01b3
            }
            out += String(format: "%016llx", state)
        }
        return out
    }
}
