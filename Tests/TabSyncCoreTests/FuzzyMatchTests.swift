import Testing
@testable import TabSyncCore

/// The one matcher the Command Bar and `tabs find` share.
struct FuzzyMatchTests {
    @Test func everyWordMustMatch() {
        #expect(FuzzyMatch.match(["git", "pull"], title: "Pull request", detail: "github.com/x/pull/1") != nil)
        #expect(FuzzyMatch.match(["git", "nothing"], title: "Pull request", detail: "github.com/x") == nil)
        #expect(FuzzyMatch.match([], title: "Anything") == nil)
    }

    @Test func aWordStartBeatsTheMiddleOfAWord() {
        let start = FuzzyMatch.match(["docs"], title: "Docs home")!.score
        let later = FuzzyMatch.match(["docs"], title: "The docs")!.score
        let inside = FuzzyMatch.match(["docs"], title: "Redocs")!.score
        #expect(start > later && later > inside)
    }

    @Test func aCapitalAfterASmallLetterStartsAWord() {
        let hit = FuzzyMatch.match(["link"], title: "betterLink")!
        #expect(hit.positions == [6, 7, 8, 9])
        #expect(hit.score > FuzzyMatch.match(["link"], title: "betterlink")!.score)
    }

    @Test func lettersInOrderOnlyWhenClose() {
        #expect(FuzzyMatch.match(["bkm"], title: "Bookmark Manager")?.positions == [0, 3, 4])
        // b … k … m spread over a long title is no match.
        #expect(FuzzyMatch.match(["bkm"], title: "Bring the kids to the museum") == nil)
        // Letters in order never match the detail or the keywords.
        #expect(FuzzyMatch.match(["bkm"], title: "x", detail: "bookmark manager") == nil)
    }

    @Test func positionsCountCharactersNotBytes() {
        #expect(FuzzyMatch.match(["café"], title: "🙂 Café menu")?.positions == [2, 3, 4, 5])
    }
}
