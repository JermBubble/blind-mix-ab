import AppKit
import Foundation

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 66, y: 66, width: 892, height: 892), xRadius: 200, yRadius: 200)
        let gradient = NSGradient(starting: NSColor(calibratedRed: 0.17, green: 0.20, blue: 0.30, alpha: 1),
                                  ending: NSColor(calibratedRed: 0.07, green: 0.09, blue: 0.15, alpha: 1))!
        gradient.draw(in: tile, angle: -65)
        NSColor(calibratedRed: 0.72, green: 0.67, blue: 1, alpha: 1).setFill()
        for (index, height) in [180, 410, 270, 270, 410, 180].enumerated() {
            (index < 3 ? NSColor(calibratedRed: 0.72, green: 0.67, blue: 1, alpha: 1) : NSColor(calibratedRed: 0.33, green: 0.85, blue: 0.75, alpha: 1)).setFill()
            NSBezierPath(roundedRect: NSRect(x: 220 + index * 101, y: 512 - height / 2, width: 68, height: height), xRadius: 34, yRadius: 34).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name))
    }
}

// ICNS can store PNG representations directly; package every required size.
var representations = Data()
let types: [(Int, String)] = [(16, "icp4"), (32, "icp5"), (64, "icp6"), (128, "ic07"), (256, "ic08"), (512, "ic09"), (1024, "ic10")]
func lengthBytes(_ value: Int) -> Data {
    let length = UInt32(value)
    return Data([UInt8((length >> 24) & 255), UInt8((length >> 16) & 255), UInt8((length >> 8) & 255), UInt8(length & 255)])
}
for (pixels, type) in types {
    let name: String
    if pixels == 64 { name = "icon_32x32@2x.png" }
    else if pixels == 1024 { name = "icon_512x512@2x.png" }
    else { name = "icon_\(pixels)x\(pixels).png" }
    let png = try Data(contentsOf: destination.appendingPathComponent(name))
    representations.append(Data(type.utf8))
    representations.append(lengthBytes(png.count + 8))
    representations.append(png)
}
var icon = Data("icns".utf8)
icon.append(lengthBytes(representations.count + 8))
icon.append(representations)
try icon.write(to: destination.deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
