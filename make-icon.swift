import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let colors: (UInt32) -> CGColor = { hex in
    CGColor(srgbRed: CGFloat(hex >> 16) / 255,
           green: CGFloat((hex >> 8) & 255) / 255,
           blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 190, cornerHeight: 190, transform: nil)
let gradient = CGGradient(colorsSpace: space, colors: [colors(0x182C3D), colors(0x0B1019)] as CFArray,
                          locations: [0, 1])!
let ring = CGRect(x: 319, y: 319, width: 386, height: 386)

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: pixels * 4, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.clip()
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 170, y: 890), end: CGPoint(x: 820, y: 130), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
        ctx.setLineWidth(11)
        ctx.setStrokeColor(colors(0x354958))
        ctx.addPath(tilePath)
        ctx.strokePath()

        ctx.setStrokeColor(colors(0x477D86))
        ctx.setLineWidth(23)
        ctx.strokeEllipse(in: ring)
        ctx.beginPath()
        ctx.addArc(center: CGPoint(x: 512, y: 512), radius: 193,
                   startAngle: .pi * 0.75, endAngle: .pi * 1.38, clockwise: false)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(colors(0x75E2D0))
        ctx.strokePath()

        let glyph = CGMutablePath()
        glyph.move(to: CGPoint(x: 471, y: 425))
        glyph.addLine(to: CGPoint(x: 601, y: 501))
        glyph.addQuadCurve(to: CGPoint(x: 601, y: 523), control: CGPoint(x: 621, y: 512))
        glyph.addLine(to: CGPoint(x: 471, y: 599))
        glyph.addQuadCurve(to: CGPoint(x: 455, y: 589), control: CGPoint(x: 455, y: 603))
        glyph.addLine(to: CGPoint(x: 455, y: 435))
        glyph.addQuadCurve(to: CGPoint(x: 471, y: 425), control: CGPoint(x: 455, y: 421))
        glyph.closeSubpath()
        ctx.setFillColor(colors(0xC1F7EC))
        ctx.addPath(glyph)
        ctx.fillPath()

        let suffix = scale == 2 ? "@2x" : ""
        let url = base.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        let writer = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, ctx.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(writer))
    }
}
