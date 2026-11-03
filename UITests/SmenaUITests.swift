import XCTest

/// Сквозные сценарии на демо-данных (без сервера и Telegram) + скриншоты для ревью дизайна.
final class SmenaUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-SmenaUITests"] + arguments
        app.launch()
        return app
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func hideKeyboard(_ app: XCUIApplication) {
        let done = app.toolbars.buttons["Готово"]
        if done.exists && done.isHittable { done.tap() }
    }

    func testLoginScreen() {
        let app = launch(["-SmenaOfflineLogin"])
        XCTAssertTrue(app.buttons["login.telegram"].waitForExistence(timeout: 15))
        snapshot("01-login")
        app.swipeUp()
        snapshot("02-login-bottom")
        app.buttons["login.demo"].tap()
        XCTAssertTrue(app.buttons["Как исполнитель"].waitForExistence(timeout: 5))
        snapshot("03-login-demo-dialog")
        app.buttons["Как исполнитель"].tap()
        XCTAssertTrue(app.tabBars.buttons["Смены"].waitForExistence(timeout: 15))
    }

    func testWorkerJourney() {
        let app = launch(["-SmenaDemo", "worker"])
        let cards = app.buttons.matching(identifier: "feed.shift")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
        snapshot("10-feed")

        // Ближайшая смена в демо может пересекаться с уже записанной — карточка показывает это заранее.
        let book = app.buttons["shift.book"]
        let booked = app.buttons["shift.openBookings"]
        var opened = false
        for index in 0..<3 where cards.count > index {
            cards.element(boundBy: index).tap()
            XCTAssertTrue(app.navigationBars["Смена"].waitForExistence(timeout: 10))
            sleep(1)  // карточка догружает подробности и свои записи
            if book.exists || booked.exists {
                opened = true
                break
            }
            snapshot("11-shift-unavailable-\(index)")
            app.navigationBars["Смена"].buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(opened, "нет смены, доступной для записи")
        snapshot("11-shift-detail")
        app.swipeUp()
        snapshot("12-shift-detail-map")
        if book.exists {
            book.tap()
            XCTAssertTrue(booked.waitForExistence(timeout: 10))
            snapshot("13-shift-booked")
        }

        // На карточке смены таб-бара нет — в «Мои смены» ведёт кнопка у записи.
        booked.tap()
        XCTAssertTrue(app.navigationBars["Мои смены"].waitForExistence(timeout: 10))
        sleep(1)
        snapshot("14-my-shifts")
        let cancel = app.buttons["booking.cancel"].firstMatch
        if cancel.exists {
            cancel.tap()
            XCTAssertTrue(app.buttons["Не отменять"].waitForExistence(timeout: 5))
            snapshot("15-cancel-dialog")
            app.buttons["Не отменять"].tap()
        }

        app.tabBars.buttons["Кошелёк"].tap()
        XCTAssertTrue(element(app, "wallet.summary").waitForExistence(timeout: 10))
        snapshot("16-wallet")
        let addSbp = app.buttons["wallet.addSbp"]
        if addSbp.waitForExistence(timeout: 5) {
            addSbp.tap()
            XCTAssertTrue(app.textFields["sbp.phone"].waitForExistence(timeout: 10))
            sleep(1)
            snapshot("16-wallet-sbp")
            app.buttons["Закрыть"].tap()
        }

        app.tabBars.buttons["Профиль"].tap()
        XCTAssertTrue(app.buttons["profile.signOut"].waitForExistence(timeout: 10))
        snapshot("17-profile")

        if app.tabBars.buttons["Админ"].exists {
            app.tabBars.buttons["Админ"].tap()
            XCTAssertTrue(app.navigationBars["Админ"].waitForExistence(timeout: 10))
            sleep(1)
            snapshot("18-admin")
        }
    }

    func testEmployerJourney() {
        let app = launch(["-SmenaDemo", "employer"])
        let shift = app.buttons["employer.shift"].firstMatch
        XCTAssertTrue(shift.waitForExistence(timeout: 15))
        snapshot("20-employer-shifts")

        shift.tap()
        XCTAssertTrue(element(app, "roster.code").waitForExistence(timeout: 10))
        sleep(1)
        snapshot("21-roster")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let publish = app.buttons["employer.publish"]
        XCTAssertTrue(publish.waitForExistence(timeout: 10))
        publish.tap()
        let submit = app.buttons["form.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 10))
        snapshot("22-new-shift")
        submit.tap()
        XCTAssertTrue(element(app, "form.error").waitForExistence(timeout: 5))
        snapshot("23-new-shift-errors")

        let title = app.textFields["form.title"]
        title.tap()
        title.typeText("Gruzchik na sklad")
        let address = app.textFields["form.address"]
        address.tap()
        address.typeText("ul. Kievskaya, 10")
        hideKeyboard(app)
        submit.tap()
        // Безопасная сделка: после создания открывается состав смены с карточкой оплаты.
        let pay = app.buttons["roster.pay"]
        XCTAssertTrue(pay.waitForExistence(timeout: 10))
        snapshot("24-shift-funding")
        let paid = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: pay)
        pay.tap()
        wait(for: [paid], timeout: 10)
        sleep(1)
        snapshot("25-shift-funded")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(publish.waitForExistence(timeout: 10))

        app.tabBars.buttons["Кошелёк"].tap()
        XCTAssertTrue(element(app, "wallet.balance").waitForExistence(timeout: 10))
        sleep(1)
        snapshot("26-wallet-employer")
    }

    func testRegistration() {
        let app = launch(["-SmenaDemo", "new"])
        let submit = app.buttons["registration.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 15))
        snapshot("30-registration")
        submit.tap()
        XCTAssertTrue(element(app, "registration.error").waitForExistence(timeout: 5)
                      || app.staticTexts["Нужно согласие на обработку персональных данных."].exists)
        snapshot("31-registration-errors")

        let name = app.textFields["registration.fullName"]
        name.tap()
        name.typeText("Ivan Petrov")
        let phone = app.textFields["registration.phone"]
        phone.tap()
        phone.typeText("+79781234567")
        let inn = app.textFields["registration.inn"]
        inn.tap()
        inn.typeText("910212345600")
        hideKeyboard(app)
        let consent = app.switches["registration.consent"]
        if !consent.isHittable { app.swipeUp() }
        // Переключатель справа в строке: нажимаем именно по нему, а не по подписи.
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        snapshot("32-registration-filled")
        submit.tap()
        XCTAssertTrue(app.tabBars.buttons["Смены"].waitForExistence(timeout: 15))
        snapshot("33-registered")
    }

    func testDocuments() {
        // Оферта ещё не принята: лист появляется сам после входа.
        let app = launch(["-SmenaDemo", "worker", "-SmenaOfferPending"])
        let later = app.buttons["offer.later"]
        XCTAssertTrue(later.waitForExistence(timeout: 15))
        sleep(1)
        snapshot("50-offer-sheet")
        later.tap()

        app.tabBars.buttons["Профиль"].tap()
        let accept = app.buttons["profile.acceptOffer"]
        XCTAssertTrue(accept.waitForExistence(timeout: 10))
        if !accept.isHittable { app.swipeUp() }
        snapshot("51-profile-offer")
        accept.tap()
        let confirm = app.buttons["offer.accept"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        let documents = app.buttons["profile.documents"]
        XCTAssertTrue(documents.waitForExistence(timeout: 10))
        if !documents.isHittable { app.swipeUp() }
        sleep(1)
        snapshot("52-profile-documents")
        documents.tap()

        XCTAssertTrue(app.navigationBars["Документы"].waitForExistence(timeout: 10))
        let rows = app.buttons.matching(identifier: "documents.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("53-documents")
        let toSign = rows.matching(NSPredicate(format: "label CONTAINS[c] %@", "Подпишите")).firstMatch
        (toSign.exists ? toSign : rows.firstMatch).tap()
        XCTAssertTrue(app.buttons["document.pdf"].waitForExistence(timeout: 10))
        sleep(1)
        snapshot("54-document-sheet")
        let sign = app.buttons["document.sign"]
        if sign.exists {
            sign.tap()
            let signed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: sign)
            wait(for: [signed], timeout: 10)
            sleep(1)
            snapshot("55-document-signed")
        }
        app.buttons["Закрыть"].tap()
        app.buttons["documents.filter.act"].tap()
        sleep(1)
        snapshot("56-documents-acts")
    }

    private func scrollTo(_ app: XCUIApplication, _ target: XCUIElement) {
        for _ in 0..<6 where !(target.exists && target.isHittable) { app.swipeUp() }
    }

    func testSupport() {
        let app = launch(["-SmenaDemo", "worker"])
        XCTAssertTrue(app.tabBars.buttons["Профиль"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Профиль"].tap()
        let support = app.buttons["profile.support"]
        XCTAssertTrue(support.waitForExistence(timeout: 10))
        scrollTo(app, support)
        sleep(1)
        snapshot("60-profile-support")
        support.tap()

        XCTAssertTrue(app.navigationBars["Поддержка"].waitForExistence(timeout: 10))
        let rows = app.buttons.matching(identifier: "support.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("61-support-list")
        rows.firstMatch.tap()
        let composer = element(app, "support.composer")
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("62-support-ticket")
        composer.tap()
        composer.typeText("Спасибо, деньги пришли!")
        app.buttons["support.send"].tap()
        let sent = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Спасибо, деньги пришли!")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("63-support-replied")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let create = app.buttons["support.new"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()
        let topic = app.buttons["support.topic.documents"]
        XCTAssertTrue(topic.waitForExistence(timeout: 10))
        topic.tap()
        let message = element(app, "support.message.field")
        message.tap()
        message.typeText("Не открывается акт в PDF по смене в субботу")
        sleep(1)
        snapshot("64-support-new")
        let submit = app.buttons["support.submit"]
        scrollTo(app, submit)
        submit.tap()
        XCTAssertTrue(app.navigationBars["Обращение № 3"].waitForExistence(timeout: 10))
        sleep(1)
        snapshot("65-support-created")

        if app.tabBars.buttons["Админ"].exists {
            app.tabBars.buttons["Админ"].tap()
            let open = app.buttons["admin.support"]
            XCTAssertTrue(open.waitForExistence(timeout: 10))
            open.tap()
            XCTAssertTrue(app.navigationBars["Обращения"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons.matching(identifier: "support.row").firstMatch.waitForExistence(timeout: 10))
            sleep(1)
            snapshot("66-admin-support")
            app.buttons["support.filter.all"].tap()
            sleep(1)
            snapshot("67-admin-support-all")
        }
    }

    func testDarkModeAndLargeText() {
        let app = launch(["-SmenaDemo", "worker", "-SmenaDark",
                          "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        let card = app.buttons["feed.shift"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        snapshot("40-feed-dark-large")
        card.tap()
        XCTAssertTrue(app.navigationBars["Смена"].waitForExistence(timeout: 10))
        sleep(1)
        snapshot("41-detail-dark-large")
        app.navigationBars["Смена"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.tabBars.buttons["Кошелёк"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Кошелёк"].tap()
        sleep(1)
        snapshot("42-wallet-dark-large")
    }
}
