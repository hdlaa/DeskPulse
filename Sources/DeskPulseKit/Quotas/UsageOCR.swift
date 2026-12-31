import Foundation
import Vision

enum UsageOCR {
    static func recognize(_ image: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.customWords = ["SpaceX", "Grok", "Composer"]
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return nil
        }

        // Vision uses a bottom-left origin. Match labels to the right column by
        // their vertical centers, even when separated by a wide blank space.
        let boxes = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var rows: [[VNRecognizedTextObservation]] = []
        for box in boxes {
            if let first = rows.last?.first?.boundingBox,
               abs(first.midY - box.boundingBox.midY) <= min(first.height, box.boundingBox.height) * 0.55 {
                rows[rows.count - 1].append(box)
            } else {
                rows.append([box])
            }
        }

        let lines = rows.compactMap { row -> String? in
            let text = row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ").precomposedStringWithCompatibilityMapping
            // Drop sidebars, account details and the explanatory text below each bar.
            let label = #"(?i)(?:space\s*x\s*(?:mode[li1]s|模型)|[o0]ther\s*mode[li1]s|其他\s*模型)"#
            let percent = #"(?i)\d{1,3}(?:[.,]\d+)?\s*%(?:\s*(?:used|remaining|left|已用|剩余))?"#
            if let name = text.range(of: label, options: .regularExpression),
               let value = text.range(of: percent, options: .regularExpression, range: name.upperBound..<text.endIndex) {
                return String(text[name.lowerBound..<value.upperBound])
            }
            let reset = #"(?i)(?:usage\s+limits?\s+)?resets?\b|(?:用量|额度|限额)?.{0,12}重置"#
            if let start = text.range(of: reset, options: .regularExpression), text.contains(where: \.isNumber) {
                return String(text[start.lowerBound...])
            }
            return nil
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
