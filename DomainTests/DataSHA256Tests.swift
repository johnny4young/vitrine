import Foundation
import Testing
import VitrineDomain

@Suite("Data SHA-256 hex digest")
struct DataSHA256Tests {
    @Test func emptyDataMatchesStandardVector() {
        #expect(
            Data().sha256Hex
                == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test func utf8PayloadMatchesStandardVector() {
        #expect(
            Data("abc".utf8).sha256Hex
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
