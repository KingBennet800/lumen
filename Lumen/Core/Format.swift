import Foundation

enum Format {
    /// "1:02:03" → 3723
    static func seconds(fromClock text: String) -> Int? {
        let parts = text.split(separator: ":").map { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// 3723 → "1:02:03"
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds.rounded(.down))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "1.2K" → 1200, "728" → 728
    static func count(fromAbbreviated text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces).uppercased().replacingOccurrences(of: ",", with: "")
        guard let last = t.last else { return nil }
        let multipliers: [Character: Double] = ["K": 1_000, "M": 1_000_000, "B": 1_000_000_000]
        if let m = multipliers[last], let n = Double(t.dropLast()) { return Int(n * m) }
        return Int(t)
    }

    /// 19522427 → "19.5M"
    static func compact(_ n: Int) -> String {
        n.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }

    /// ISO 8601 duration from the Data API, "PT1H2M3S" → 3723
    static func seconds(fromISODuration text: String) -> Int? {
        guard let match = text.firstMatch(of: #/^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$/#) else { return nil }
        let d = Int(match.1 ?? "") ?? 0, h = Int(match.2 ?? "") ?? 0
        let m = Int(match.3 ?? "") ?? 0, s = Int(match.4 ?? "") ?? 0
        return ((d * 24 + h) * 60 + m) * 60 + s
    }

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}
