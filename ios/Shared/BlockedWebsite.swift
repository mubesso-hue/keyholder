import Foundation

/// A website a lock blocks, from Keyholder's own list or typed in. Kept on
/// this phone only: the server hears how many, never which.
struct BlockedWebsite: Codable, Hashable, Identifiable {
    /// The list's id ("instagram"), or the address itself when typed in.
    let id: String
    let name: String
    /// Every address that has to be blocked, like youtube.com and youtu.be.
    let domains: [String]

    /// The addresses worth showing: no www. or mobile versions.
    var shownDomains: [String] {
        let main = domains.filter { !$0.hasPrefix("www.") && !$0.hasPrefix("m.") && !$0.hasPrefix("mobile.") }
        return main.isEmpty ? Array(domains.prefix(1)) : main
    }

    /// A website typed in: the address and its www. version.
    static func typed(_ domain: String) -> BlockedWebsite {
        let bare = domain.hasPrefix("www.") ? String(domain.dropFirst(4)) : domain
        return BlockedWebsite(id: bare, name: bare, domains: [bare, "www." + bare])
    }

    /// "https://www.Example.com/page?x=1" → "example.com". Nil unless it looks
    /// like an address: letters, digits and dashes, with a dot and a 2+ letter ending.
    static func address(from text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let scheme = s.range(of: "://") { s = String(s[scheme.upperBound...]) }
        if let end = s.firstIndex(where: { "/?#:".contains($0) }) { s = String(s[..<end]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        while s.hasSuffix(".") { s.removeLast() }
        let labels = s.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, s.count <= 253,
              let last = labels.last, last.count >= 2, last.allSatisfy(\.isLetter) else { return nil }
        let ok = labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
        return ok ? s : nil
    }
}

/// How many websites one lock can hold. Apple's website filter is reported to
/// stop working past about 50 addresses, and a site uses two or three.
enum WebsiteLimits {
    static let sites = 20
    static let addresses = 50

    /// Room for how many more sites, after `chosen`.
    static func room(after chosen: [BlockedWebsite]) -> Int {
        let used = Set(chosen.flatMap(\.domains)).count
        return max(0, min(sites - chosen.count, (addresses - used) / 2))
    }

    /// Whether `site` still fits next to `chosen`.
    static func fits(_ site: BlockedWebsite, in chosen: [BlockedWebsite]) -> Bool {
        chosen.count < sites && Set(chosen.flatMap(\.domains)).union(site.domains).count <= addresses
    }
}
