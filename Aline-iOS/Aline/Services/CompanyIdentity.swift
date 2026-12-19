import Foundation

/// Local identity presentation only. Explicit brand aliases avoid assigning another
/// company's logo through substring matches; every other name receives a monogram.
enum CompanyIdentity {
    private static let legalSuffixes: Set<String> = ["inc", "incorporated", "corp", "corporation", "ltd", "limited", "pvt", "private", "llc", "plc", "co"]
    private static func words(_ name: String) -> [String] {
        name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    static func key(_ name: String) -> String {
        var parts = words(name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased())
        while let last = parts.last, legalSuffixes.contains(last) { parts.removeLast() }
        return parts.joined()
    }
    static let assets: [String: String] = {
        let names = ["apple", "google", "flipkart", "ola", "microsoft", "meta", "facebook", "amazon", "netflix", "spotify", "uber", "airbnb", "swiggy", "zomato", "cred", "razorpay", "phonepe", "stripe", "figma", "notion", "github", "openai", "anthropic", "databricks", "snowflake", "nvidia", "linear", "adobe", "canva", "atlassian", "goldmansachs", "jpmorgan", "citadel", "zepto", "janestreet", "meesho", "groww", "zerodha", "discord", "duolingo", "linkedin", "salesforce", "cloudflare", "supabase", "vercel", "browserstack", "retool", "hasura", "postman", "palantir", "cisco", "intel", "amd"]
        var result = Dictionary(uniqueKeysWithValues: names.map { ($0, "company_" + $0) })
        let aliases = ["googleindia":"google", "metaplatforms":"meta", "amazoncom":"amazon", "jpmorganchase":"jpmorgan", "jpmorganchaseand":"jpmorgan", "advancedmicrodevices":"amd", "goldmansachsgroup":"goldmansachs"]
        for (alias, brand) in aliases { result[alias] = "company_" + brand }
        return result
    }()
    static func assetName(for name: String) -> String? { assets[key(name)] }
    static func monogram(for name: String) -> String? {
        var parts = words(name)
        while let last = parts.last, legalSuffixes.contains(last.lowercased()) { parts.removeLast() }
        if parts.first?.lowercased() == "the" { parts.removeFirst() }
        guard let first = parts.first else { return nil }
        // Keep short acronyms recognizable (IBM, TCS, BNY).
        if (parts.count == 1 && (2...3).contains(first.count)) || ["ibm", "tcs", "bny", "hcl", "sap", "ubs", "jpm"].contains(first.lowercased()) { return first.uppercased() }
        let value = parts.count > 1 ? String(first.prefix(1)) + String(parts[1].prefix(1)) : String(first.prefix(2))
        return String(value.uppercased().prefix(3))
    }
    static func paletteIndex(for name: String) -> Int {
        key(name).unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 6 }
    }
}
