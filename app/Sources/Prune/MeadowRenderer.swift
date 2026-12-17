import CoreGraphics
import Foundation

/// What the meadow should look like right now. All values ease towards targets in MeadowView.
struct MeadowState: Equatable {
    /// Seconds. Drives sway and pollen.
    var time = 0.0
    /// 0 = sparse, 1 = overgrown.
    var growth = 0.45
    /// 0–1 while images hover over the window.
    var hover = 0.0
    /// How many flowers are up. Fractions are a flower mid-bloom.
    var bloom = 5.0
}

/// Draws the meadow one hard-edged pixel at a time into a tiny image, which the
/// view then scales up by a whole number. Everything is deterministic: the same
/// state and size always give the same picture.
struct MeadowRenderer {
    typealias Colour = UInt32

    static func rgb(_ hex: UInt32) -> Colour {
        0xFF00_0000 | (hex & 0xFF) << 16 | (hex & 0xFF00) | (hex >> 16 & 0xFF)
    }

    private enum Paint {
        static let dusk = [0x4B2638, 0x5A2E42, 0x6C384C, 0x5C2F44, 0x472338, 0x371B2C, 0x2A1521].map { rgb($0) }
        static let light = rgb(0xFFE9B8)
        static let halo = rgb(0x7B5433)
        static let haloFar = rgb(0x5E3A38)
        static let grass = [0x55701F, 0x7C9A22, 0xA3BF28, 0xC3DA2E, 0xDCEE4C].map { rgb($0) }
        static let blade = [0x5F7D1F, 0x86A524, 0xB4CF2C, 0xE9F77A].map { rgb($0) }
        static let leafBack = [0x2C1F22, 0x3A2C22].map { rgb($0) }
        static let leafMid = [0x3B4218, 0x515C1D].map { rgb($0) }
        static let leafFront = [0x3F5218, 0x5E7A1E, 0x86A524].map { rgb($0) }
        static let petals: [[Colour]] = [[0x8E2F4F, 0xC9537A], [0xB23E5C, 0xF08AA0], [0x7A2C5E, 0xB95A9C], [0xE9D9C8, 0xFFF6E6]].map { $0.map { rgb($0) } }
        static let heart = rgb(0xFFC247)
        static let stem = rgb(0x4B661B)
        static let pollen = [0xF2B84B, 0xFFE08A].map { rgb($0) }
    }

    private struct Pool {
        var x: Double, y: Double, rx: Double, ry: Double
    }

    let width: Int
    let height: Int
    private var pixels: [Colour]

    static func image(width: Int, height: Int, state: MeadowState) -> CGImage? {
        guard width > 8, height > 8 else { return nil }
        var r = MeadowRenderer(width: width, height: height)
        r.paint(state)
        return r.image()
    }

