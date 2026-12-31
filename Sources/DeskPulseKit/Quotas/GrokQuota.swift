import Foundation

/// Reads the visible weekly meter only. Product shares and prepaid credits are separate.
struct GrokQuota {
    let remainingPercent: Double
    let resetText: String?

    static func parse(_ visibleText: String) -> GrokQuota? {
        let text = visibleText.precomposedStringWithCompatibilityMapping
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let title = #"\b(?:weekly|this week|per week|7[ -]day)\b|(?:每|本)(?:[周週]|星期|礼拜)|[周週](?=用量|使用|限额|额度|配额|限額|額度|配額)"#
        let share = #"\b(?:chat|build|cursor|imagine|images?|video|voice|api|extra|additional|prepaid|monthly|daily|discount|breakdown|usage by|context|tokens?)\b|分项|明细|聊天|图像|语音|额外|预付|每日|每月|折扣|上下文|用量分布"#
        let number = #"(?<![\d.,+\-<>])\d{1,3}(?:[.,]\d+)?\s*%"#
        let remaining = #"\b(?:remaining|available|left|unused)\b|剩余|剩餘|余下|可用|还剩|還剩|未用"#
        let used = #"\b(?:used|consumed|spent)\b|已(?:使用|用|消耗)"#
        let meter = #"\b(?:usage|limit|allowance|quota|pool|credits?)\b|用量|使用|额度|限额|配额|限額|額度|配額|上限"#

        var search = text.startIndex..<text.endIndex
        while let heading = text.range(of: title, options: [.regularExpression, .caseInsensitive], range: search) {
            search = heading.upperBound..<text.endIndex
            // Handle "42% of your weekly allowance" as well as a separate heading and value.
            var block = String(text[heading.lowerBound...].prefix(420))
            let before = String(text[..<heading.lowerBound].suffix(60))
            let direction = "(?:" + remaining + "|" + used + ")"
            let preceding = "(?:" + direction + #"\s*)?"# + number + #"\s*(?:of (?:your |the )?|的)$"#
            if let joined = match(preceding, in: before) {
                block = joined + block
            } else if !before.contains("%"), let joined = match(direction + #"\s*$"#, in: before) {
                block = joined + block
            }
            if let boundary = block.range(of: share, options: [.regularExpression, .caseInsensitive]) {
                block = String(block[..<boundary.lowerBound])
            }
            guard let value = block.range(of: number, options: .regularExpression),
                  block[..<value.lowerBound].count < 120 else { continue }
            let numeric = block[value].dropLast().trimmingCharacters(in: .whitespaces)
            guard let amount = Double(numeric.replacingOccurrences(of: ",", with: ".")),
                  (0...100).contains(amount) else { continue }

            let prefix = String(block[..<value.lowerBound])
            let suffix = String(block[value.upperBound...])
            guard match(#"^\s*(?:off\b|discount\b|折)"#, in: suffix) == nil else { continue }
            let indicator = prefix + " " + (match(#"^\s*"# + direction, in: suffix) ?? "")
            let isLeft = match(remaining, in: indicator) != nil
            let isUsed = match(used, in: indicator) != nil
            guard !(isLeft && isUsed),
                  isLeft || isUsed || match(meter, in: prefix) != nil ||
                  (prefix.isEmpty && match(meter, in: suffix) != nil) else { continue }
            // A reset above the percentage must not absorb its digits as part of the date.
            let reset = reset(in: prefix) ?? reset(in: suffix)
            return GrokQuota(remainingPercent: isLeft ? amount : 100 - amount, resetText: reset)
        }
        return nil
    }

    /// Preserve relative labels. A displayed "1 day" can mean anything under 24 hours.
    private static func reset(in block: String) -> String? {
        let calendar = #"(?:mon|tue|wed|thu|fri|sat|sun|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]{0,6}\b"#
        let units = #"(?:today|tomorrow|at|on|days?|hours?|hrs?|minutes?|mins?|d|h|m|am|pm|utc|gmt)\b"#
        let en = #"\b(?:resets?|next reset)(?: date| time)?\s*:?\s*(?:(?:in|on|at)\s+)?(?=[a-z0-9])"# +
            #"(?:\d|[.,:/\- ]|"# + calendar + "|" + units + "){1,36}"
        if let raw = match(en, in: block) {
            let label = raw.trimmingCharacters(in: CharacterSet(charactersIn: " ,.-"))
            if let start = label.range(of: #"^(?:next )?resets?(?: date| time)?[: ]+"#, options: [.regularExpression, .caseInsensitive]) {
                return "resets " + label[start.upperBound...].prefix(36)
            }
        }
        let time = #"[0-9周週星礼今明后後一二三四五六七上下][0-9年月日号天周週星期礼拜一二三四五六七末今明后後上下午夜点時时小分秒钟:./, \-]{0,31}"#
        let zh = #"(?:重置(?:日期|时间|時間)?[: ]*(?:在|于|於)?\s*"# + time + "|" + time + #"重置)"#
        if let raw = match(zh, in: block) {
            let label = raw.trimmingCharacters(in: .whitespaces)
            if label != "重置" { return label }
        }
        return nil
    }

    private static func match(_ pattern: String, in text: String) -> String? {
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(text[range])
    }
}
