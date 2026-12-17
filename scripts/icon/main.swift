// Draws Prune's icon: a sprout in a pool of light, on a 32×32 pixel grid.
// Usage: icon <output.iconset>
import AppKit

let grid = 32
typealias RGB = (Double, Double, Double)
func hex(_ h: Int) -> RGB { (Double(h >> 16 & 255) / 255, Double(h >> 8 & 255) / 255, Double(h & 255) / 255) }
var pixels = [RGB](repeating: hex(0x4B2638), count: grid * grid)
func set(_ x: Int, _ y: Int, _ c: RGB) { if x >= 0, y >= 0, x < grid, y < grid { pixels[y * grid + x] = c } }

// Dusk, lighter in the middle, with one slanting beam.
let dusk = [0x53293D, 0x6C384C, 0x7A4256, 0x6C384C, 0x53293D, 0x3D1F30].map(hex)
for y in 0..<grid {
    for x in 0..<grid {
        set(x, y, dusk[min(y * dusk.count / grid, dusk.count - 1)])
        let beam = Double(x) - (25 - Double(y) * 0.62)
        if abs(beam) < 4.5, y < 27 { let c = pixels[y * grid + x]; set(x, y, (c.0 * 0.80 + 0.20, c.1 * 0.80 + 0.18, c.2 * 0.80 + 0.13)) }
    }
}
// The pool.
for y in 0..<grid {
    for x in 0..<grid {
        let (dx, dy) = ((Double(x) + 0.5 - 16) / 12.5, (Double(y) + 0.5 - 25.5) / 4.2)
        let d = dx * dx + dy * dy
        if d < 0.35 { set(x, y, hex(0xC3DA2E)) } else if d < 0.8 { set(x, y, hex(0xA3BF28)) } else if d < 1 { set(x, y, hex(0x7C9A22)) } else if d < 1.35 { set(x, y, hex(0x7B5433)) }
    }
}
for (x, y) in [(6, 23), (9, 21), (12, 22), (21, 22), (24, 21), (26, 23), (10, 22), (23, 22)] { set(x, y, hex(0xA3BF28)) }
// The sprout.
func leaf(from a: (Double, Double), angle: Double, length: Double, width: Double, lit: Int, shade: Int) {
    for y in 0..<grid {
        for x in 0..<grid {
            let (px, py) = (Double(x) + 0.5 - a.0, Double(y) + 0.5 - a.1)
            let along = (px * cos(angle) + py * sin(angle)) / length
            let across = -px * sin(angle) + py * cos(angle)
            guard along > 0, along < 1 else { continue }
            let half = width * pow(sin(.pi * pow(along, 0.8)), 0.8)
            if abs(across) < half { set(x, y, abs(across) < 0.5 && along < 0.85 ? hex(0x55701F) : hex((across < 0) == (cos(angle) > 0) ? lit : shade)) }
        }
    }
}
for y in 13...25 { set(15, y, hex(0x4B661B)); set(16, y, hex(0x7C9A22)) }
leaf(from: (15.5, 17), angle: -2.45, length: 14.5, width: 4.6, lit: 0xC3DA2E, shade: 0x86A524)
leaf(from: (16, 14.5), angle: -0.75, length: 14, width: 4.6, lit: 0xE9F77A, shade: 0xB4CF2C)
for (x, y) in [(5, 18), (26, 15), (22, 18)] { set(x, y, hex(0xFFC247)) }
for (x, y) in [(9, 25), (22, 26)] { for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] { set(x + dx, y + dy, hex(0xF08AA0)) }; set(x, y, hex(0xFFC247)) }

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let master = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let side = 832.0, inset = (1024 - side) / 2, cell = side / Double(grid)
let shape = CGPath(roundedRect: CGRect(x: inset, y: inset, width: side, height: side), cornerWidth: 188, cornerHeight: 188, transform: nil)
master.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.35))
master.addPath(shape); master.setFillColor(CGColor(red: 0.2, green: 0.1, blue: 0.15, alpha: 1)); master.fillPath()
master.setShadow(offset: .zero, blur: 0, color: nil)
master.addPath(shape); master.clip()
master.setShouldAntialias(false)
for y in 0..<grid {
    for x in 0..<grid {
        let c = pixels[y * grid + x]
        master.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
        master.fill(CGRect(x: inset + Double(x) * cell, y: 1024 - inset - Double(y + 1) * cell, width: cell, height: cell))
    }
}
let art = master.makeImage()!
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = points * scale
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        c.draw(art, in: CGRect(x: 0, y: 0, width: n, height: n))
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}

