// Draws the W1dget mark: a board of widget tiles with the "1" lit.
//   swift scripts/icon.swift     (run from the repo root)
import AppKit

let lit = ["01000", "11000", "01000", "01000", "11100"].map { Array($0.prefix(3)) }
func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw(_ px: Int) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024
    // Apple's macOS grid: an 824 pt body centered on a 1024 pt canvas.
    let body = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s).cgPath
    if px >= 64 {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 22 * s, color: CGColor(gray: 0, alpha: 0.35))
        ctx.addPath(shape); ctx.setFillColor(color(0x0A0A0A)); ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.addPath(shape); ctx.setFillColor(color(0x0F0F0F)); ctx.fillPath()
    // Five by five tiles; at small sizes only the 1 is drawn, larger, so it stays legible.
    let small = px <= 32
    let columns = small ? 3 : 5, rows = 5
    let tile: CGFloat = (small ? 126 : 112) * s, gap: CGFloat = (small ? 14 : 24) * s
    let w = CGFloat(columns) * tile + CGFloat(columns - 1) * gap, h = CGFloat(rows) * tile + CGFloat(rows - 1) * gap
    let x0 = (CGFloat(px) - w) / 2, top = (CGFloat(px) + h) / 2
    for row in 0..<rows {
        for column in 0..<columns {
            let glyph = small ? column : column - 1
            let on = (0..<3).contains(glyph) && lit[row][glyph] == "1"
            if !on && small { continue }
            let r = CGRect(x: x0 + CGFloat(column) * (tile + gap), y: top - tile - CGFloat(row) * (tile + gap), width: tile, height: tile)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: tile * 0.25, cornerHeight: tile * 0.25, transform: nil))
            ctx.setFillColor(color(on ? 0xD4FF00 : 0x1F1F1F)); ctx.fillPath()
        }
    }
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
