import AppKit
import Foundation
import Vision

let path = CommandLine.arguments[1]
guard let img = NSImage(contentsOfFile: path),
      let tiff = img.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let cg = rep.cgImage else {
    fputs("OCR: cannot load image \(path)\n", stderr)
    exit(1)
}
let req = VNRecognizeTextRequest()
req.recognitionLanguages = ["zh-Hans", "en-US"]
req.recognitionLevel = .accurate
let handler = VNImageRequestHandler(cgImage: cg, options: [:])
try handler.perform([req])
for obs in (req.results ?? []) {
    if let s = obs.topCandidates(1).first?.string {
        print(String(format: "%.2f %.2f %.2f %.2f | %@",
                     obs.boundingBox.minX, obs.boundingBox.minY,
                     obs.boundingBox.width, obs.boundingBox.height, s))
    }
}
