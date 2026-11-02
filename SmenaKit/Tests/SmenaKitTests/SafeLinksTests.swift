import Foundation
import Testing
@testable import SmenaKit

@Suite("Ссылки с сервера")
struct SafeLinksTests {
    @Test(arguments: ["tg://resolve?domain=nasmenu_bot&start=login_abc", "https://t.me/nasmenu_bot?start=login_abc",
                      "https://t.me/smena_test_bot?start=login_1"])
    func telegramAccepted(_ raw: String) {
        #expect(SafeLinks.isTelegramLink(URL(string: raw)))
    }

    @Test(arguments: ["https://t.me.evil.ru/nasmenu_bot", "http://t.me/nasmenu_bot", "https://user@t.me/nasmenu_bot",
                      "tg://msg_url?url=https://evil.ru", "file:///etc/hosts", "sms:+79780000000", "https://t.me/"])
    func telegramRejected(_ raw: String) {
        #expect(!SafeLinks.isTelegramLink(URL(string: raw)))
    }

    @Test func nilIsRejected() {
        #expect(!SafeLinks.isTelegramLink(nil))
        #expect(!SafeLinks.isPaymentURL(nil))
    }

    @Test(arguments: ["https://yoomoney.ru/checkout/payments/v2/contract?orderId=1", "https://checkout.yookassa.ru/pay/1"])
    func paymentAccepted(_ raw: String) {
        #expect(SafeLinks.isPaymentURL(URL(string: raw)))
    }

    @Test(arguments: ["http://yoomoney.ru/checkout", "https://yoomoney.ru.evil.com/checkout", "https://evilyoomoney.ru/checkout",
                      "https://yoomoney.ru@evil.com/checkout", "file:///tmp/pay.html", "https://pay.example.test/checkout/1"])
    func paymentRejected(_ raw: String) {
        #expect(!SafeLinks.isPaymentURL(URL(string: raw)))
    }

    @Test func testProviderOnlyWhenAllowed() {
        let url = URL(string: "https://pay.example.test/checkout/1")
        #expect(SafeLinks.isPaymentURL(url, allowAnyHTTPSHost: true))
        #expect(!SafeLinks.isPaymentURL(URL(string: "http://pay.example.test/1"), allowAnyHTTPSHost: true))
    }
}