    private init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = Array(repeating: Paint.dusk[6], count: width * height)
    }

    private func image() -> CGImage? {
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }

    // MARK: Scene

    private mutating func paint(_ s: MeadowState) {
        let (w, h) = (Double(width), Double(height))
        let strip = h < 70
        let pulse = s.hover * (1 + 0.03 * sin(s.time * 5))

        let main: Pool
        if strip {
            main = Pool(x: w * 0.74, y: h * 0.80, rx: w * 0.23 + 10 * pulse, ry: h * 0.40 + 3 * pulse)
        } else {
            let rx = min(w * 0.37, h * 0.82) * (0.94 + 0.06 * s.growth) + 14 * pulse
            main = Pool(x: w * 0.5, y: h * 0.50, rx: rx, ry: rx * 0.31 + 2 * pulse)
        }

        backdrop(strip: strip)
        beams(towards: main, strength: 0.16 + 0.10 * pulse, time: s.time)
        if !strip {
            // Smaller pools wander off into the distance.
            for (i, t) in [0.16, 0.30, 0.50].enumerated() {
                let y = h * (0.10 + 0.5 * t * t + 0.10 * t)
                let drift = [4.0, -7.0, 10.0][i] * (w / 250)
                pool(Pool(x: w * 0.5 + drift, y: y, rx: main.rx * (0.10 + t * 0.52), ry: main.ry * (0.07 + t * 0.34)), glow: 0.6, seed: i + 5)
            }
            ferns(time: s.time, back: true)
        }
        pool(main, glow: 1 + 0.35 * pulse, seed: 1)
        plants(in: main, s, strip: strip)
        if !strip { ferns(time: s.time, back: false) }
        pollen(around: main, s, strip: strip)
    }

    /// Dusky plum, banded and dithered from a warm middle down to the window's own background.
    private mutating func backdrop(strip: Bool) {
        let stops: [(Double, Int)] = strip ? [(0, 4), (0.45, 5), (1, 6)] : [(0, 0), (0.12, 2), (0.34, 3), (0.60, 4), (0.80, 5), (0.97, 6)]
        for y in 0..<height {
            let t = Double(y) / Double(height - 1)
            let i = stops.lastIndex { $0.0 <= t } ?? 0
            let next = min(i + 1, stops.count - 1)
            let along = next == i ? 0 : (t - stops[i].0) / (stops[next].0 - stops[i].0)
            let mix = (along - 0.5) * 2.2 + 0.5 // flat bands with a short dithered seam between them
            for x in 0..<width {
                pixels[y * width + x] = Paint.dusk[mix > Self.bayer(x, y) ? stops[next].1 : stops[i].1]
            }
        }
    }

    /// Late sun slanting in from the upper right.
    private mutating func beams(towards p: Pool, strength: Double, time: Double) {
        let slope = 0.95
        for (offset, size) in [(-0.62, 0.20), (-0.18, 0.30), (0.34, 0.22)] {
            let centre = p.x + offset * p.rx
            for y in 0..<min(height, Int(p.y + p.ry * 0.5)) {
                let fade = strength * (0.75 + 0.25 * sin(time * 0.5 + offset * 9))
                let mid = centre + (p.y - Double(y)) * slope
                let half = p.rx * size * (0.55 + 0.45 * Double(y) / p.y)
                for x in max(0, Int(mid - half))..<max(max(0, Int(mid - half)), min(width, Int(mid + half))) {
                    let edge = 1 - abs(Double(x) - mid) / half
                    let level = edge > 0.35 ? fade : (edge / 0.35 > Self.bayer(x, y) ? fade : 0)
                    if level > 0 { blend(x, y, Paint.light, level) }
                }
            }
        }
    }

    private mutating func pool(_ p: Pool, glow: Double, seed: Int) {
        let reach = 1.42
        for y in max(0, Int(p.y - p.ry * reach) - 1)..<max(1, min(height, Int(p.y + p.ry * reach) + 2)) {
            for x in max(0, Int(p.x - p.rx * reach) - 1)..<max(1, min(width, Int(p.x + p.rx * reach) + 2)) {
                let (dx, dy) = ((Double(x) + 0.5 - p.x) / p.rx, (Double(y) + 0.5 - p.y) / p.ry)
                // A ragged rim: the same wobble for every pixel in a small clump.
                let wobble = (Self.noise(x / 2, y, seed) - 0.5) * min(0.10, 2.2 / p.ry)
                let d = (dx * dx + dy * dy).squareRoot() + wobble
                if d < 1 {
                    let texture = (Self.noise(x / 5, y / 2, seed + 9) - 0.5) * 0.34 + (Self.noise(x / 2, y, seed + 4) - 0.5) * 0.16
                    // Brightest a little right of centre, where the sun lands.
                    let lit = 1 - ((dx - 0.18) * (dx - 0.18) + (dy + 0.10) * (dy + 0.10)).squareRoot()
                    let level = (lit * 1.5 + 1.75 + texture * 3) * min(glow, 1.25)
                    let step = Int(level) + (level.truncatingRemainder(dividingBy: 1) > 0.35 + 0.5 * Self.bayer(x, y) ? 1 : 0)
                    pixels[y * width + x] = Paint.grass[min(max(step, d > 0.955 ? 0 : 1), 4)]
                } else if d < 1.14 {
                    blend(x, y, Paint.halo, 0.75 * min(glow, 1.2))
                } else if d < reach, (reach - d) / (reach - 1.14) > Self.bayer(x, y) * 1.1 {
                    blend(x, y, Paint.haloFar, 0.55 * min(glow, 1.2))
                }
            }
        }
    }

    /// Grass blades and flowers, drawn back to front so nearer ones overlap.
    private mutating func plants(in p: Pool, _ s: MeadowState, strip: Bool) {
        enum Plant { case blade(Int), flower(Int, Double) }
        var plants: [(x: Int, y: Int, plant: Plant)] = []

        let density = p.rx * p.ry * Double.pi / 15
        for i in 0..<Int(density * (0.30 + 0.70 * min(max(s.growth, 0), 1))) {
            let (a, r) = (Self.noise(i, 1, 71) * 2 * .pi, Self.noise(i, 2, 72).squareRoot())
            // Extra blades crowd the rim to break up the outline.
            let rim = i % 3 == 0 ? 0.90 + 0.12 * r : r
            plants.append((Int(p.x + cos(a) * rim * p.rx), Int(p.y + sin(a) * rim * p.ry), .blade(i)))
        }
        for i in 0..<Int(s.bloom.rounded(.up)) {
            // The R2 sequence scatters points evenly however many there are.
            let a = (0.5 + Double(i + 1) * 0.7548776662).truncatingRemainder(dividingBy: 1)
            let b = (0.5 + Double(i + 1) * 0.5698402910).truncatingRemainder(dividingBy: 1)
            let (angle, r) = (a * 2 * .pi, b.squareRoot() * 0.86)
            plants.append((Int(p.x + cos(angle) * r * p.rx), Int(p.y + sin(angle) * r * p.ry) + 1, .flower(i, min(1, s.bloom - Double(i)))))
        }
        plants.sort { ($0.y, $0.x) < ($1.y, $1.x) }

        for item in plants {
            let breeze = sin(s.time * 1.6 + Double(item.x) * 0.09 + Double(item.y) * 0.05)
            switch item.plant {
            case .blade(let i):
                let tall = 2 + Int(Self.noise(i, 3, 73) * (strip ? 3 : 3.6) + s.growth * 1.4)
                let shade = Int(Self.noise(i, 4, 74) * 3.99)
                for step in 0..<tall {
                    let lean = step >= tall - 1 && breeze > 0.35 ? 1 : (step >= tall - 1 && breeze < -0.55 ? -1 : 0)
                    set(item.x + lean, item.y - step, Paint.blade[step == 0 ? max(0, shade - 1) : shade])
                }
            case .flower(let i, let age):
                flower(i, x: item.x, y: item.y, age: age, lean: breeze > 0.5 ? 1 : 0, large: !strip)
            }
        }
    }

    /// Four-petalled, seen from above. `b` is lit petal, `a` is shaded, `h` the heart.
    private static let blossom = [
        "bb...bb",
        "bbb.bbb",
        ".bbabb.",
        "..aha..",
        ".bbabb.",
        "aab.baa",
        "aa...aa",
    ].map(Array.init)

    private mutating func flower(_ i: Int, x: Int, y: Int, age: Double, lean: Int, large: Bool) {
        let tall = Int((4 + Self.noise(i, 5, 80) * 4 + (large ? 3 : 0)) * min(1, age * 1.6))
        for step in 0..<max(1, tall) { set(x, y - step, Paint.stem) }
        if tall > 3 { set(x + (i % 2 == 0 ? 1 : -1), y - 2, Paint.stem) }
        let (fx, fy) = (x + lean, y - max(1, tall))
        let petal = Paint.petals[Int(Self.noise(i, 6, 81) * 3.99)]
        if age < 0.55 {
            set(fx, fy, petal[0])
            set(fx, fy - 1, petal[1])
            return
        }
        if large, i % 5 != 4, age > 0.8 {
            for (row, line) in Self.blossom.enumerated() {
                for (column, mark) in line.enumerated() where mark != "." {
                    set(fx + column - 3, fy + row - 3, mark == "h" ? Paint.heart : petal[mark == "a" ? 0 : 1])
                }
            }
            return
        }
        let wide = i % 3 != 0
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
            set(fx + dx, fy + dy, petal[dy > 0 ? 0 : 1])
            if wide, age > 0.85 { set(fx + dx * 2, fy + dy * 2, petal[0]) }
        }
        if wide, age > 0.85 {
            for (dx, dy) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] { set(fx + dx, fy + dy, petal[dy > 0 ? 0 : 1]) }
        }
        set(fx, fy, Paint.heart)
    }

    /// Fronds leaning in from the corners, like peering out from under a hedge.
    private mutating func ferns(time: Double, back: Bool) {
        let (w, h) = (Double(width), Double(height))
        let size = min(w * 0.34, h * 0.72)
        let fronds: [(x: Double, y: Double, angle: Double, length: Double)] = back
            ? [(-0.02, 0.72, -0.95, 0.95), (1.02, 0.70, -2.20, 0.95), (-0.03, 0.30, -0.10, 0.62), (1.03, 0.34, -3.06, 0.58), (0.10, -0.06, 0.95, 0.46), (0.91, -0.06, 2.2, 0.42)]
            : [(-0.03, 0.98, -0.62, 0.94), (1.03, 0.96, -2.54, 0.94), (-0.03, 0.86, -1.22, 0.70), (1.02, 0.88, -1.92, 0.62), (-0.02, 0.06, 0.42, 0.52), (1.02, 0.02, 2.66, 0.54)]
        for (i, f) in fronds.enumerated() {
            let paint = back ? Paint.leafBack : (i < 2 ? Paint.leafFront : Paint.leafMid)
            frond(x: f.x * w, y: f.y * h, angle: f.angle + 0.025 * sin(time * 0.7 + Double(i) * 1.7), length: f.length * size, paint: paint, flip: i % 2 == 1)
        }
    }

    private mutating func frond(x: Double, y: Double, angle: Double, length: Double, paint: [Colour], flip: Bool) {
        var (px, py, a) = (x, y, angle)
        let steps = max(6, Int(length))
        let curl = (flip ? -1.0 : 1.0) * 0.9 / Double(steps)
        let gap = max(4, Int((length * 0.085).rounded())) // daylight between leaflets is what makes it read as a fern
        for i in 0..<steps {
            let t = Double(i) / Double(steps)
            px += cos(a)
            py += sin(a)
            a += curl * (0.4 + 1.2 * t)
            if i % gap == gap / 2, i < steps - 2 {
                let leaf = length * 0.34 * sin(.pi * (0.16 + 0.80 * t)) + 1.5
                for side in [-1.0, 1.0] { leaflet(x: px, y: py, angle: a + side * 0.92, length: leaf, paint: paint, bright: side < 0) }
            }
            set(Int(px.rounded()), Int(py.rounded()), paint[0])
        }
    }

    private mutating func leaflet(x: Double, y: Double, angle: Double, length: Double, paint: [Colour], bright: Bool) {
        let (dx, dy) = (cos(angle), sin(angle))
        for i in 0..<Int(length) {
            let t = Double(i) / length
            let half = max(0.5, length * 0.095 * sin(.pi * min(1, t * 0.85 + 0.15)))
            let (cx, cy) = (x + dx * Double(i), y + dy * Double(i))
            var o = -half
            while o <= half {
                let tone = (o < 0) == bright ? paint.count - 1 : max(0, paint.count - 2)
                set(Int((cx - dy * o).rounded()), Int((cy + dx * o).rounded()), paint[tone])
                o += 0.7
            }
        }
    }

    private mutating func pollen(around p: Pool, _ s: MeadowState, strip: Bool) {
        let (w, h) = (Double(width), Double(height))
        for i in 0..<(strip ? 12 : 26) {
            let speed = 1.2 + Self.noise(i, 1, 90) * 2.2
            let span = h * 0.95
            let rise = (Self.noise(i, 2, 91) * span + s.time * speed).truncatingRemainder(dividingBy: span)
            let spread = strip ? p.rx * 1.3 : w * 0.46
            let x = p.x + (Self.noise(i, 3, 92) - 0.5) * 2 * spread + sin(s.time * 0.5 + Double(i)) * 3
            let y = h * 0.92 - rise
            let glint = 0.45 + 0.55 * abs(sin(s.time * 0.8 + Double(i) * 2.1))
            let (px, py) = (Int(x), Int(y))
            if i % 6 == 0 {
                for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] { blend(px + dx, py + dy, Paint.pollen[0], glint) }
                for (dx, dy) in [(-1, 0), (-1, 1), (2, 0), (2, 1), (0, -1), (1, -1), (0, 2), (1, 2)] { blend(px + dx, py + dy, Paint.pollen[0], glint * 0.35) }
            } else {
                blend(px, py, Paint.pollen[i % 2], glint)
            }
        }
    }

    // MARK: Pixels

    private mutating func set(_ x: Int, _ y: Int, _ c: Colour) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        pixels[y * width + x] = c
    }

    private mutating func blend(_ x: Int, _ y: Int, _ c: Colour, _ amount: Double) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        let old = pixels[y * width + x]
        let k = UInt32(min(max(amount, 0), 1) * 256)
        var out: Colour = 0xFF00_0000
        for shift in [UInt32(0), 8, 16] {
            let (a, b) = (old >> shift & 0xFF, c >> shift & 0xFF)
            out |= ((a * (256 - k) + b * k) >> 8) << shift
        }
        pixels[y * width + x] = out
    }

    private static let matrix: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }
    private static func bayer(_ x: Int, _ y: Int) -> Double { matrix[(y & 3) * 4 + (x & 3)] }

    /// Repeatable 0–1 noise.
    private static func noise(_ x: Int, _ y: Int, _ seed: Int) -> Double {
        var n = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263 &+ seed &* 974_634_541)
        n = (n ^ (n >> 13)) &* 1_274_126_177
        return Double((n ^ (n >> 16)) & 0xFFFF) / 65536
    }
}
