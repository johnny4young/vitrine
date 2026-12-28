import AppKit
import Testing
import VitrineDomain

@testable import VitrineRendering

/// Ordinary code in every shipped language must keep its colors when the bundle is updated.
@MainActor
@Suite("Highlight colors")
struct HighlightColorTests {
    /// The classes behind the letters under each sample; a dot is the plain text color.
    private static let legend: KeyValuePairs = [
        "k": "keyword", "t": "type", "b": "built_in", "s": "string", "n": "number",
        "c": "comment", "f": "title", "a": "attr", "m": "meta", "y": "symbol", "l": "literal",
        "v": "variable", "g": "tag", "e": "name", "i": "attribute", "x": "selector-class",
        "d": "deletion", "p": "params", "z": "selector-pseudo", "o": "operator",
        "P": "property", "w": "link", "E": "emphasis", "S": "strong", "C": "code",
        "I": "selector-id", "R": "selector-tag", "j": "subst", "Q": "punctuation",
        "F": "function", "K": "function keyword", "G": "function title", "D": "class",
        "N": "class title",
    ]

    /// On an intended change, check the colors in a render, then copy the actual row here.
    private static let samples = #"""
        swift      let kind: Theme.Kind = Theme.Kind.dark; items.prefix(3).max(); print(x)
                   kkk ..... ttttt.tttt o ttttt.tttt...... .............n........ bbbbb...
        swift      static func load(from url: URL) throws -> [Item] { return try decode(url) }
                   kkkkkk kkkk .....pppp ppp. ttt. kkkkkk .. .tttt. . kkkkkk kkk ........... .
        python     home = os.environ["HOME"]; self.items[0] = sys.argv[1:]; len(self.name)
                   .... . ...........ssssss.. ...........n. . .........n... bbb...........
        python     def f(self, n: int = 1) -> str: return f"{n} a"  # note
                   kkk ..ppppp pp bbb p n. .. bbb. kkkkkk ssjjj ss  c cccc
        javascript const App = async ({ a }) => { await fetch(`/api/${a}`); return null; };
                   kkkkk ... . kkkkk .p p p. .. . kkkkk ......ssssssjjjjs.. kkkkkk llll. ..
        typescript class Repo<T> implements IRepo { private items: Map<string, T> = new Map(); }
                   kkkkk ....... kkkkkkkkkk ..... . kkkkkkk aaaaa. ....bbbbbb. .. . kkk ...... .
        typescript function pick<T extends { id: string; n?: 1; get(k: B): void /* c */ }>() {}
                   kkkkkkkk ...... kkkkkkk . aa. bbbbbb. a.. n. ....a. ... bbbb cc c cc .... ..
        typescript const a = () => <div><Script src="/a.js" /><p className="b">text</p></div>;
                   kkkkk . . .. .. geeeggeeeeee aaagsssssss ggge aaaaaaaaagsssg....ggegggeeeg.
        typescript const a = <p><style a={{ b: 'ul > li {' }} /><b id="c">{n + 1}</b></p>;
                   kkkkk . . geggeeeee agss aa gaa g .. .. .. ..ge aagsssg.. . ..ggegggeg.
        javascript const a = <p><script a={{ b: `if (a > 1) {` }} /><b id="c">{n + 1}</b></p>;
                   kkkkk . . geggeeeeee agss aa gaa ga g .. .. .. ..ge aagsssg.. . ..ggegggeg.
        go         func main() { x := make([]string, 0, 10); return nil, fmt.Errorf("x") }
                   KKKK GGGGpp . . .. bbbb...tttttt. n. nn.. kkkkkk lll. ...........sss. .
        rust       pub fn add(a: &str, b: i32) -> Option<u8> { let mut x = 1; Some("a") }
                   kkk kk ...... .ttt. .. ttt. QQ tttttt.tt. . kkk kkk v . n. .....sss. .
        ruby       def show(a) @user = User.find(id: 3); puts "Hi #{a}" unless nil end
                   kkk .....p. vvvvv . ..........yyy n.. .... sss jjjjs kkkkkk lll kkk
        ruby       x = a || :b; c.each { |d| d }; e.map do |g, h| "s" end; Net::HTTP.get(a)
                   . . . .. yy. ...... . .p. . .. ..... kk .pp p. sss kkk. ...yyyyyy.......
        java       private Foo(int x) { this.x = x; } public void run() { int n = 1; }
                   kkkkkkk ...pttt pp . bbbb.. . .. . kkkkkk kkkk ...pp . ttt v o n. .
        java       Map<? extends Key, V> map = new HashMap<>(); String s = "a"; return null;
                   ..... kkkkkkk .... .. ... . kkk ............ tttttt v o sss. kkkkkk llll.
        kotlin     private val name: String = "a"; fun run(x: Int): Int = if (x > 1) 2 else 3
                   kkkkkkk kkk ..... ...... . sss. KKK GGGppp tttp. bbb . kk .. . n. n kkkk n
        c          static const char *name = "a"; int main(void) { printf("%d", 1); return 0; }
                   tttttt ttttt tttt ..... . sss. ttt ....pttttp . bbbbbb.ssss. n.. kkkkkk n. .
        cpp        std::string s = "hi"; for (const auto& x : v) { if (x > 1) return true; }
                   ........... . . ssss. kkk .ttttt kkkk. . . .. . kk .. . n. kkkkkk llll. .
        cpp        struct H { bool operator()(const A& a, int b) const { return a < b; } };
                   kkkkkk . . tttt GGGGGGGGpppttttt pp pp ttt pp ttttt . kkkkkk . . .. . ..
        csharp     public async Task RunAsync(int id) { var s = $"Hi {id}"; return null; }
                   KKKKKK KKKKK FFFF GGGGGGGGFbbb ppF . kkk . . ssss jjjjs. kkkkkk llll. .
        csharp     public Task<T?> GetAsync<T>(string key) { return Find<List<T>>(key); }
                   KKKKKK GGGGFGFF GGGGGGGGFGFFbbbbbb pppF . kkkkkk ................... .
        objectivec NSString *name = @"a"; if (self = [super init]) { return YES; }
                   bbbbbbbb ..... . ssss. kk .kkkk . ...... ...... . kkkkkk lll. .
        scala      case class User(name: String, age: Int = 0) extends Base { val x = 1 }
                   kkkk kkkkk NNNNDppppp ttttttp pppp ttt p pD kkkkkkk NNNN . kkk . . n .
        dart       final List<String> xs = []; Map<String, dynamic> m; print("hi"); super();
                   kkkkk bbbb.bbbbbb. .. . ... bbb.bbbbbb. bbbbbbb. .. bbbbb.ssss.. kkkkk...
        dart       const Counter({super.key, required this.name}); @override void go() {}
                   kkkkk .........kkkkk..... kkkkkkkk kkkk........ mmmmmmmmm kkkk .... ..
        elixir     def add(a, b) when is_integer(a), do: IO.puts("Hi #{a}") # note
                   KKK GGG... .. kkkk .............. yyy ........sss jjjjs. c cccc
        haskell    main = do { let { xs = [1, 2] }; putStrLn "hi" } -- note
                   ffff . kk . kkk . .. . .n. n. .. ........ ssss . cc cccc
        lua        local function go(name) if name == nil then return "bad", 1 end end -- note
                   kkkkk KKKKKKKK GGpppppp kk .... .. lll kkkk kkkkkk sssss. n kkk kkk cc cccc
        r          f <- function(x, n = 10) { if (is.null(x)) return(NULL) else "a" } # note
                   . oo kkkkkkkkQ.Q . o nnQ Q kk QbbbbbbbQ.QQ bbbbbbQllllQ kkkk sss Q c cccc
        perl       sub greet { my $name = shift; print "Hi $name"; return 1; } # note
                   KKK GGGGG . kk vvvvv . kkkkk. kkkkk sss vvvvvs. kkkkkk n. . c cccc
        php        public static function find(int $id): ?User { return self::first('id', 1); }
                   kkkkkk bbbbbb KKKKKKKK GGGGFKKK vvvFF FGGGG . kkkkkk bbbb........ssss. n.. .
        xml        <a class="b" href="https://x.com">Link &amp; more</a><!-- note -->
                   ge aaaaagsss aaaagsssssssssssssssg.... yyyyy ....ggegcccc cccc ccc
        xml        <style>p { margin: 0 }</style><script>let a = "<br />";</script><p id="a">b</p>
                   geeeeegR . iiiiii. n .ggeeeeeggeeeeeegkkk . . ssss sss.ggeeeeeegge aagsssg.ggeg
        xml        <style name="A"><item name="b">true</item></style>
                   geeeee aaaagsssggeeee aaaagsssg....ggeeeegggeeeeeg
        css        .btn:hover > a, #id { color: var(--main); margin: 0 auto; font: 12px "Arial"; }
                   xxxxzzzzzz . R. III . iiiii. bbb......... iiiiii. n ..... iiii. nnnn sssssss. .
        scss       @mixin flex($dir: row) { display: flex; &:hover { width: 10px; } } // note
                   kkkkkk .....vvvv. .... . iiiiiii. ..... .zzzzzz . iiiii. nnnn. . . cc cccc
        json       { "name": "x", "n": 1.5, "ok": true, "none": null }
                   Q aaaaaaQ sssQ aaaQ nnnQ aaaaQ kkkkQ aaaaaaQ kkkk Q
        yaml       name: "CI" # note
                   aaaaa ssss c cccc
        ini        title = "TOML" # note
                   aaaaa . ssssss c cccc
        bash       if [ "$x" = 1 ]; then echo "Hi ${name}"; export A=1; fi # note
                   kk . svvs . . .. kkkk bbbb sss vvvvvvvs. bbbbbb .... kk c cccc
        sql        SELECT id, COUNT(*) FROM users WHERE name = 'a' AND age > 18; -- note
                   kkkkkk ... bbbbb.o. kkkk ..... kkkkk .... o sss kkk ... o nn. cc cccc
        graphql    query Get($id: ID!) { user(id: $id) { name @include(if: true) } } # note
                   kkkkk ...Qvvv. ..QQ Q ....QyyQ vvv. Q .... mmmmmmmmQyyQ llllQ Q Q c cccc
        dockerfile FROM node:20 AS build
                   kkkk .....nn .. .....
        diff       -old line
                   dddd dddd
        markdown   Some *italic*, **bold**, `code` and [link](https://x.com)
                   .... EEEEEEEE. SSSSSSSS. CCCCCC ... .ssss..wwwwwwwwwwwww.
        """#

    private let themes = (HighlightJSEngine.stylesheetNames() ?? []).sorted()
        .compactMap { HighlightJSEngine.stylesheet(named: $0) }
        .map { BuiltInStylesheet(css: $0) }

    @Test func ordinaryCodeKeepsItsColors() throws {
        let engine = try #require(HighlightJSEngine())
        #expect(themes.count == 13)
        var letters = [colors("x")[0]: Character(".")]
        for (letter, classes) in Self.legend {
            let open = classes.split(separator: " ").map { "<span class=\"hljs-\($0)\">" }
            let html = open.joined() + "x" + String(repeating: "</span>", count: open.count)
            let color = colors(html)[0]
            letters[color] = letters[color] ?? Character(letter)
        }

        let lines = Self.samples.split(separator: "\n")
        var covered: Set<String> = []
        for index in stride(from: 0, to: lines.count, by: 2) {
            let language = String(lines[index].prefix { $0 != " " })
            let code = String(lines[index].dropFirst(11))
            covered.insert(language)
            let html = try #require(engine.html(for: code, languageName: language))
            let actual = String(
                zip(code, colors(html)).map { $0 == " " ? " " : letters[$1] ?? "?" })
            #expect(actual == lines[index + 1].dropFirst(11), "\(language): \(code)")
        }
        let shipped = Language.allCases.filter { $0 != .terminal && $0 != .plaintext }
        #expect(covered == Set(shipped.map(\.hljsName)))
    }

    /// The color of each character in every built-in theme.
    private func colors(_ html: String) -> [[NSColor?]] {
        let texts = themes.map {
            $0.attributedString(
                html: html, font: .monospacedSystemFont(ofSize: 13, weight: .regular))
        }
        return (0..<(texts.first?.length ?? 0)).map { index in
            texts.map {
                $0.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
            }
        }
    }
}
