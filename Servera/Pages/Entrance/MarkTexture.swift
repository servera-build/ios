import CoreGraphics
import Metal
import SwiftUI

/// The mark as distances, made once from its path. The mark is two pieces with the S between them; for
/// every texel this holds how far either piece is and how far along the S it lies. The seam (where both
/// are equally far), the open S (where either is reached) and everything between come from that.
enum MarkTexture {
    /// The square covers this many radii of the mark's circle to each side.
    static let extent = 1.12
    private static let side = 640
    private static let radius = 12.4, middle = 16.0

    /// Distances are halved to fit between -1 and 1.
    static func make(_ device: MTLDevice) -> MTLTexture? {
        let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Snorm, width: side, height: side, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: kind) else { return nil }
        let data = texels()
        data.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: side * 8) }
        return texture
    }

    static func texels() -> [Int16] {
        let n = side, unit = 2 * extent / Double(n)
        let a = distance(MarkGeometry.halves[0]), b = distance(MarkGeometry.halves[1]), along = way()
        let m = Self.coarse
        var data = [Int16](repeating: 0, count: n * n * 4)
        data.withUnsafeMutableBufferPointer { out in
            a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in along.withUnsafeBufferPointer { along in
                for y in 0..<n {
                    let v = min(max((Double(y) + 0.5) / Double(n) * Double(m) - 0.5, 0), Double(m) - 1.01), row = Int(v), fy = v - Double(row)
                    for x in 0..<n {
                        let u = min(max((Double(x) + 0.5) / Double(n) * Double(m) - 0.5, 0), Double(m) - 1.01), column = Int(u), fx = u - Double(column)
                        let i = y * n + x, k = row * m + column
                        let t = Ease.mix(Ease.mix(along[k], along[k + 1], fx), Ease.mix(along[k + m], along[k + m + 1], fx), fy)
                        out[i * 4] = short(a[i] * unit / 2)
                        out[i * 4 + 1] = short(b[i] * unit / 2)
                        out[i * 4 + 2] = short(t)
                    }
                }
            } } }
        }
        return data
    }

    private static func short(_ x: Double) -> Int16 { Int16(min(1, max(-1, x)) * 32767) }

    /// How far each texel is from a piece, negative inside, in texels. It starts from how much of a texel
    /// the piece covers, not from whole texels.
    private static func distance(_ path: Path) -> [Double] {
        let n = side, far = 1e9
        var cover = [UInt8](repeating: 0, count: n * n)
        cover.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            let k = Double(n) / (2 * extent * radius)
            // Row 0 is the top, as the path has it.
            context.translateBy(x: 0, y: Double(n))
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: Double(n) / 2 - middle * k, y: Double(n) / 2 - middle * k)
            context.scaleBy(x: k, y: k)
            context.addPath(path.cgPath)
            context.setFillColor(gray: 1, alpha: 1)
            context.fillPath()
        }
        var outside = [Double](repeating: far, count: n * n), inside = [Double](repeating: 0, count: n * n)
        for i in 0..<(n * n) where cover[i] > 0 {
            let c = Double(cover[i]) / 255
            outside[i] = c >= 1 ? 0 : pow(max(0, 0.5 - c), 2)
            inside[i] = c >= 1 ? far : pow(max(0, c - 0.5), 2)
        }
        spread(&outside)
        spread(&inside)
        return zip(outside, inside).map { $0.squareRoot() - $1.squareRoot() }
    }

    /// The exact squared distance to the nearest texel with a value (Felzenszwalb and Huttenlocher), in place.
    private static func spread(_ f: inout [Double]) {
        let n = side
        var line = [Double](repeating: 0, count: n), out = line, z = [Double](repeating: 0, count: n + 1), v = [Int](repeating: 0, count: n)
        f.withUnsafeMutableBufferPointer { f in line.withUnsafeMutableBufferPointer { h in out.withUnsafeMutableBufferPointer { d in
            z.withUnsafeMutableBufferPointer { z in v.withUnsafeMutableBufferPointer { v in
                func pass(_ origin: Int, _ step: Int) {
                    for q in 0..<n { h[q] = f[origin + q * step] }
                    var k = 0
                    v[0] = 0
                    z[0] = -.infinity
                    z[1] = .infinity
                    for q in 1..<n {
                        var s = 0.0
                        while true {
                            let r = v[k]
                            s = (h[q] + Double(q * q) - h[r] - Double(r * r)) / Double(2 * q - 2 * r)
                            if s > z[k] || k == 0 { break }
                            k -= 1
                        }
                        if s > z[k] { k += 1 }
                        v[k] = q
                        z[k] = k == 0 ? -.infinity : s
                        z[k + 1] = .infinity
                    }
                    k = 0
                    for q in 0..<n {
                        while z[k + 1] < Double(q) { k += 1 }
                        let r = v[k]
                        d[q] = Double((q - r) * (q - r)) + h[r]
                    }
                    for q in 0..<n { f[origin + q * step] = d[q] }
                }
                for x in 0..<n { pass(x, n) }
                for y in 0..<n { pass(y * n, 1) }
            } }
        } } }
    }

    private static let coarse = 128

    /// How far along the S each point of a coarse grid lies, from the upper mouth (0) to the lower (1).
    private static func way() -> [Double] {
        var line: [CGPoint] = []
        let centre = MarkGeometry.centre
        for i in 0...300 {
            guard let end = centre.trimmedPath(from: 0, to: max(0.0001, Double(i) / 300)).currentPoint else { continue }
            let p = CGPoint(x: (end.x - middle) / radius, y: (end.y - middle) / radius)
            if p.x * p.x + p.y * p.y < 1.01 { line.append(p) }
        }
        if let first = line.first, let last = line.last, first.y > last.y { line.reverse() }
        let m = coarse
        var out = [Double](repeating: 0, count: m * m)
        for y in 0..<m {
            for x in 0..<m {
                let px = (Double(x) + 0.5) / Double(m) * 2 * extent - extent, py = (Double(y) + 0.5) / Double(m) * 2 * extent - extent
                var best = Double.infinity, at = 0
                for (i, p) in line.enumerated() {
                    let d = (p.x - px) * (p.x - px) + (p.y - py) * (p.y - py)
                    if d < best { (best, at) = (d, i) }
                }
                out[y * m + x] = Double(at) / Double(max(line.count - 1, 1))
            }
        }
        return out
    }
}
