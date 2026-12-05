import Foundation
import Testing
import VitrineDomain

/// Email addresses, IP addresses and card numbers. Fixtures are assembled at runtime so
/// no address or card-shaped literal sits in the source.
struct PersonalDataScannerTests {
    private func kinds(_ text: String) -> Set<String> {
        Set(SecretScanner.scan(text, includingPersonalData: true).map(\.kind))
    }

    private let at = "@"

    @Test func onlyScansThatAskReportPersonalData() {
        let line = "let to = \"ana\(at)studio.dev\" // 10.0.12.7"
        #expect(SecretScanner.scan(line).isEmpty)
        #expect(SecretScanner.secretLines(in: line).isEmpty)
        #expect(SecretScanner.secretLines(in: line, includingPersonalData: true) == [1])
        #expect(kinds(line) == ["email-address", "ip-address"])
        #expect(SecretScanner.personalDataKinds == ["email-address", "ip-address", "card-number"])
    }

    @Test(arguments: [
        "ana", "first.last+tag", "obrien", "x_1",
    ])
    func findsEmailAddresses(_ local: String) {
        #expect(kinds("contact: \(local)\("@")mail.studio.co.uk") == ["email-address"])
    }

    @Test func findsAnAddressAtASingleLetterDomain() {
        #expect(kinds("dm: ana\(at)x.com") == ["email-address"])
    }

    @Test(arguments: [
        "user\("@")example.com", "user\("@")docs.example.org", "user\("@")host.test",
        "user\("@")box.localhost", "icon\("@")2x.png", "image\("@")3x.jpg",
        "git\("@")github.com:owner/repo.git", "@MainActor func run()", "@objc dynamic var",
        "npm i \("@")scope/package\("@")1.2.3",
    ])
    func skipsDocumentationAddressesAndLookalikes(_ text: String) {
        #expect(!kinds(text).contains("email-address"))
    }

    @Test(arguments: [
        "host = 10.0.12.7", "ping 192.168.1.20", "(203.0.114.9)", "addr: 8.8.8.8:53",
        "fe80::1ff:fe23:4567:890a", "2606:4700:4700::1111", "[2a00:1450:4001:82a::200e]:443",
    ])
    func findsIPAddresses(_ text: String) {
        #expect(kinds(text) == ["ip-address"])
    }

    @Test(arguments: [
        "127.0.0.1", "0.0.0.0", "255.255.255.255", "192.0.2.10", "198.51.100.7", "203.0.113.5",
        "::1", "::", "2001:db8::1", "version 1.2.3", "v10.0.0.1", "1.2.3.4.5", "256.1.1.1",
        "std::vector<int>", "a::b", "12:30:45", "aa:bb:cc:dd:ee:ff", "Self::new()",
        "netmask 255.255.255.0", "use abc::def;", "dead::beef", "chunk = data[1024::2]",
    ])
    func skipsReservedAddressesAndLookalikes(_ text: String) {
        #expect(!kinds(text).contains("ip-address"))
    }

    @Test(arguments: [
        "4242 4242 4242 4242", "4111-1111-1111-1111", "5555555555554444", "378282246310005",
        "6011111111111117", "3530111333300000", "2223003122003222",
        "4242 4242 4242 4242 12/27", "4242424242424242 123", "5555 5555 5555 4444 12/26 cvc 123",
    ])
    func findsCardNumbersWithAValidCheckDigit(_ number: String) {
        #expect(kinds("card = \"\(number)\"") == ["card-number"])
    }

    @Test(arguments: [
        "4242 4242 4242 4241", "1700000000000", "1234567890123456", "9999 9999 9999 9995",
        "let id = 42424242424242424242", "3.4242424242424242", "uuid4242424242424242",
    ])
    func skipsNumbersThatAreNotCards(_ text: String) {
        #expect(!kinds(text).contains("card-number"))
    }

    @Test func longLinesStayFast() {
        let digits = String(repeating: "1 2 ", count: 20_000)
        let dots = String(repeating: "a.", count: 20_000) + "\(at)"
        let colons = String(repeating: "f:", count: 20_000)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for line in [digits, dots, colons] { _ = kinds(line) }
        }
        #expect(elapsed < .seconds(2))
    }

    @Test func reportsTheLineOfEachFinding() {
        let text = ["let a = 1", "mail: ana\(at)studio.dev", "let b = 2", "4242 4242 4242 4242"]
            .joined(separator: "\n")
        #expect(
            SecretScanner.scan(text, includingPersonalData: true).map { "\($0.line) \($0.kind)" }
                == ["2 email-address", "4 card-number"])
    }
}
