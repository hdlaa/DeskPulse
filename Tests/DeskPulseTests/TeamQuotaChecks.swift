import Testing
@testable import DeskPulseKit

struct TeamQuotaChecks {
    private let expected = TeamQuota(spaceXRemaining: 58, otherRemaining: 60, resetText: "10月18日重置")

    @Test func meterRowsAndFullPage() {
        let scan = """
        Usage limits reset on 10月18日 （8 days left）
        SpaceX Models • Includes Cursor Grok and Composer 42% used
        Other Models 40% used
        """
        #expect(TeamQuota.parse(scan) == expected)
        let full = """
        Plan & Usage
        CURRENT PLAN
        Team
        Usage limits reset on October 18, 2030 (8 days left)
        Adjust Plan
        Included in Team
        SpaceX Models · Includes Cursor Grok and Composer
        42% used
        Additional usage beyond limits consumes Other Models quota or on-demand spend.
        Other Models
        40% used
        Additional usage beyond limits consumes on-demand spend.
        """
        #expect(TeamQuota.parse(full) == expected)
    }

    @Test func localizedLabelsAndOCRSubstitutions() {
        for text in [
            "10月18日重置\nSpaceX 模型 已使用 42％\n其他模型 剩余 60%",
            "Resets Oct 18\nOther Models 60% left\nSpaceX Models 58% remaining",
            "Resets on lO月I8曰\nSpace X ModeIs 42 %used\n0ther Models 4O% used"
        ] {
            let parsed = TeamQuota.parse(text)
            #expect(parsed == expected, "\(text)")
        }
    }

    @Test func decimalAndBoundaryValues() {
        let parsed = TeamQuota.parse("SpaceX Models 71,5% used\nOther Models 100% used")
        let decimal = TeamQuota(spaceXRemaining: 28.5, otherRemaining: 0, resetText: nil)
        #expect(parsed == decimal)
        let full = TeamQuota(spaceXRemaining: 100, otherRemaining: 100, resetText: nil)
        #expect(TeamQuota.parse("SpaceX Models 0% used\nOther Models 100% left") == full)
        #expect(TeamQuota.parse("SpaceX 模型 剩余 100%\n0ther Models O% used") == full)
    }

    @Test func ambiguousOrIncompleteMeters() {
        for bad in ["", "Weekly limit 42% used", "SpaceX Models 42% used",
                    "SpaceX Models 42% used\nAdditional usage consumes Other Models quota 40% used",
                    "SpaceX Models 101% used\nOther Models 40% used",
                    "SpaceX Models 42% used\nOther Models -3% used",
                    "SpaceX Models 42% used\nSpaceX Models 40% used",
                    "SpaceX Models 42% used\nOther Models 20%",
                    "SpaceX Models 42% used 25% left\nOther Models 40% used",
                    "SpaceX Models 42% used\nOther Models remaining 80% used"] {
            let parsed = TeamQuota.parse(bad)
            #expect(parsed == nil, "Ambiguous or incomplete usage: \(bad)")
        }
    }
}
