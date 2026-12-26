import Foundation
import ImageIO
import Vision

struct OcrRequest: Decodable {
    let png_b64: String?
    let path: String?
    let lang: String?
    let candidates: String?
    let filter_score: Double?
}

struct OcrResponse: Encodable {
    let text: String
    let score: Double
    let error: String?
}

func mapLanguages(_ raw: String?) -> [String] {
    switch (raw ?? "en-us").lowercased() {
    case "zh-tw", "zh_tw", "zh-hant":
        return ["zh-Hant", "en-US"]
    case "zh-cn", "zh_cn", "zh-hans":
        return ["zh-Hans", "en-US"]
    case "ja-jp", "ja_jp", "jp":
        return ["ja-JP", "en-US"]
    case "ko-kr", "ko_kr", "kr":
        return ["ko-KR", "en-US"]
    default:
        return ["en-US"]
    }
}

func makeCGImage(from req: OcrRequest) -> CGImage? {
    let data: Data
    if let b64 = req.png_b64, let decoded = Data(base64Encoded: b64) {
        data = decoded
    } else if let path = req.path, let loaded = try? Data(contentsOf: URL(fileURLWithPath: path)) {
        data = loaded
    } else {
        return nil
    }
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

func recognize(_ req: OcrRequest) -> OcrResponse {
    guard let cgImage = makeCGImage(from: req) else {
        return OcrResponse(text: "", score: 0.0, error: "invalid_image")
    }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.minimumTextHeight = 0.0
    request.recognitionLanguages = mapLanguages(req.lang)

    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    do {
        try handler.perform([request])
    } catch {
        return OcrResponse(text: "", score: 0.0, error: error.localizedDescription)
    }

    guard let observations = request.results, !observations.isEmpty else {
        return OcrResponse(text: "", score: 0.0, error: nil)
    }

    // Sort observations left-to-right (top-to-bottom tiebreaker) for single-line joining
    let sorted = observations.sorted { a, b in
        if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.35 {
            return a.boundingBox.midY > b.boundingBox.midY
        }
        return a.boundingBox.minX < b.boundingBox.minX
    }

    let minScore = Float(req.filter_score ?? 0.0)
    let allowedSet: Set<Character>? = {
        guard let c = req.candidates, !c.isEmpty else { return nil }
        return Set(c)
    }()

    var pieces: [String] = []
    var scores: [Double] = []

    for obs in sorted {
        let cands = obs.topCandidates(5)
        guard !cands.isEmpty else { continue }

        var chosen = cands[0]
        if let allowed = allowedSet {
            if let exact = cands.first(where: { cand in
                let stripped = cand.string.filter { !$0.isWhitespace }
                return !stripped.isEmpty && stripped.allSatisfy { allowed.contains($0) }
            }) {
                chosen = exact
            }
        }

        if chosen.confidence < minScore && allowedSet == nil {
            continue
        }

        var text = chosen.string
        if let allowed = allowedSet {
            text = String(text.filter { allowed.contains($0) })
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            pieces.append(trimmed)
            scores.append(Double(chosen.confidence))
        }
    }

    let joined = pieces.joined(separator: "")
    let avgScore = scores.isEmpty ? 0.0 : (scores.reduce(0.0, +) / Double(scores.count))
    return OcrResponse(text: joined, score: avgScore, error: nil)
}

let decoder = JSONDecoder()
let encoder = JSONEncoder()

while let line = readLine(strippingNewline: true) {
    if line.isEmpty { continue }
    let response: OcrResponse
    if let data = line.data(using: .utf8), let req = try? decoder.decode(OcrRequest.self, from: data) {
        response = recognize(req)
    } else {
        response = OcrResponse(text: "", score: 0.0, error: "bad_json")
    }
    if let out = try? encoder.encode(response), let str = String(data: out, encoding: .utf8) {
        print(str)
        fflush(stdout)
    }
}
