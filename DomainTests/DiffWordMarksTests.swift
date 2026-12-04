import Foundation
import Testing

@testable import VitrineDomain

@Suite("Diff word marks")
struct DiffWordMarksTests {
    private func marks(
        _ source: String, redacting: [ClosedRange<Int>] = []
    ) -> [Int: [Range<Int>]] {
        let lines = source.components(separatedBy: "\n")
        return DiffDocument(source: source).wordMarks(lines: lines, redacting: redacting)
    }

    private func marked(_ line: String, _ spans: [Range<Int>]?) -> [String] {
        let characters = Array(line)
        return (spans ?? []).map { String(characters[$0]) }
    }

    @Test func aReplacedLineMarksOnlyTheWordsThatChanged() {
        let source = """
            @@ -1,3 +1,3 @@
             context
            -let second = "the old value"
            +let second = "the new value"
             more
            """
        let result = marks(source)
        #expect(marked("-let second = \"the old value\"", result[3]) == ["old"])
        #expect(marked("+let second = \"the new value\"", result[4]) == ["new"])
        #expect(result.keys.sorted() == [3, 4])
    }

    @Test func neighbouringChangesJoinAcrossWhitespace() {
        let source = "@@ -1 +1 @@\n-let a = value(1)\n+var b = value(1)"
        let result = marks(source)
        #expect(marked("-let a = value(1)", result[2]) == ["let a"])
        #expect(marked("+var b = value(1)", result[3]) == ["var b"])
    }

    @Test func aBlockPairsItsLinesInOrder() {
        let source = """
            @@ -1,2 +1,2 @@
            -first line one
            -second line two
            +first line 1
            +second line 2
            """
        let result = marks(source)
        #expect(marked("-first line one", result[2]) == ["one"])
        #expect(marked("-second line two", result[3]) == ["two"])
        #expect(marked("+first line 1", result[4]) == ["1"])
        #expect(marked("+second line 2", result[5]) == ["2"])
    }

    @Test func anUnbalancedBlockPairsEachLineWithItsMostSimilarPartner() {
        let removed = "-    return \"Hello, \" + name"
        let inserted = "+    let trimmed = name.trimmingCharacters(in: .whitespaces)"
        let returned = "+    return \"Hello, \\(trimmed)!\""
        let source = """
            @@ -1,3 +1,4 @@
             func greet(_ name: String) -> String {
            \(removed)
            \(inserted)
            \(returned)
             }
            """
        let result = marks(source)
        #expect(result.keys.sorted() == [3, 5])
        #expect(marked(removed, result[3]) == ["+ name"])
        #expect(marked(returned, result[5]) == ["\\(trimmed)!"])
    }

    @Test func theLongerSideCanBeTheRemovedOne() {
        let source = """
            @@ -1,2 +1 @@
            -let unused = compute()
            -let total = price * count
            +let total = price * amount
            """
        let result = marks(source)
        #expect(result.keys.sorted() == [3, 4])
        #expect(marked("-let total = price * count", result[3]) == ["count"])
        #expect(marked("+let total = price * amount", result[4]) == ["amount"])
    }

    @Test func pairsKeepTheirOrderAndLeaveRoomForLaterLines() {
        // The first removed line resembles the last added line best, but taking it would leave
        // the second removed line nothing to pair with.
        let source = """
            @@ -1,2 +1,3 @@
            -value alpha one
            -value beta two
            +value alpha 1
            +value beta 2
            +value alpha one!
            """
        let result = marks(source)
        #expect(marked("+value alpha 1", result[4]) == ["1"])
        #expect(marked("+value beta 2", result[5]) == ["2"])
        #expect(result[6] == nil)

        let crossing = marks("@@ -1,2 +1,3 @@\n-beta b\n-alpha a\n+alpha x\n+beta y\n+gamma z")
        #expect(crossing.keys.sorted() == [2, 5])
    }

    @Test func aLaterLineKeepsThePartnerItResemblesMost() {
        // Taking the closest partner for the first line would leave the second, a near copy of
        // that partner, with nothing.
        let source = """
            @@ -1,2 +1,3 @@
            -total = price * count
            -total = price * amount + tax
            +let unused = 1
            +total = price * amount + tax + fee
            +log(total)
            """
        let result = marks(source)
        // The removed line survives whole inside its partner, so only the addition is marked.
        #expect(result.keys.sorted() == [5])
        #expect(marked("+total = price * amount + tax + fee", result[5]) == ["+ fee"])
    }

