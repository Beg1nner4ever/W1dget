// Draws the app icon: a small widget looking out of a pocket.
//   swift scripts/icon.swift     (run from the repo root)
// The same drawing moves inside the app: W1dgetKit/Sources/W1dgetKit/Rendering/Pocket.swift.
import AppKit

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw(_ px: Int, shadow: Bool = true) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Coordinates below run from the top left on a 1024 pt canvas.
    let s = CGFloat(px) / 1024
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: s, y: -s)
    // Apple's macOS grid: an 824 pt body, with its smooth corners.
    let body = CGMutablePath()
    body.move(to: CGPoint(x: 398, y: 100))
    for (a, b, c) in [((626, 100), (626, 100), (626, 100)), ((731, 100), (785, 100), (837, 135)), ((858, 149), (875, 166), (889, 187)),
                      ((924, 239), (924, 293), (924, 398)), ((924, 626), (924, 626), (924, 626)), ((924, 731), (924, 785), (889, 837)),
                      ((875, 858), (858, 875), (837, 889)), ((785, 924), (731, 924), (626, 924)), ((398, 924), (398, 924), (398, 924)),
                      ((293, 924), (239, 924), (187, 889)), ((166, 875), (149, 858), (135, 837)), ((100, 785), (100, 731), (100, 626)),
                      ((100, 398), (100, 398), (100, 398)), ((100, 293), (100, 239), (135, 187)), ((149, 166), (166, 149), (187, 135)),
                      ((239, 100), (293, 100), (398, 100))] as [((Int, Int), (Int, Int), (Int, Int))] {
        body.addCurve(to: CGPoint(x: c.0, y: c.1), control1: CGPoint(x: a.0, y: a.1), control2: CGPoint(x: b.0, y: b.1))
    }
    body.closeSubpath()
    ctx.saveGState()
    if shadow, px >= 64 { ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 22 * s, color: CGColor(gray: 0, alpha: 0.3)) }
    ctx.addPath(body); ctx.setFillColor(color(0x12513F)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.translateBy(x: 512, y: 478); ctx.rotate(by: -12 * .pi / 180); ctx.translateBy(x: -512, y: -478)
    ctx.addPath(CGPath(roundedRect: CGRect(x: 273, y: 221, width: 478, height: 471), cornerWidth: 131, cornerHeight: 131, transform: nil))
    ctx.setFillColor(color(0xFFD65A)); ctx.fillPath()
    for x in [401, 547] {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: 342, width: 76, height: 128), cornerWidth: 38, cornerHeight: 38, transform: nil))
    }
    ctx.setFillColor(color(0x123B32)); ctx.fillPath()
    ctx.restoreGState()

    ctx.move(to: CGPoint(x: 199, y: 479))
    ctx.addQuadCurve(to: CGPoint(x: 825, y: 479), control: CGPoint(x: 512, y: 633))
    ctx.addLine(to: CGPoint(x: 825, y: 640))
    ctx.addQuadCurve(to: CGPoint(x: 663, y: 802), control: CGPoint(x: 825, y: 802))
    ctx.addLine(to: CGPoint(x: 361, y: 802))
    ctx.addQuadCurve(to: CGPoint(x: 199, y: 640), control: CGPoint(x: 199, y: 802))
    ctx.closePath()
    ctx.setFillColor(color(0xFF9EBB)); ctx.fillPath()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let set = "App/Assets.xcassets/AppIcon.appiconset"
for file in try FileManager.default.contentsOfDirectory(atPath: set) where file.hasSuffix(".png") {
    try FileManager.default.removeItem(atPath: "\(set)/\(file)")
}
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try draw(points * scale).write(to: URL(fileURLWithPath: "\(set)/\(name)"))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
try JSONSerialization.data(withJSONObject: ["images": images, "info": ["author": "xcode", "version": 1]] as [String: Any], options: [.prettyPrinted, .sortedKeys])
    .write(to: URL(fileURLWithPath: "\(set)/Contents.json"))
try draw(512).write(to: URL(fileURLWithPath: "docs/icon.png"))
