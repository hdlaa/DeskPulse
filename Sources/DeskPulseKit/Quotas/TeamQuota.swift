import Foundation

struct TeamQuota: Equatable, Codable {
    let spaceXRemaining: Double
    let otherRemaining: Double
    let resetText: String?

    static func parse(_ text: String) -> TeamQuota? {
        let summary = text.precomposedStringWithCompatibilityMapping.lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")

        // Never treat "consumes Other Models quota" in the help text as a meter.
        let title = #"(?<![a-z])(?:space\s*x|[o0]ther|其他)\s*(?:m[o0]de[li1]s|模型)(?![a-z]|\s*(?:quota|额度|配额|限额))"#
        guard let matcher = try? NSRegularExpression(pattern: title) else { return nil }
        let titles = matcher.matches(in: summary, range: NSRange(summary.startIndex..., in: summary))
            .compactMap { Range($0.range, in: summary) }
        guard titles.count == 2 else { return nil }
        var spaceX: Double?
        var other: Double?
        for (i, heading) in titles.enumerated() {
            let end = i == 0 ? titles[1].lowerBound : summary.endIndex
            let section = String(summary[heading.upperBound..<end].prefix(200))
            guard let amount = meter(section) else { return nil }
            if summary[heading].hasPrefix("space") {
                spaceX = amount
            } else {
                other = amount
            }
        }
        guard let spaceX, let other else { return nil }
        return TeamQuota(spaceXRemaining: spaceX, otherRemaining: other, resetText: reset(summary))
    }

    private static func meter(_ section: String) -> Double? {
        // Keep the value adjacent to its heading or the known model subtitle.
        let row = section.replacingOccurrences(of: #"[°o]\s*/\s*[o0]"#, with: "%", options: .regularExpression)
        guard row.filter({ $0 == "%" }).count == 1 else { return nil }
        let separator = #"[\s·•|:()—–]*"#
        let subtitle = #"(?:(?:[il1]nc[il1]udes?|包含)[^%]{0,50}?c[o0]mp[o0]ser)?"#
        let label = #"(used|consumed|remaining|left|available|已使用|已用|已消耗|剩余|剩餘|还剩|可用)"#
        let percent = #"([0-9oil]{1,3}(?:[.,][0-9oil]+)?)\s*%"#
        let pattern = "^" + separator + subtitle + separator + label + #"?\s*:?\s*"# + percent + #"\s*"# + label + "?"
        guard let fields = groups(pattern, row), (fields[0] == nil) != (fields[2] == nil),
              let direction = fields[0] ?? fields[2], let value = fields[1],
              let percent = Double(digits(value)), (0...100).contains(percent) else { return nil }
        return ["used", "consumed", "已使用", "已用", "已消耗"].contains(direction) ? 100 - percent : percent
    }

    private static func reset(_ summary: String) -> String? {
        let prefix = #"(?:resets?(?:\s+on)?|重置(?:日期|时间)?(?:于|为|在)?)\s*:?\s*"#
        let chinese = #"([0-9oil]{1,2})\s*月\s*([0-9oil]{1,2})\s*[日曰号]"#
        let english = #"([a-z]{3,9})\.?\s+([0-9oil]{1,2})(?![0-9])"#
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        let days = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard let parts = groups(prefix + chinese, summary) ?? groups(chinese + #"\s*重置"#, summary)
                ?? groups(prefix + english, summary),
              let first = parts[0], let second = parts[1],
              let month = Int(digits(first)) ?? months.firstIndex(of: String(first.prefix(3))).map({ $0 + 1 }),
              (1...12).contains(month), let day = Int(digits(second)),
              (1...days[month - 1]).contains(day) else { return nil }
        return "\(month)月\(day)日重置"
    }

    // Restrict OCR substitutions to numeric fields so words aren't rewritten.
    private static func digits(_ text: String) -> String {
        text.replacingOccurrences(of: "o", with: "0")
            .replacingOccurrences(of: "[il]", with: "1", options: .regularExpression)
            .replacingOccurrences(of: ",", with: ".")
    }

    private static func groups(_ pattern: String, _ text: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<result.numberOfRanges).map { index in
            Range(result.range(at: index), in: text).map { String(text[$0]) }
        }
    }
}
