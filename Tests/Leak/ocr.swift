import AppKit
import Vision
// Prints the text in a picture. Only for the leak test, separate from the app's own reader.
let image = NSImage(contentsOfFile: CommandLine.arguments[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
for turn in [CGImagePropertyOrientation.up, .right, .left] {
    let r = VNRecognizeTextRequest(); r.recognitionLanguages = ["de-DE", "en-US"]; r.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: image, orientation: turn).perform([r]); let t = (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    print(t.joined(separator: "\n"))
}
