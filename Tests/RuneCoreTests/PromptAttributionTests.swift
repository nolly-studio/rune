import Foundation
import Testing
@testable import RuneCore

@Suite("Prompt attribution")
struct PromptAttributionTests {
    @Test("Names, handles and a labelled repo link become separate credits")
    func namesHandlesAndRepo() {
        let sources = PromptAttribution.parse(
            "Jane Street · @eterecursion (https://x.com/eterecursion/status/21) · @injaneity (https://x.com/injaneity/status/22) · file: https://github.com/janestreet/agent_skills/tree/master/socratic-tutor"
        )
        #expect(sources.map(\.kind) == [.text, .x, .x, .github])
        #expect(sources.map(\.label) == ["Jane Street", "@eterecursion", "@injaneity", "janestreet/agent_skills"])
        #expect(sources[1].url?.absoluteString == "https://x.com/eterecursion/status/21")
        #expect(sources[3].detail == "socratic-tutor")
    }

    @Test("Bare domains link, and a trailing note stays with its credit")
    func bareDomainAndNote() {
        let sources = PromptAttribution.parse(
            "felixrieseberg.com/how-to-be-more-ambitious · @daniel_mac8 (https://x.com/daniel_mac8/status/9) (/be-ambitious skill version)"
        )
        #expect(sources[0].kind == .web)
        #expect(sources[0].url?.absoluteString == "https://felixrieseberg.com/how-to-be-more-ambitious")
        #expect(sources[0].label == "felixrieseberg.com")
        #expect(sources[0].detail == "How to be more ambitious")
        #expect(sources[1].label == "@daniel_mac8")
        #expect(sources[1].detail == "/be-ambitious skill version")
    }

    @Test("Plain text and file names are not turned into links")
    func plainText() {
        for text in ["Clipboard", "SKILL.md", "Node.js", "@someone"] {
            #expect(PromptAttribution.parse(text) == [PromptSource(kind: .text, label: text)])
        }
        #expect(PromptAttribution.parse("  ").isEmpty)
    }

    @Test("Markdown links, parenthesized URLs, several links and duplicates")
    func linkShapes() {
        #expect(PromptAttribution.parse("[My post](https://example.com/a-post)").first?.label == "My post")
        #expect(
            PromptAttribution.parse("https://en.wikipedia.org/wiki/Rune_(letter)").first?.url?.absoluteString
                == "https://en.wikipedia.org/wiki/Rune_(letter)"
        )
        let two = PromptAttribution.parse("Ann (https://a.com/x), Bob (https://b.com/y)")
        #expect(two.map(\.label) == ["Ann", "Bob"])
        #expect(PromptAttribution.parse("https://a.com · https://a.com").count == 1)
        #expect(PromptAttribution.parse("see https://a.com/page.").first?.url?.absoluteString == "https://a.com/page")
    }

    @Test("Only web schemes become links")
    func unsafeSchemes() {
        for text in ["javascript:alert(1)", "file:///etc/passwd", "[x](file:///etc/passwd)"] {
            #expect(PromptAttribution.parse(text).allSatisfy { $0.url == nil })
        }
    }

    @Test("Avatars come from people first, then the site, and never from odd or private addresses")
    func avatarCandidates() {
        func urls(_ raw: String) -> [String] {
            PromptAttribution.avatarURLs(for: PromptAttribution.parse(raw)).map(\.absoluteString)
        }
        #expect(urls("felixrieseberg.com/a-page · @emollick (https://x.com/emollick/status/1)") == [
            "https://unavatar.io/x/emollick?fallback=false",
            "https://felixrieseberg.com/apple-touch-icon.png",
            "https://felixrieseberg.com/favicon.ico"
        ])
        #expect(urls("https://github.com/janestreet/agent_skills") == ["https://github.com/janestreet.png?size=128"])
        for raw in [
            "https://x.com/i/status/1", "https://x.com/search?q=a", "https://github.com/orgs/a",
            "http://localhost:3000/a", "http://192.168.1.4/a", "http://nas.local/a", "http://[::1]/a", "Jane Street", ""
        ] {
            #expect(urls(raw).isEmpty, "\(raw)")
        }
        #expect(PromptAttribution.byline(for: PromptAttribution.parse("Jane Street · @a (https://x.com/a/status/1)")) == "@a")
        #expect(PromptAttribution.byline(for: PromptAttribution.parse("Clipboard")) == nil)
    }
}
