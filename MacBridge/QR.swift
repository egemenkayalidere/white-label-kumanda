import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--copy-link" {
    let url = URL(fileURLWithPath: CommandLine.arguments[2])
    guard let image = CIImage(contentsOf: url),
          let detector = CIDetector(ofType: CIDetectorTypeQRCode,
                                    context: CIContext(options: [.useSoftwareRenderer: true]),
                                    options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]),
          let qr = detector.features(in: image).first as? CIQRCodeFeature,
          let link = qr.messageString, link.hasPrefix("tvremote://pair?") else {
        FileHandle.standardError.write(Data("Geçerli eşleşme QR’ı bulunamadı.\n".utf8))
        exit(1)
    }
    NSPasteboard.general.clearContents()
    exit(NSPasteboard.general.setString(link, forType: .string) ? 0 : 1)
}

let filter = CIFilter.qrCodeGenerator()
filter.message = FileHandle.standardInput.readDataToEndOfFile()
filter.correctionLevel = "M"
guard let code = filter.outputImage else { exit(1) }
let quietZone = code.extent.insetBy(dx: -4, dy: -4)
let canvas = code.composited(over: CIImage(color: .white).cropped(to: quietZone))
let large = canvas.transformed(by: CGAffineTransform(scaleX: 9, y: 9))
guard let cg = CIContext().createCGImage(large, from: large.extent),
      let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
