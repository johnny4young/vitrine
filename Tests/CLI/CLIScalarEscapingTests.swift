import Foundation
import Testing

@testable import VitrineCLICore

@Suite("CLI checks around joining scalars")
struct CLIScalarEscapingTests {
    nonisolated static let marks = ["\u{0301}", "\u{FE0F}"]

    @Test(arguments: marks)
    func runHeaderMasksAValueThatStartsWithAJoiningScalar(mark: String) {
        let value = "\(mark)abc123"
        for arguments in [
            ["x", "--token=\(value)"], ["x", "https://h/?token=\(value)"],
            ["x", "-H", "Authorization:\(value)"], ["x", "-u", "me:\(value)"],
            ["x", "-p\(value)"],
        ] {
            #expect(
                Data(CLIRunHeader.command(arguments).utf8).range(of: Data("abc123".utf8)) == nil)
        }
    }

    @Test(arguments: marks)
    func stagedFileNameKeepsNoSeparator(mark: String) {
        let name = CLIMCPCommand.sanitizedFilename("../\(mark)x")
        #expect(name?.utf8.contains(UInt8(ascii: "/")) == false)
    }
}
