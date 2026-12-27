// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
//
// Tekent de achtergrond van het installatievenster (dmg). Gebruik: achtergrond <map met afdrukken> <schaal> <uit.png>
// De plaats van de twee iconen staat ook in instellingen.py.

import AppKit

let W: CGFloat = 760, H: CGFloat = 700
let args = CommandLine.arguments
let dir = args[1], scale = CGFloat(Double(args[2])!), out = args[3]
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.imageInterpolation = .high

func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
let ink = rgb(0xf2f2f5), dim = rgb(0xa0a0aa), accent = rgb(0x5fc9d8), eng = rgb(0x8fb8e8)      // kleuren van Free Space; eng = de Engelse regels
/// y telt van boven naar beneden, zoals in Finder
func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x, y: H - y - h, width: w, height: h) }
func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ c: NSColor, center: Bool = false) {
    let p = NSMutableParagraphStyle(); p.alignment = center ? .center : .left; p.lineSpacing = 2
    let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c, .paragraphStyle: p])
    a.draw(with: rect(x, y, w, 100), options: [.usesLineFragmentOrigin])
}
/// Schermafdruk met ronde hoeken en schaduw; `part` = het stuk in pixels van het bestand, `mark` = knop die omcirkeld wordt
func shot(_ name: String, part: NSRect, x: CGFloat, y: CGFloat, width: CGFloat, radius: CGFloat, mark: NSRect) {
    let im = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: dir + "/" + name)))!
    let k = width / part.width, r = rect(x, y, width, part.height * k), path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = rgb(0, 0.6); sh.shadowBlurRadius = 12; sh.shadowOffset = NSSize(width: 0, height: -4); sh.set()
    rgb(0x262626).setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    let cut = im.cgImage!.cropping(to: part)!
    NSImage(cgImage: cut, size: part.size).draw(in: r)
    NSGraphicsContext.restoreGraphicsState()
    path.lineWidth = 1; rgb(0xffffff, 0.16).setStroke(); path.stroke()
    let m = rect(x + (mark.minX - part.minX) * k - 4, y + (mark.minY - part.minY) * k - 4, mark.width * k + 8, mark.height * k + 8)
    let ring = NSBezierPath(roundedRect: m, xRadius: min(m.height / 2, radius), yRadius: min(m.height / 2, radius)); ring.lineWidth = 2.5; accent.setStroke(); ring.stroke()
}

rgb(0x17171a).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
text("Sleep Free Space naar Apps", 0, 20, W, 28, .bold, ink, center: true)
text("Drag Free Space to Applications", 0, 56, W, 14, .regular, eng, center: true)

// Finder schrijft de namen onder de iconen altijd in het zwart als er een achtergrond is: een licht vlakje erachter
for x in [CGFloat(215), 545] { accent.setFill(); NSBezierPath(roundedRect: rect(x - 54, 211, 108, 23), xRadius: 11.5, yRadius: 11.5).fill() }

let arrow = NSBezierPath(); arrow.lineWidth = 7; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
let ay = H - 153
arrow.move(to: NSPoint(x: 325, y: ay)); arrow.line(to: NSPoint(x: 435, y: ay))
arrow.move(to: NSPoint(x: 415, y: ay + 20)); arrow.line(to: NSPoint(x: 435, y: ay)); arrow.line(to: NSPoint(x: 415, y: ay - 20))
accent.setStroke(); arrow.stroke()

rgb(0xffffff, 0.14).setFill(); rect(50, 256, W - 100, 1).fill()
text("De eerste keer houdt macOS de app tegen", 50, 264, W - 100, 18, .bold, ink)
text("Dat is normaal: Free Space is niet geregistreerd bij Apple. Je doet dit maar één keer.", 50, 289, W - 100, 12.5, .regular, dim)
text("macOS blocks the app the first time. That is normal: it is not registered with Apple. You only do this once.", 50, 306, W - 100, 12.5, .regular, eng)

text("1.  Open Free Space en klik op Gereed", 50, 333, 300, 13.5, .semibold, ink)
text("Open the app and click Done", 50, 351, 300, 12, .regular, eng)
shot("melding.png", part: NSRect(x: 0, y: 0, width: 516, height: 496), x: 70, y: 377, width: 184, radius: 22, mark: NSRect(x: 31, y: 412, width: 220, height: 56))

text("2.  Systeeminstellingen > Privacy en beveiliging: Open toch", 330, 333, 400, 13.5, .semibold, ink)
text("System Settings > Privacy & Security: Open Anyway", 330, 351, 400, 12, .regular, eng)
shot("instelling.png", part: NSRect(x: 0, y: 0, width: 948, height: 346), x: 330, y: 377, width: 380, radius: 12, mark: NSRect(x: 700, y: 172, width: 214, height: 48))
text("Scrol naar beneden tot Beveiliging. De knop blijft ongeveer een uur staan.", 330, 526, 420, 12, .regular, dim)
text("Scroll down to Security. The button stays for about an hour.", 330, 543, 420, 12, .regular, eng)

// zonder doorzichtigheidslaag bewaren
let flat = CGContext(data: nil, width: rep.pixelsWide, height: rep.pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
flat.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh))
let done = NSBitmapImageRep(cgImage: flat.makeImage()!); done.size = NSSize(width: W, height: H)
try! done.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
