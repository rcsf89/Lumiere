import Foundation
import Testing
@testable import LumiereCore

@Suite("Portuguese identifiers pre-egress redaction")
struct PortugueseRedactionTests {
    let redactor = PrivacyRedactor()

    @Test func validNIFRedactedChecksumGuardsFalsePositives() {
        #expect(redactor.redactText("contribuinte 123456789 fim").text
            == "contribuinte <redacted:government-id> fim")
        #expect(redactor.redactText("123 456 789").report.categories == [.governmentID])
        // Wrong check digit / invalid leading class / repeated digit survive.
        #expect(redactor.redactText("pedido 123456780").text == "pedido 123456780")
        #expect(redactor.redactText("ref 423456789").text == "ref 423456789")
        #expect(redactor.redactText("111111111").text == "111111111")
        // Part of a longer digit run is not a NIF.
        #expect(redactor.redactText("1234567890").text == "1234567890")
    }

    @Test func portugueseIBANMod97() {
        let spaced = redactor.redactText("IBAN PT50 0002 0123 1234 5678 9015 4 ok")
        #expect(spaced.text == "IBAN <redacted:iban> ok")
        #expect(spaced.report.categories == [.bankAccount])
        #expect(redactor.redactText("PT50000201231234567890154").text == "<redacted:iban>")
        #expect(redactor.redactText("PT50000201231234567890155").text
            == "PT50000201231234567890155")
    }

    @Test func mbWayLabelledMobileOnly() {
        #expect(redactor.redactText("MB WAY: 912 345 678").text == "MB WAY: <redacted:mb-way>")
        #expect(redactor.redactText("mbway +351961234567").text == "mbway <redacted:mb-way>")
        #expect(redactor.redactText("MB WAY +351 961 234 567").text == "MB WAY <redacted:mb-way>")
        #expect(redactor.redactText("mbway 00351961234567").text == "mbway <redacted:mb-way>")
        // Unlabelled mobile is phone policy (strict), untouched by default.
        #expect(redactor.redactText("liga 912345678").text == "liga 912345678")
        // Labelled non-mobile survives.
        #expect(redactor.redactText("MB WAY: 212345678").text == "MB WAY: 212345678")
    }

    @Test func citizenCardShapes() {
        #expect(redactor.redactText("CC 12345678 9 ZZ4").text == "CC <redacted:government-id>")
        #expect(redactor.redactText("doc 123456789ZZ4 fim").text
            == "doc <redacted:government-id> fim")
        #expect(redactor.redactText("cartão de cidadão: 12345678 9").text
            == "cartão de cidadão: <redacted:government-id>")
    }

    @Test func provenanceRules() {
        #expect(ContentProvenance.user.mayInstruct)
        #expect(ContentProvenance.system.mayInstruct)
        #expect(!ContentProvenance.screen.mayInstruct)
        #expect(!ContentProvenance.unknown.mayInstruct)
        let screen = ProvenanceTaggedText(text: "NIF 123456789", provenance: .screen)
        #expect(screen.preparedForEgress(using: redactor).text == "NIF <redacted:government-id>")
        let user = ProvenanceTaggedText(text: "o meu NIF é 123456789", provenance: .user)
        #expect(user.preparedForEgress(using: redactor).text == user.text)
    }
}
