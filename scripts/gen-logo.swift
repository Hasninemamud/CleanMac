#!/usr/bin/env swift
// Draws CleanMac's mark: a planet, one orbit, and a moon of clutter swinging away.
// Run from the repo root: swift scripts/gen-logo.swift
import AppKit

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func gradient(_ colors: [CGColor], _ stops: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)!
}

/// Everything is laid out on a 1024 canvas with Apple's 824 point icon body.
func draw(_ size: Int, to path: String) {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.addPath(body); c.clip()
    c.drawLinearGradient(gradient([rgb(40, 48, 78), rgb(18, 19, 31)], [0, 1]),
                         start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    let centre = CGPoint(x: 512, y: 512)
    let tilt: CGFloat = 0.42, rx: CGFloat = 335, ry: CGFloat = 112
    func point(_ a: CGFloat) -> CGPoint {
        let x = rx * cos(a), y = ry * sin(a)
        return CGPoint(x: centre.x + x * cos(tilt) - y * sin(tilt), y: centre.y + x * sin(tilt) + y * cos(tilt))
    }
    // The ring is drawn in two halves so the planet sits inside it. 0..π is the far side.
    func ring(from: CGFloat, to: CGFloat) {
        c.setStrokeColor(rgb(244, 240, 230))
        c.setLineWidth(30); c.setLineCap(.round)
        c.move(to: point(from))
        for i in 1...120 { c.addLine(to: point(from + (to - from) * CGFloat(i) / 120)) }
        c.strokePath()
    }
    ring(from: 0, to: .pi)

    // Planet: lit from the upper left.
    let r: CGFloat = 205
    let disc = CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)
    c.saveGState()
    c.addEllipse(in: disc); c.clip()
    c.drawRadialGradient(gradient([rgb(150, 205, 255), rgb(62, 122, 226), rgb(22, 40, 104)], [0, 0.45, 1]),
                         startCenter: CGPoint(x: centre.x - 80, y: centre.y + 90), startRadius: 0,
                         endCenter: centre, endRadius: r * 1.25, options: [.drawsAfterEndLocation])
    c.restoreGState()

    ring(from: .pi, to: .pi * 2)

    // The moon: a dark gap around it keeps it apart from the ring at small sizes.
    let m = point(-0.18)
    c.setFillColor(rgb(24, 27, 45))
    c.fillEllipse(in: CGRect(x: m.x - 82, y: m.y - 82, width: 164, height: 164))
    c.saveGState()
    c.addEllipse(in: CGRect(x: m.x - 62, y: m.y - 62, width: 124, height: 124)); c.clip()
    c.drawRadialGradient(gradient([rgb(255, 214, 140), rgb(245, 130, 50)], [0, 1]),
                         startCenter: CGPoint(x: m.x - 20, y: m.y + 22), startRadius: 0,
                         endCenter: m, endRadius: 70, options: [.drawsAfterEndLocation])
    c.restoreGState()

    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

draw(1024, to: "macos/CleanMac/Sources/Resources/AppIcon.png")
draw(256, to: "macos/CleanMac/Sources/Resources/logo.png")
draw(1024, to: "build/icon.png") // README header
