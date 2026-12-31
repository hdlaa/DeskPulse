import Foundation
import Testing
@testable import DeskPulseKit

struct QuotaChecks {
    @Test func weeklyGrokMeters() {
        let valid: [(String, Double, String?)] = [
            ("Weekly SuperGrok Limit 56% used · resets Monday Chat 26% Image & video 21% Build 9%",
             44, "resets Monday"),
            ("Weekly usage\n32%\nIt resets in 1 day", 68, "resets in 1 day"),
            ("Weekly pool\nRemaining\n24.5%\nResets\non Jan 26 at 1:30 PM", 24.5, "resets on Jan 26 at 1:30 PM"),
            ("This week\n10% left", 10, nil),
            ("Allowance 88% remaining\nWeekly limit\nResets Monday\n13%", 87, "resets Monday"),
            ("You’ve used 42% of your weekly allowance", 58, nil),
            ("7-day limit: 0% used", 100, nil),
            ("Weekly limit 100% used\nExtra Usage Credits 25%", 0, nil),
            ("本周用量\n已使用\n２５．５％\n2 天后重置\n聊天 12%", 74.5, "2 天后重置"),
            ("每周 SuperGrok 限额\n剩余 30%\n周六重置", 30, "周六重置"),
            ("本周已用 30% 重置时间：星期日 12:00", 70, "重置时间:星期日 12:00"),
            ("每週用量\n71% 剩餘", 71, nil)
        ]
        for (text, remaining, reset) in valid {
            let parsed = GrokQuota.parse(text)
            #expect(parsed?.remainingPercent == remaining, "\(text)")
            #expect(parsed?.resetText == reset, "\(text)")
        }
    }

    @Test func unrelatedAndInvalidGrokMeters() {
        for text in ["", "Sign in", "Monthly limit 30% used", "Weekly usage\nChat 26%\nBuild 9%",
                     "Weekly usage\nExtra Usage Credits\n88% remaining", "Weekly usage 20% off",
                     "Weekly pool -2% used", "Weekly pool 100.1% used", "本周用量\n聊天 60%", "每周重置"] {
            let parsed = GrokQuota.parse(text)
            #expect(parsed == nil, "Unrelated or invalid meter: \(text)")
        }
    }

    @Test func codexLimitsPreferTheNamedBucket() throws {
        let limits: [String: Any] = [
            "limitId": "codex",
            "primary": ["usedPercent": 38.5, "windowDurationMins": 300, "resetsAt": 1_800_000_000],
            "secondary": ["usedPercent": 100, "windowDurationMins": 10_080]
        ]
        let other: [String: Any] = ["limitId": "other", "primary": ["usedPercent": 0]]
        for result: [String: Any] in [
            ["rateLimits": limits],
            ["rateLimits": other, "rateLimitsByLimitId": ["codex": limits]]
        ] {
            let quota = try #require(CodexQuota.parse(result))
            let windows = quota.windows
            try #require(windows.count == 2)
            let remaining = windows.map(\.remainingPercent)
            let durations = windows.map(\.minutes)
            let expectedDurations: [Int?] = [300, 10_080]
            #expect(remaining == [61.5, 0.0])
            #expect(durations == expectedDurations)
            #expect(windows[0].reset == Date(timeIntervalSince1970: 1_800_000_000))
            #expect(windows[1].reset == nil)
        }
        let unrelated = CodexQuota.parse(["rateLimits": other])
        #expect(unrelated == nil)
    }

    @Test func invalidCodexPercentages() {
        for invalid: Any in [true, "42", Double.nan, Double.infinity, NSNull()] {
            let quota = CodexQuota.parse(["rateLimits": ["primary": ["usedPercent": invalid]]])
            #expect(quota == nil)
        }
    }
}
