// Draws the Mak 7 icon: a 7 cut from clear plastic, pushed down on its free end,
// seen between two crossed polarising filters.
//
// Engineers test shapes this way: the colours show where the material is strained.
// Nothing is painted by hand. The strain is solved, then turned into light.
//
// Run:  swiftc -O icon/icon.swift -o build/icon && build/icon icon/Mak7.icns
import AppKit
import SwiftUI

let size = 1024, cell = 4, n = size / cell, nodes = n + 1

// MARK: The shape

let seven: CGPath = {
    let corners = [(246, 236), (790, 236), (790, 384), (562, 800), (372, 800), (610, 394), (246, 394)]
        .map { CGPoint(x: $0.0, y: $0.1) }
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 500, y: 236))
    for i in 1...corners.count {
        path.addArc(tangent1End: corners[i % corners.count], tangent2End: corners[(i + 1) % corners.count], radius: 20)
    }
    path.closeSubpath()
    return path
}()

/// How much of each cell the 7 covers, from 0 to 1. Row 0 is the top.
let cover: [Double] = {
    var bytes = [UInt8](repeating: 0, count: n * n)
    let context = CGContext(data: &bytes, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    context.translateBy(x: 0, y: CGFloat(n))
    context.scaleBy(x: 1 / CGFloat(cell), y: -1 / CGFloat(cell))
    context.setFillColor(gray: 1, alpha: 1)
    context.addPath(seven)
    context.fillPath()
    context.flush()
    return bytes.map { Double($0) / 255 }
}()

// MARK: The strain (finite elements, one square per cell)

let poisson = 0.35
/// Stress from strain, for a thin plate.
let plate = [[1, poisson, 0], [poisson, 1, 0], [0, 0, (1 - poisson) / 2]].map { $0.map { $0 / (1 - poisson * poisson) } }

/// Strain at (x, y) inside a cell, from the moves of its four corners.
func strain(_ x: Double, _ y: Double) -> [[Double]] {
    let dx = [-(1 - y), 1 - y, y, -y], dy = [-(1 - x), -x, x, 1 - x]
    var rows = [[Double]](repeating: [Double](repeating: 0, count: 8), count: 3)
    for i in 0..<4 {
        rows[0][2 * i] = dx[i]; rows[1][2 * i + 1] = dy[i]
        rows[2][2 * i] = dy[i]; rows[2][2 * i + 1] = dx[i]
    }
    return rows
}

func stress(_ x: Double, _ y: Double) -> [[Double]] {
    let b = strain(x, y)
    return plate.map { row in (0..<8).map { j in (0..<3).reduce(0) { $0 + row[$1] * b[$1][j] } } }
}

/// Forces on the corners of one full cell for each corner move.
let stiffness: [Double] = {
    let gauss = [0.5 - 0.5 / 3.0.squareRoot(), 0.5 + 0.5 / 3.0.squareRoot()]
    var k = [Double](repeating: 0, count: 64)
    for x in gauss { for y in gauss {
        let b = strain(x, y), s = stress(x, y)
        for i in 0..<8 { for j in 0..<8 { for r in 0..<3 { k[i * 8 + j] += b[r][i] * s[r][j] / 4 } } }
    } }
    return k
}()

let cells = (0..<n * n).filter { cover[$0] > 0.02 }
/// The eight unknowns (two per corner) of a cell.
func unknowns(_ c: Int) -> [Int] {
    let x = c % n, y = c / n
    return [y * nodes + x, y * nodes + x + 1, (y + 1) * nodes + x + 1, (y + 1) * nodes + x].flatMap { [2 * $0, 2 * $0 + 1] }
}
let links = cells.map(unknowns)

/// The moves of every node: the foot is held, the free end is pushed down.
func solve() -> [Double] {
    let rows = (0..<n).filter { y in (0..<n).contains { cover[y * n + $0] > 0.6 } }
    let top = rows.first! + 1, foot = rows.last! + 1
    var free = [Bool](repeating: false, count: 2 * nodes * nodes)
    for l in links { for u in l { free[u] = true } }
    for x in 0..<nodes { free[2 * (foot * nodes + x)] = false; free[2 * (foot * nodes + x) + 1] = false }

    var force = [Double](repeating: 0, count: free.count)
    let edge = (0..<n).filter { cover[top * n + $0] > 0.5 }
    for x in edge.prefix(edge.count / 3) { force[2 * (top * nodes + x) + 1] = 1 }

    func apply(_ v: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: v.count)
        for (c, l) in zip(cells, links) {
            for i in 0..<8 where free[l[i]] {
                var sum = 0.0
                for j in 0..<8 { sum += stiffness[i * 8 + j] * v[l[j]] }
                out[l[i]] += cover[c] * sum
            }
        }
        return out
    }
    // Conjugate gradient, scaled by the diagonal.
    var diagonal = [Double](repeating: 0, count: free.count)
    for (c, l) in zip(cells, links) { for i in 0..<8 { diagonal[l[i]] += cover[c] * stiffness[i * 9] } }
    func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
    func scaled(_ r: [Double]) -> [Double] { r.indices.map { free[$0] ? r[$0] / diagonal[$0] : 0 } }

    var moves = [Double](repeating: 0, count: free.count)
    var rest = force.indices.map { free[$0] ? force[$0] : 0 }
    var z = scaled(rest), direction = z, energy = dot(rest, z)
    let goal = dot(rest, rest) * 1e-16
    for _ in 0..<20_000 {
        let pushed = apply(direction), step = energy / dot(direction, pushed)
        for i in moves.indices { moves[i] += step * direction[i]; rest[i] -= step * pushed[i] }
        if dot(rest, rest) < goal { return moves }
        z = scaled(rest)
        let next = dot(rest, z)
        for i in direction.indices { direction[i] = z[i] + next / energy * direction[i] }
        energy = next
    }
    fatalError("The strain did not settle.")
}

