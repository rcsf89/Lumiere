import Foundation
import Testing
@testable import LumiereCore

@Suite("R11 explicit identity privacy, not an action checksum")
struct R11LabelledIdentityRedactionTests {
    @Test(arguments: [
        ("CPF: ", "529.\n982.\n247-25"),
        ("O CPF dela é ", "529 982 247 25"),
        ("CPF: ", "52 998224725"),
        ("CPF nº: ", "529"),
        ("SSN: ", "123-\n45- 6789"),
        ("Social Security Number is ", "123 45 6789"),
        ("Número de seguro social: ", "123 45 6789"),
        ("NIF: ", "123 456 789"),
        ("Número de identificação fiscal é ", "123. 456. 789"),
        ("Número de identificación fiscal: ", "12345678Z"),
        ("NIF: ", "B12345678")
    ])
    func explicitDocumentValueAndFragmentsAreHidden(_ label: String, _ value: String) {
        let redactor = PrivacyRedactor()
        let input = label + value
        let actual = redactor.redactText(input + "; pedido 42.")
        #expect(actual.text == label + "<redacted:government-id>; pedido 42.")
        #expect(actual.report.categories == [.governmentID] && actual.report.replacements == 1)
        for count in 0...input.count {
            let prefix = String(input.prefix(count))
            let hasNumber = redactor.redactText(prefix).text.contains { $0.isNumber }
            #expect(!hasNumber)
        }
    }

    @Test(arguments: [
        "Valores de 123,45 euros e 42,15 euros.",
        "Reunião 12/28 às 10h.",
        "Pedido 123456.",
        "Versão 1.234.567.",
        "O CPF ficou para confirmar em 2024.",
        "NIF e SSN continuam por confirmar.",
        "As pontuações foram 529. 982. 247-25."
    ])
    func ordinaryTextRemainsUnchanged(_ text: String) {
        #expect(PrivacyRedactor().redactText(text).text == text)
    }

    @Test func multipleFieldsAndConfigurationRemainIndependent() {
        let redactor = PrivacyRedactor()
        let original = "CPF: 529 982 247 25; NIF: 123 456 789; pedido 42."
        let result = redactor.redactText(original)
        #expect(result.report.replacements == 2)
        #expect(result.text == "CPF: <redacted:government-id>; NIF: <redacted:government-id>; pedido 42.")
        var configuration = PrivacyRedactionConfiguration.default
        configuration.enabledCategories.remove(.governmentID)
        configuration.lockedCategories.remove(.governmentID)
        #expect(PrivacyRedactor(configuration: configuration).redactText(original).text == original)
        // The privacy recognizer does not decide which actions are allowed.
        #expect(PaymentAndIdentityData.containsCPF("52998224725"))
        #expect(!PaymentAndIdentityData.containsCPF("52998224724"))
    }
}
