import Foundation
import Vision

/// Recognize an upright PNG. Return top-left normalized line boxes so that
/// the editor can map a reduced recognition image back to source pixels.
enum ImageTextRecognition {
  static func recognize(_ data: Data, completion: @escaping ([[String: Any]]?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = false
      if #available(iOS 16, macOS 13, *) {
        request.automaticallyDetectsLanguage = true
      } else if let supported = try? request.supportedRecognitionLanguages() {
        request.recognitionLanguages = ["en-US", "zh-Hans", "zh-Hant"].filter(supported.contains)
      }
      do {
        try VNImageRequestHandler(data: data, options: [:]).perform([request])
        let rows: [[String: Any]] = (request.results ?? []).compactMap { observation in
          guard let text = observation.topCandidates(1).first?.string else { return nil }
          let box = observation.boundingBox
          return ["text": text, "left": box.minX, "top": 1 - box.maxY,
                  "right": box.maxX, "bottom": 1 - box.minY]
        }
        DispatchQueue.main.async { completion(rows) }
      } catch {
        DispatchQueue.main.async { completion(nil) }
      }
    }
  }
}