/// What the filters reveal: the difference between the two main stresses, at each node.
let difference: [Double] = {
    let moves = solve(), s = stress(0.5, 0.5)
    var sum = [Double](repeating: 0, count: nodes * nodes), count = sum
    for (c, l) in zip(cells, links) where cover[c] > 0.97 {
        let t = s.map { row in (0..<8).reduce(0) { $0 + row[$1] * moves[l[$1]] } }
        let value = hypot(t[0] - t[1], 2 * t[2])
        for i in stride(from: 0, to: 8, by: 2) { sum[l[i] / 2] += value; count[l[i] / 2] += 1 }
    }
    // Carry the edge values outward, so the rim keeps its colour.
    for _ in 0..<6 {
        let (oldSum, oldCount) = (sum, count)
        for y in 1..<nodes - 1 { for x in 1..<nodes - 1 where oldCount[y * nodes + x] == 0 {
            for dy in -1...1 { for dx in -1...1 {
                let i = (y + dy) * nodes + x + dx
                if oldCount[i] > 0 { sum[y * nodes + x] += oldSum[i] / oldCount[i]; count[y * nodes + x] += 1 }
            } }
        } }
    }
    return zip(sum, count).map { $1 > 0 ? $0 / $1 : 0 }
}()

// MARK: The light

/// Colour of white light after the filters, when green light is delayed by `waves` wavelengths.
func colour(_ waves: Double) -> [Double] {
    var x = 0.0, y = 0.0, z = 0.0, white = 0.0
    for wavelength in stride(from: 400.0, to: 700, by: 10) {
        func eye(_ centre: Double, _ width: Double, _ height: Double) -> Double {
            height * exp(-0.5 * pow((wavelength - centre) / width, 2))
        }
        let light = pow(sin(.pi * waves * 550 / wavelength), 2), green = eye(556, 46, 1)
        x += light * (eye(600, 38, 1.06) + eye(446, 19, 0.36))
        y += light * green
        z += light * eye(449, 22, 1.78)
        white += green
    }
    (x, y, z) = (x / white, y / white, z / white)
    return [3.24 * x - 1.54 * y - 0.5 * z, -0.97 * x + 1.88 * y + 0.04 * z, 0.06 * x - 0.2 * y + 1.06 * z]
        .map { 0.1 + 0.9 * pow(min(max($0, 0), 1), 1 / 2.2) }  // the plastic itself is never fully black
}

/// Smooth value between nodes.
func sample(_ px: Int, _ py: Int) -> Double {
    func weights(_ t: Double) -> [Double] {  // cubic B-spline
        [pow(1 - t, 3), 3 * t * t * t - 6 * t * t + 4, -3 * t * t * t + 3 * t * t + 3 * t + 1, t * t * t].map { $0 / 6 }
    }
    let x = (Double(px) + 0.5) / Double(cell), y = (Double(py) + 0.5) / Double(cell)
    let wx = weights(x - floor(x)), wy = weights(y - floor(y))
    var sum = 0.0
    for j in 0..<4 { for i in 0..<4 {
        let nx = min(max(Int(x) + i - 1, 0), n), ny = min(max(Int(y) + j - 1, 0), n)
        sum += wx[i] * wy[j] * difference[ny * nodes + nx]
    } }
    return sum
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let plastic: CGImage = {
    let inside = cells.filter { cover[$0] > 0.97 }.map { difference[$0 / n * nodes + $0 % n] }.sorted()
    let strong = inside[inside.count * 99 / 100]
    var bytes = [UInt8](repeating: 255, count: size * size * 4)
    for y in 0..<size { for x in 0..<size {
        for (i, c) in colour(sample(x, y) / strong * 1.6).enumerated() { bytes[(y * size + x) * 4 + i] = UInt8((c * 255).rounded()) }
    } }
    return CGContext(data: &bytes, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: srgb,
                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
}()

func icon(_ pixels: Int) -> Data {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / CGFloat(size)
    context.interpolationQuality = .high
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    // Apple's grid: an 824 point tile, centred.
    context.addPath(RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath)
    context.setFillColor(CGColor(srgbRed: 0.063, green: 0.067, blue: 0.075, alpha: 1))
    context.fillPath()
    context.addPath(seven)
    context.clip()
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: 1, y: -1)
    context.draw(plastic, in: CGRect(x: 0, y: 0, width: size, height: size))
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appending(path: "Mak7-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try icon(points).write(to: set.appending(path: "icon_\(points)x\(points).png"))
    try icon(points * 2).write(to: set.appending(path: "icon_\(points)x\(points)@2x.png"))
}
let iconutil = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", output.path])
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(iconutil.terminationStatus)