// Optional: icons for the website. Usage: icon <output.iconset> --web <folder>
if let flag = CommandLine.arguments.firstIndex(of: "--web"), flag + 1 < CommandLine.arguments.count {
    let web = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
    func png(_ n: Int, bleed: Bool, artShare: Double = 1) -> Data {
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setShouldAntialias(false)
        if bleed {
            // Square, edge to edge: phones and launchers cut their own shape.
            let edge = dusk.last!
            c.setFillColor(CGColor(srgbRed: edge.0, green: edge.1, blue: edge.2, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: n, height: n))
            let size = Double(n) * artShare, origin = (Double(n) - size) / 2, cell = size / Double(grid)
            for y in 0..<grid {
                for x in 0..<grid {
                    let p = pixels[y * grid + x]
                    c.setFillColor(CGColor(srgbRed: p.0, green: p.1, blue: p.2, alpha: 1))
                    c.fill(CGRect(x: origin + Double(x) * cell, y: Double(n) - origin - Double(y + 1) * cell, width: cell + 0.5, height: cell + 0.5))
                }
            }
        } else {
            c.interpolationQuality = .high
            c.draw(art, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    }
    try png(180, bleed: true).write(to: web.appendingPathComponent("apple-touch-icon.png"))
    try png(192, bleed: false).write(to: web.appendingPathComponent("icon-192.png"))
    try png(512, bleed: false).write(to: web.appendingPathComponent("icon-512.png"))
    try png(512, bleed: true, artShare: 0.8).write(to: web.appendingPathComponent("icon-maskable-512.png"))

    // favicon.ico holding 32 and 48 pixel PNGs.
    let sizes = [32, 48], images = sizes.map { png($0, bleed: false) }
    var ico = Data([0, 0, 1, 0, UInt8(sizes.count), 0])
    var offset = 6 + 16 * sizes.count
    func le32(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24 & 255)] }
    for (n, image) in zip(sizes, images) {
        ico.append(contentsOf: [UInt8(n), UInt8(n), 0, 0, 1, 0, 32, 0] + le32(image.count) + le32(offset))
        offset += image.count
    }
    images.forEach { ico.append($0) }
    try ico.write(to: web.appendingPathComponent("favicon.ico"))

    // favicon.svg: the same 32×32 pixels, one rect per run of a colour, in a rounded square.
    func hexString(_ p: RGB) -> String { String(format: "#%02x%02x%02x", Int((p.0 * 255).rounded()), Int((p.1 * 255).rounded()), Int((p.2 * 255).rounded())) }
    var rects = ""
    for y in 0..<grid {
        var x = 0
        while x < grid {
            let colour = hexString(pixels[y * grid + x])
            var run = 1
            while x + run < grid, hexString(pixels[y * grid + x + run]) == colour { run += 1 }
            rects += "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(run)\" height=\"1\" fill=\"\(colour)\"/>"
            x += run
        }
    }
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" shape-rendering="crispEdges"><clipPath id="c"><rect width="32" height="32" rx="7.2"/></clipPath><g clip-path="url(#c)">\(rects)</g></svg>

    """
    try svg.write(to: web.appendingPathComponent("favicon.svg"), atomically: true, encoding: .utf8)
}