    @Test func aHugeUnbalancedBlockNarrowsItsSearch() {
        // Each removed line's partner sits `lead` lines down, so only the search finds it.
        func shifted(_ count: Int, lead: Int) -> [Int: [Range<Int>]] {
            let removed = (0..<count).map { "-k\($0) one two" }
            let added =
                Array(repeating: "+zzz", count: lead) + (0..<count).map { "+k\($0) one three" }
                + Array(repeating: "+zzz", count: count - lead)
            let header = "@@ -1,\(count) +1,\(2 * count) @@"
            return marks(([header] + removed + added).joined(separator: "\n"))
        }
        #expect(shifted(10, lead: 10).count == 20)
        // 100 lines leave a band of 4,096 / 100 - 1 = 39 skips.
        #expect(shifted(100, lead: 39).count == 200)
        #expect(shifted(100, lead: 40).isEmpty)
    }

    @Test func weighingCandidatesLeavesTheBudgetForLaterBlocks() {
        // Long, alike lines make each candidate cost thousands of cells.
        let words = (0..<60).map { "w\($0)" }.joined(separator: " ")
        let removed = (0..<40).map { "-\(words) old\($0)" }
        let added = (0..<80).map { "+\(words) new\($0)" }
        let lopsided = ["@@ -1,40 +1,80 @@"] + removed + added
        let tail = ["@@ -60 +100 @@", "-\(words) before", "+\(words) after"]
        let result = marks((lopsided + tail).joined(separator: "\n"))
        #expect(marked(tail[2], result[lopsided.count + tail.count]) == ["after"])
    }

    @Test func theSimilarityCeilingBoundsEveryPair() {
        let pairs = [
            ("-    return \"Hello, \" + name", "+    return \"Hello, \\(trimmed)!\""),
            ("-value a", "+value b"), ("-let x = a + b", "+let x = a"),
            ("-        let value = 1", "+  let value = 1"), ("-  x", "+        x y"),
        ]
        for (old, new) in pairs {
            var budget = DiffWordMarks.cellBudget
            let similarity = DiffWordMarks.changedSpans(old, new, budget: &budget)?.similarity
            #expect(similarity ?? 0 <= DiffWordMarks.similarityCeiling(old, new))
        }
        #expect(DiffWordMarks.similarityCeiling("-a", "+abcdefgh") < 0.5)
    }

    @Test func aReindentedLineKeepsItsCopyInAnUnbalancedBlock() {
        let source = "@@ -1 +1,2 @@\n-    let value = 1\n+  let value = 1\n+  let value = 2"
        #expect(marks(source).isEmpty)
    }

    @Test func aRedactedCandidateIsSkippedInAnUnbalancedBlock() {
        let source = "@@ -1 +1,2 @@\n-name = \"old\"\n+name = \"new\"\n+name = \"newer\""
        #expect(marks(source).keys.sorted() == [2, 3])
        #expect(marks(source, redacting: [3...3]).keys.sorted() == [2, 4])
        #expect(marks(source, redacting: [2...2]).isEmpty)
    }

    @Test func spansDropTheWhitespaceAtTheirEdgesUnlessThatIsTheEdit() {
        let result = marks("@@ -1 +1 @@\n-let x = a + b\n+let x = a")
        #expect(marked("-let x = a + b", result[2]) == ["+ b"])
        let spacing = marks("@@ -1 +1 @@\n-let a  = 1\n+let a = 1")
        #expect(marked("-let a  = 1", spacing[2]) == ["  "])
        #expect(marked("+let a = 1", spacing[3]) == [" "])
    }

    @Test func unlikeLinesAndLopsidedBlocksStayUnmarked() {
        #expect(marks("@@ -1 +1 @@\n-return total\n+print(\"hello world\")").isEmpty)
        #expect(marks("@@ -1 +1,3 @@\n-value a\n+value b\n+value c\n+value d").isEmpty)
        #expect(marks("@@ -1 +1,2 @@\n-value a\n+value b\n+value c").keys.sorted() == [2, 3])
        #expect(marks("@@ -1 +1 @@\n-same text\n+same text").isEmpty)
        #expect(marks("@@ -0,0 +1 @@\n+only added").isEmpty)
    }

