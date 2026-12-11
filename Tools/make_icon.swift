import AppKit
import CoreGraphics

// NIOnode-App-Icon: zwei Maschinen-Kästen (Generator blau → Effekt orange), Kabel mit Pfeil,
// darunter ein violetter LFO mit gestricheltem Steuerkabel. Vollflächig (das System rundet die Ecken).
let size: CGFloat = 1024
let out = CommandLine.arguments[1]

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// y nach unten wie in der App
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

// Hintergrund: dunkler Verlauf wie die Arbeitsfläche
let bg = CGGradient(colorsSpace: cs, colors: [rgb(0.11, 0.11, 0.14), rgb(0.035, 0.035, 0.05)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size, y: size), options: [])

// Punkteraster
ctx.setFillColor(rgb(1, 1, 1, 0.07))
var y: CGFloat = 64
while y < size {
    var x: CGFloat = 64
    while x < size {
        ctx.fillEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
        x += 64
    }
    y += 64
}

func box(_ r: CGRect, fill: CGColor, border: CGColor) {
    let path = CGPath(roundedRect: r, cornerWidth: 46, cornerHeight: 46, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 40, color: rgb(0, 0, 0, 0.55))
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(path)
    ctx.setStrokeColor(border)
    ctx.setLineWidth(18)
    ctx.strokePath()
    // zwei "Textzeilen" im Kasten
    ctx.setFillColor(rgb(1, 1, 1, 0.85))
    ctx.fill(CGRect(x: r.minX + 46, y: r.minY + 58, width: r.width * 0.46, height: 26).insetBy(dx: 0, dy: 0))
    ctx.setFillColor(rgb(1, 1, 1, 0.38))
    ctx.fill(CGRect(x: r.minX + 46, y: r.minY + 108, width: r.width * 0.3, height: 18))
    // Pegelbalken unten
    ctx.setFillColor(rgb(0, 0, 0, 0.35))
    ctx.fill(CGRect(x: r.minX + 46, y: r.maxY - 52, width: r.width - 92, height: 12))
}

let blueFill = rgb(0.13, 0.19, 0.30), blue = rgb(0.38, 0.58, 0.92)
let brownFill = rgb(0.30, 0.16, 0.11), orange = rgb(0.92, 0.50, 0.32)
let lfoFill = rgb(0.21, 0.14, 0.33), violet = rgb(0.72, 0.54, 1.0)

let gen = CGRect(x: 96, y: 200, width: 290, height: 240)
let fx = CGRect(x: 626, y: 200, width: 290, height: 240)
let lfo = CGRect(x: 96, y: 620, width: 290, height: 200)

// Audio-Kabel: Generator → Effekt
let wireStart = CGPoint(x: gen.maxX, y: gen.midY)
let wireEnd = CGPoint(x: fx.minX, y: fx.midY)
ctx.setStrokeColor(rgb(0.93, 0.93, 0.95))
ctx.setLineWidth(22)
ctx.setLineCap(.round)
ctx.move(to: wireStart)
ctx.addLine(to: wireEnd)
ctx.strokePath()

// Steuerkabel (gestrichelt): LFO → Unterkante des Effekts
ctx.saveGState()
ctx.setStrokeColor(violet)
ctx.setLineWidth(16)
ctx.setLineCap(.round)
ctx.setLineDash(phase: 0, lengths: [2, 34])
let lfoPort = CGPoint(x: lfo.maxX, y: lfo.midY)
ctx.move(to: lfoPort)
ctx.addCurve(to: CGPoint(x: fx.midX, y: fx.maxY + 6),
             control1: CGPoint(x: lfoPort.x + 220, y: lfoPort.y),
             control2: CGPoint(x: fx.midX, y: fx.maxY + 200))
ctx.strokePath()
ctx.restoreGState()

box(gen, fill: blueFill, border: blue)
box(fx, fill: brownFill, border: orange)
box(lfo, fill: lfoFill, border: violet)

// LFO-Welle im violetten Kasten statt Textzeilen
ctx.setFillColor(lfoFill)
ctx.fill(CGRect(x: lfo.minX + 30, y: lfo.minY + 40, width: lfo.width - 60, height: 110))
ctx.setStrokeColor(violet)
ctx.setLineWidth(14)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
for i in 0...80 {
    let t = CGFloat(i) / 80
    let p = CGPoint(x: lfo.minX + 50 + t * (lfo.width - 100), y: lfo.minY + 92 - sin(t * 2 * .pi * 1.5) * 38)
    if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
}
ctx.strokePath()

// Pfeil in der Kabelmitte
let mid = CGPoint(x: (wireStart.x + wireEnd.x) / 2 + 6, y: wireStart.y)
ctx.setFillColor(rgb(0.97, 0.97, 0.98))
ctx.move(to: CGPoint(x: mid.x - 34, y: mid.y - 46))
ctx.addLine(to: CGPoint(x: mid.x + 48, y: mid.y))
ctx.addLine(to: CGPoint(x: mid.x - 34, y: mid.y + 46))
ctx.closePath()
ctx.fillPath()

// Anschlusspunkte rechts an den Kästen
func port(_ c: CGPoint, _ color: CGColor) {
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: c.x - 34, y: c.y - 34, width: 68, height: 68))
    ctx.setStrokeColor(rgb(0, 0, 0, 0.45))
    ctx.setLineWidth(6)
    ctx.strokeEllipse(in: CGRect(x: c.x - 34, y: c.y - 34, width: 68, height: 68))
}
port(wireStart, blue)
port(CGPoint(x: fx.maxX, y: fx.midY), orange)
port(lfoPort, violet)

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
