// Finds faces and their mouths with the macOS Vision framework. Built once by motion/faces.py. Usage: faces in1.jpg in2.jpg ...
// One JSON line per picture: [{"box": [x, y, w, h], "mouth": [x, y]}, ...], fractions of the picture from its top left. Works offline.
import Foundation
import ImageIO
import Vision

func faces(_ path: String) -> [[String: [Double]]] {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
    let request = VNDetectFaceLandmarksRequest()
    try? VNImageRequestHandler(cgImage: cg).perform([request])
    return (request.results ?? []).map { f in
        let b = f.boundingBox
        var out = ["box": [b.minX, 1 - b.maxY, b.width, b.height].map(Double.init)]
        if let p = f.landmarks?.outerLips?.normalizedPoints, !p.isEmpty {
            let x = p.map(\.x).reduce(0, +) / CGFloat(p.count), y = p.map(\.y).reduce(0, +) / CGFloat(p.count)
            out["mouth"] = [Double(b.minX + x * b.width), Double(1 - (b.minY + y * b.height))]
        }
        return out
    }
}

let args = Array(CommandLine.arguments.dropFirst())
var found = [[[String: [Double]]]](repeating: [], count: args.count)
let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: args.count) { i in
    autoreleasepool { let f = faces(args[i]); lock.lock(); found[i] = f; lock.unlock() }
}
for f in found { print(String(data: try! JSONSerialization.data(withJSONObject: f), encoding: .utf8)!) }
