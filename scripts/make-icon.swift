// Gera Resources/AppIcon.icns: moldura de tela com uma onda em degradê âmbar→laranja sobre fundo escuro.
// É o mesmo desenho do glifo da barra de menus (StatusMenu.glyph), em versão colorida e com brilho.
// Uso: swift scripts/make-icon.swift   (precisa de sips e iconutil, que vêm com o macOS)
import AppKit

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func gradient(_ a: CGColor, _ b: CGColor) -> CGGradient {
    CGGradient(colorsSpace: space, colors: [a, b] as CFArray, locations: [0, 1])!
}

// Fundo: quadrado arredondado na grade de ícones do macOS (824 px com margem de 100), escuro de cima para baixo.
let card = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.clip()
ctx.drawLinearGradient(gradient(color(0.035, 0.03, 0.035), color(0.13, 0.12, 0.14)),
                       start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
// Brilho âmbar suave atrás da onda.
ctx.drawRadialGradient(gradient(color(1, 0.55, 0.12, 0.18), color(1, 0.55, 0.12, 0)),
                       startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 512), endRadius: 380, options: [])

let paint = gradient(color(1, 0.80, 0.28), color(1, 0.45, 0.10)) // da esquerda para a direita

/// Traça `path` com o degradê, opacidade `alpha` e, se `glow` > 0, um brilho laranja em volta.
func stroke(_ path: CGPath, width: CGFloat, alpha: CGFloat, glow: CGFloat) {
    ctx.saveGState()
    ctx.setAlpha(alpha)
    if glow > 0 { ctx.setShadow(offset: .zero, blur: glow, color: color(1, 0.6, 0.15, 0.55)) }
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.addPath(path)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(paint, start: CGPoint(x: 260, y: 0), end: CGPoint(x: 764, y: 0), options: [])
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

/// Uma onda inteira (crista e vale), centrada em (cx, cy).
func wave(cx: CGFloat, cy: CGFloat, width: CGFloat, amplitude: CGFloat, phase: CGFloat = 0) -> CGPath {
    let path = CGMutablePath()
    for i in 0...200 {
        let t = CGFloat(i) / 200
        let p = CGPoint(x: cx - width / 2 + width * t, y: cy + amplitude * sin(2 * .pi * t + phase))
        i == 0 ? path.move(to: p) : path.addLine(to: p)
    }
    return path
}

// Moldura da tela (15 x 11 no glifo; aqui 600 x 460), o eco da onda embaixo e a onda principal.
stroke(CGPath(roundedRect: CGRect(x: 212, y: 282, width: 600, height: 460), cornerWidth: 78, cornerHeight: 78, transform: nil),
       width: 30, alpha: 0.92, glow: 36)
stroke(wave(cx: 512, cy: 392, width: 420, amplitude: 34, phase: 0.6), width: 22, alpha: 0.38, glow: 0)
stroke(wave(cx: 512, cy: 530, width: 440, amplitude: 92), width: 50, alpha: 1, glow: 60)

// 1024 px -> iconset (16…512 @1x/@2x) -> .icns
let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let master = iconset.appendingPathComponent("icon_512x512@2x.png")
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: master)

func run(_ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    try! p.run()
    p.waitUntilExit()
    precondition(p.terminationStatus == 0, "falhou: \(args.joined(separator: " "))")
}
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] where !(points == 512 && scale == 2) {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        run(["sips", "-z", "\(points * scale)", "\(points * scale)", master.path, "--out", iconset.appendingPathComponent(name).path])
    }
}
let resources = root.appendingPathComponent("Resources")
try? FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
run(["iconutil", "-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path])
try? FileManager.default.copyItem(at: master, to: resources.appendingPathComponent("AppIcon-1024.png"))
print("OK: Resources/AppIcon.icns")
