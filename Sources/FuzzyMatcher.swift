/// Subsequence matching with a preference for word starts and consecutive letters.
/// Pure Swift so it can be unit tested without AppKit (`make test`).
enum FuzzyMatcher {
    /// Returns nil when `query` is not a subsequence of `text`. Higher is better.
    static func score(_ query: String, in text: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace })
        if q.isEmpty { return 0 }
        let original = Array(text)
        let t = original.map { Character($0.lowercased()) }
        if q.count > t.count { return nil }

        func isWordStart(_ j: Int) -> Bool {
            if j == 0 { return true }
            let prev = original[j - 1], cur = original[j]
            if !(prev.isLetter || prev.isNumber) { return true }
            return cur.isUppercase && prev.isLowercase
        }

        // best[j]: best score with the current query letter matched at text index j.
        var best = [Int?](repeating: nil, count: t.count)
        for (i, letter) in q.enumerated() {
            var next = [Int?](repeating: nil, count: t.count)
            for j in i..<t.count where t[j] == letter {
                let own = 1 + (isWordStart(j) ? 8 : 0) + (j == 0 ? 4 : 0)
                if i == 0 {
                    next[j] = own
                    continue
                }
                var top: Int?
                for k in (i - 1)..<j {
                    guard let before = best[k] else { continue }
                    let gap = j - k - 1
                    let candidate = before + (gap == 0 ? 8 : -min(gap, 3))
                    if top == nil || candidate > top! { top = candidate }
                }
                if let top { next[j] = top + own }
            }
            best = next
        }
        guard let result = best.compactMap({ $0 }).max() else { return nil }
        return result - t.count / 8
    }

    /// Items that match, best first. Ties keep their original order; an empty query keeps everything.
    static func rank<T>(_ query: String, _ items: [T], text: (T) -> String) -> [T] {
        if query.allSatisfy(\.isWhitespace) { return items }
        return items.enumerated()
            .compactMap { index, item in score(query, in: text(item)).map { (index, item, $0) } }
            .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }
            .map { $0.1 }
    }
}
