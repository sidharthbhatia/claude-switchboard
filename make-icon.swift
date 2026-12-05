// Draws the app icon and writes AppIcon.icns. Run: swift make-icon.swift
import Cocoa

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func png(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()

    // A patch board: nine sockets, three of them lit.
    func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ hex: Int) {
        color(hex).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)).fill()
    }
    color(0x0F3D3E).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
    for row in 0..<3 {
        for column in 0..<3 {
            let x = 300 + CGFloat(column) * 212, y = 300 + CGFloat(row) * 212
            disc(x, y, 72, 0x1F6263)
            disc(x, y, 34, (row + column * 2) % 3 == 0 ? 0xFFC53D : 0x061F20)
        }
    }

    NSGraphicsContext.current?.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
