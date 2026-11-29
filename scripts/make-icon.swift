// Draws Pacebar's app icon and writes Resources/AppIcon.icns.
// Run from the repo root: swift scripts/make-icon.swift
//
// The icon is the popover in miniature: two usage bars, each with a pace notch.
// The top bar has run past its notch and turned amber; the bottom one is behind pace.

import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

/// One bar: a track, a fill to `fraction`, and a notch at `pace`. The bar is clipped
/// around the notch, so the tile shows through the gap on either side.
func drawBar(in rect: CGRect, fraction: CGFloat, pace: CGFloat, fill: NSGradient) {
    let radius = rect.height / 2
    let notchX = rect.minX + rect.width * pace
    let notchWidth = rect.height * 0.28
    let gap = rect.height * 0.22

    NSGraphicsContext.saveGraphicsState()
    let clip = NSBezierPath(rect: rect.insetBy(dx: -rect.height, dy: -rect.height))
    clip.append(NSBezierPath(rect: CGRect(
        x: notchX - notchWidth / 2 - gap, y: rect.minY - 1, width: notchWidth + gap * 2, height: rect.height + 2
    )))
    clip.windingRule = .evenOdd
    clip.addClip()
    color(0x3A3D44).setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    let filled = CGRect(x: rect.minX, y: rect.minY, width: rect.width * fraction, height: rect.height)
    fill.draw(in: NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius), angle: 0)
    NSGraphicsContext.restoreGraphicsState()

    color(0x0A84FF).setFill()
    let notch = CGRect(
        x: notchX - notchWidth / 2, y: rect.minY - rect.height * 0.35,
        width: notchWidth, height: rect.height * 1.7
    )
    NSBezierPath(roundedRect: notch, xRadius: notchWidth / 2, yRadius: notchWidth / 2).fill()
}

func drawIcon(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = size / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)

    // macOS icon grid: an 824 pt rounded square centered on the 1024 canvas.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, 0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.set()
    color(0x1C1D21).setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(starting: color(0x2C2E34), ending: color(0x1C1D21))!.draw(in: tilePath, angle: -90)

    let amber = NSGradient(starting: color(0xFFB340), ending: color(0xFF8A00))!
    let graphite = NSGradient(starting: color(0xE8E8ED), ending: color(0xC7C7CC))!
    let barWidth: CGFloat = 584
    let barHeight: CGFloat = 92
    let x = tile.midX - barWidth / 2
    drawBar(in: CGRect(x: x, y: 548, width: barWidth, height: barHeight),
            fraction: 0.78, pace: 0.52, fill: amber)
    drawBar(in: CGRect(x: x, y: 384, width: barWidth, height: barHeight),
            fraction: 0.36, pace: 0.66, fill: graphite)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("tmp/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let png = drawIcon(size: CGFloat(points * factor)).representation(using: .png, properties: [:])!
        try png.write(to: iconset.appendingPathComponent(name))
    }
}

let resources = root.appendingPathComponent("Resources")
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed with \(iconutil.terminationStatus)") }
print("wrote Resources/AppIcon.icns")
