import CoreGraphics
import Foundation
import ImageIO

@main struct MakeIcon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
            CGColor(colorSpace: cs, components: [r / 255, g / 255, b / 255, a])!
        }
        for base in [16, 32, 128, 256] {
            for scale in 1...2 {
                let size = base * scale
                if size > 256 { continue }
                let gc = CGContext(
                    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                gc.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
                let r = CGRect(x: 78, y: 78, width: 868, height: 868)
                let path = CGPath(roundedRect: r, cornerWidth: 211, cornerHeight: 211, transform: nil)
                gc.saveGState()
                gc.setShadow(offset: CGSize(width: 0, height: -19), blur: 34, color: rgb(0, 0, 0, 0.3))
                gc.addPath(path)
                gc.setFillColor(rgb(29, 32, 40))
                gc.fillPath()
                gc.restoreGState()
                gc.addPath(path)
                gc.clip()
                let gradient = CGGradient(
                    colorsSpace: cs, colors: [rgb(54, 64, 73), rgb(21, 24, 31)] as CFArray, locations: nil)!
                gc.drawLinearGradient(
                    gradient, start: CGPoint(x: 460, y: 980), end: CGPoint(x: 530, y: 230),
                    options: .drawsAfterEndLocation
                )
                gc.addPath(path)
                gc.setStrokeColor(rgb(255, 255, 255, 0.14))
                gc.setLineWidth(12)
                gc.strokePath()
                gc.setLineWidth(64)
                gc.setLineJoin(.round)
                gc.setLineCap(.round)
                gc.setStrokeColor(rgb(104, 239, 184))
                gc.setShadow(offset: .zero, blur: 38, color: rgb(42, 230, 159, 0.34))
                gc.addLines(between: [
                    CGPoint(x: 212, y: 495), CGPoint(x: 340, y: 495), CGPoint(x: 432, y: 736),
                    CGPoint(x: 554, y: 294),
                    CGPoint(x: 647, y: 540), CGPoint(x: 685, y: 495),
                ])
                gc.strokePath()
                gc.setFillColor(rgb(153, 255, 205))
                gc.fillEllipse(in: CGRect(x: 751, y: 440, width: 110, height: 110))
                let file = folder.appendingPathComponent(
                    "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png")
                let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
                CGImageDestinationAddImage(dest, gc.makeImage()!, nil)
                precondition(CGImageDestinationFinalize(dest))
                try releasePNG(Data(contentsOf: file)).write(to: file)
            }
        }

        // Limit the menu accessory's icon to 256 px. Store native PNG chunks in an ICNS container.
        func big(_ x: Int) -> Data {
            var bits = UInt32(x).bigEndian
            return withUnsafeBytes(of: &bits) { Data($0) }
        }
        var chunks = Data()
        for (id, name) in [
            ("icp4", "16x16"), ("icp5", "32x32"), ("icp6", "32x32@2x"), ("ic07", "128x128"), ("ic08", "256x256"),
        ] {
            let png = try Data(contentsOf: folder.appendingPathComponent("icon_\(name).png"))
            chunks.append(Data(id.utf8))
            chunks.append(big(png.count + 8))
            chunks.append(png)
        }
        try (Data("icns".utf8) + big(chunks.count + 8) + chunks).write(
            to: folder.deletingLastPathComponent().appendingPathComponent("Light.icns"))
    }
}
