// Plain assertion tests (no XCTest needed, so they run with just the Command Line Tools).
// Run with `make test`.
import Foundation

var failures = 0
func check(_ ok: Bool, _ message: String, line: Int = #line) {
    if !ok { failures += 1; print("FAIL (line \(line)): \(message)") }
}

// Matching
check(FuzzyMatcher.score("tail", in: "Tailscale") != nil, "prefix matches")
check(FuzzyMatcher.score("vp", in: "Mullvad VPN") != nil, "matches inside a later word")
check(FuzzyMatcher.score("cc", in: "Creative Cloud") != nil, "initials match")
check(FuzzyMatcher.score("cc", in: "CleanShot X") == nil, "needs every letter")
check(FuzzyMatcher.score("xyz", in: "Tailscale") == nil, "non-subsequence does not match")
check(FuzzyMatcher.score("TAIL", in: "tailscale") != nil, "case is ignored")
check(FuzzyMatcher.score("d d", in: "Docker Desktop") != nil, "spaces in the query are ignored")
check(FuzzyMatcher.score("", in: "Anything") == 0, "empty query scores zero")
check(FuzzyMatcher.score("toolong", in: "too") == nil, "query longer than text")
check(FuzzyMatcher.score("wi", in: "Wi‑Fi") != nil, "non-ASCII text is handled")

// Scoring preferences
func s(_ q: String, _ t: String) -> Int { FuzzyMatcher.score(q, in: t) ?? Int.min }
check(s("do", "Docker Desktop") > s("do", "Shadow"), "word start beats mid-word")
check(s("vpn", "Mullvad VPN") > s("vpn", "Vimeo Plain Notes Xtra"), "consecutive letters beat scattered initials")
check(s("cs", "CleanShot X") > s("cs", "Docs"), "camel-case boundary counts as a word start")
check(s("ray", "Raycast") > s("ray", "Raycast Helper Extended"), "shorter text wins a tie")

// Ranking
let apps = ["Shadow", "Docker Desktop", "1Password", "Dropbox"]
check(FuzzyMatcher.rank("", apps) { $0 } == apps, "empty query keeps order")
check(FuzzyMatcher.rank("  ", apps) { $0 } == apps, "blank query keeps order")
check(FuzzyMatcher.rank("do", apps) { $0 } == ["Docker Desktop", "Dropbox", "Shadow"], "ranked best first, non-matches dropped")
check(FuzzyMatcher.rank("zz", apps) { $0 }.isEmpty, "no matches")
check(FuzzyMatcher.rank("d", ["Dash", "Dash"]) { $0 }.count == 2, "duplicates are kept")
check(FuzzyMatcher.rank("d", ["Dropbox", "Docker"]) { $0 } == ["Dropbox", "Docker"], "equal scores keep their order")

if failures == 0 { print("All tests passed") } else { print("\(failures) test(s) failed"); exit(1) }
