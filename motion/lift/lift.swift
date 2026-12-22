// Finds the main subject of pictures with the macOS Vision framework (the "lift subject" of Photos) and writes one
// grayscale mask per picture. Built once by motion/masks.py. Usage: lift in1.jpg out1.png in2.jpg out2.png ...
// A picture without a subject gets an all-black mask. Works offline, nothing is downloaded.
import CoreImage
import Foundation
import ImageIO
import Vision

func lift(_ input: String, _ output: String) throws {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: input) as CFURL, nil),
          let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        throw NSError(domain: "lift", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot read \(input)"])
    }
    let handler = VNImageRequestHandler(cgImage: cg)
    let request = VNGenerateForegroundInstanceMaskRequest()
    try handler.perform([request])
    let image: CIImage
    if let o = request.results?.first, !o.allInstances.isEmpty {
        image = CIImage(cvPixelBuffer: try o.generateScaledMaskForImage(forInstances: o.allInstances, from: handler))
    } else {
        image = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    }
    let tmp = output + ".tmp"
    try CIContext().writePNGRepresentation(of: image, to: URL(fileURLWithPath: tmp), format: .L8,
                                           colorSpace: CGColorSpace(name: CGColorSpace.linearGray)!)
    guard rename(tmp, output) == 0 else { throw NSError(domain: "lift", code: 2) }
}

let args = Array(CommandLine.arguments.dropFirst())
let lock = NSLock()
var failed = false
DispatchQueue.concurrentPerform(iterations: args.count / 2) { i in
    autoreleasepool {
        do { try lift(args[2 * i], args[2 * i + 1]) } catch {
            lock.lock(); failed = true; lock.unlock()
            FileHandle.standardError.write(Data("\(args[2 * i]): \(error.localizedDescription)\n".utf8))
        }
    }
}
exit(failed ? 1 : 0)