    @Test func contextOrAnAdditionFirstBreaksTheBlock() {
        #expect(marks("@@ -1,2 +1,2 @@\n-value a\n context\n+value b").isEmpty)
        #expect(marks("@@ -1 +1 @@\n+value b\n-value a").isEmpty)
    }

    @Test func aNoNewlineNoteDoesNotBreakThePair() {
        let source = "@@ -1 +1 @@\n-value a\n\\ No newline at end of file\n+value b"
        #expect(marks(source).keys.sorted() == [2, 4])
    }

    @Test func combinedDiffsAreLeftUnmarked() {
        #expect(marks("@@@ -1 -1 +1 @@@\n- value a\n+ value b").isEmpty)
    }

    @Test func aRedactedLineHidesItsMarksAndItsPartners() {
        let source = """
            @@ -1,2 +1,2 @@
            -token = "abc123"
            -name = "old"
            +token = "xyz789"
            +name = "new"
            """
        #expect(marks(source).keys.sorted() == [2, 3, 4, 5])
        #expect(marks(source, redacting: [2...2]).keys.sorted() == [3, 5])
        #expect(marks(source, redacting: [4...4]).keys.sorted() == [3, 5])
    }

    @Test func longLinesAndAnExhaustedBudgetStayUnmarked() {
        let long = Array(repeating: "word", count: 200).joined(separator: " ")
        #expect(marks("@@ -1 +1 @@\n-\(long) a\n+\(long) b").isEmpty)

        var budget = 10
        #expect(DiffWordMarks.changedSpans("-value a", "+value b", budget: &budget) == nil)
        #expect(budget == 10)
        budget = DiffWordMarks.cellBudget
        #expect(DiffWordMarks.changedSpans("-value a", "+value b", budget: &budget) != nil)
        #expect(budget == DiffWordMarks.cellBudget - 16)
    }

    @Test func aHugeLineIsRejectedBeforeItIsTokenized() {
        let huge = String(repeating: "a,", count: 1_000_000)
        var budget = DiffWordMarks.cellBudget
        #expect(DiffWordMarks.changedSpans("-\(huge)x", "+\(huge)y", budget: &budget) == nil)
        #expect(budget == DiffWordMarks.cellBudget)
        #expect(marks("@@ -1 +1 @@\n-\(huge)x\n+\(huge)y").isEmpty)

        let many = Array(repeating: "a", count: DiffWordMarks.tokenLimit).joined(separator: ",")
        #expect(DiffWordMarks.tokens(Array(many)[...]) == nil)
    }

    @Test func eachCJKCharacterIsItsOwnToken() {
        let result = marks("@@ -1 +1 @@\n-这是一个测试\n+这是一个实验")
        #expect(marked("-这是一个测试", result[2]) == ["测试"])
        #expect(marked("+这是一个实验", result[3]) == ["实验"])
        #expect(DiffWordMarks.tokens(Array("かなハングル한글")[...])?.count == 8)
    }

    @Test func sharedIndentationDoesNotMakeLinesAlike() {
        let indent = String(repeating: " ", count: 8)
        #expect(marks("@@ -1 +1 @@\n-\(indent)foo(alpha)\n+\(indent)bar(beta)").isEmpty)
        let related = marks("@@ -1 +1 @@\n-\(indent)let value = 1\n+\(indent)let value = 2")
        #expect(marked("+\(indent)let value = 2", related[3]) == ["2"])
        #expect(marks("@@ -1 +1 @@\n-\(indent)\n+  ").isEmpty)
    }

    @Test func mismatchedLinesProduceNoMarks() {
        let document = DiffDocument(source: "@@ -1 +1 @@\n-value a\n+value b")
        #expect(document.wordMarks(lines: ["-value a"]).isEmpty)
    }

    @Test func tokensSplitWordsSpacesAndSymbols() {
        let characters = Array("ab_1  (x)")
        #expect(DiffWordMarks.tokens(characters[...]) == [0..<4, 4..<6, 6..<7, 7..<8, 8..<9])
    }
}
