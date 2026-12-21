import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Transparent text only. Source features are always WGS84. Each anchor is
/// projected separately; one offset for a whole tile would fail at a border.
public enum SatelliteNameTile {
    struct Symbol {
        let text: String
        let at: CGPoint
        let angle, size: CGFloat
        let priority: Int
    }

    public static func parents(for tile: RailTile, datum: MapAlignment) -> [RailTile] {
        guard (0...19).contains(tile.z), (0..<(1 << tile.z)).contains(tile.x),
              (0..<(1 << tile.z)).contains(tile.y) else { return [] }
        let z = min(tile.z, 14), shift = tile.z - z
        let own = RailTile(z: z, x: tile.x >> shift, y: tile.y >> shift)
        let b = tile.bounds
        guard datum != .wgs84, b.east >= 72, b.west <= 136, b.north >= 0, b.south <= 56 else { return [own] }
        // Search both domains, including a margin for GCJ distortion. At the
        // edge a label can come from the neighbouring vector tile. Zoom is
        // capped at the source's native z14 even when the image is overzoomed.
        let nearby = MapBounds(south: max(-85, b.south - 0.012), west: max(-180, b.west - 0.016),
                               north: min(85, b.north + 0.012), east: min(180, b.east + 0.016))
        let parents = RailTile.covering(nearby, zoom: z)
        return parents.isEmpty ? [own] : parents
    }

    static func point(_ p: CGPoint, parent: RailTile, target: RailTile, datum: MapAlignment) -> CGPoint {
        let factor = Double(1 << (target.z - parent.z))
        if datum == .wgs84 {
            return CGPoint(x: ((Double(parent.x) + p.x) * factor - Double(target.x)) * 256,
                           y: ((Double(parent.y) + p.y) * factor - Double(target.y)) * 256)
        }
        let q = datum.display(parent.coordinate(p.x, p.y, extent: 1))
        let n = Double(1 << target.z)
        return CGPoint(x: ((q.longitude + 180) / 360 * n - Double(target.x)) * 256,
                       y: ((1 - asinh(tan(q.latitude * .pi / 180)) / .pi) / 2 * n - Double(target.y)) * 256)
    }

    static func symbol(text: String, paths: [[CGPoint]], parent: RailTile, target: RailTile,
                       datum: MapAlignment, road: Bool, size: CGFloat, priority: Int) -> Symbol? {
        guard !text.isEmpty else { return nil }
        let box = CGRect(x: 0, y: 0, width: 256, height: 256)
        var best = 0.0, anchor: CGPoint?, angle = 0.0
        for path in paths where !path.isEmpty {
            if !road || path.count == 1 {
                let p = point(path[path.count / 2], parent: parent, target: target, datum: datum)
                if box.contains(p) { anchor = p; break }
                continue
            }
            // Clip in display space so a long road still gets a name at z15–19.
            var a = point(path[0], parent: parent, target: target, datum: datum)
            for v in path.dropFirst() {
                let b = point(v, parent: parent, target: target, datum: datum)
                defer { a = b }
                let dx = b.x - a.x, dy = b.y - a.y
                var lo = 0.0, hi = 1.0
                for (pos, step) in [(a.x, dx), (a.y, dy)] {
                    if step == 0 {
                        if !(0..<256).contains(pos) { hi = -1; break }
                    } else {
                        let t1 = -pos / step, t2 = (256 - pos) / step
                        lo = max(lo, min(t1, t2)); hi = min(hi, max(t1, t2))
                    }
                }
                guard hi > lo else { continue }
                let len = (hi - lo) * hypot(dx, dy)
                guard len > best else { continue }
                best = len
                let mid = (lo + hi) / 2
                anchor = CGPoint(x: a.x + dx * mid, y: a.y + dy * mid)
                angle = atan2(dy,dx)
                if angle > .pi/2 { angle -= .pi } else if angle < -.pi/2 { angle += .pi }
            }
        }
        guard let anchor else { return nil }
        return Symbol(text: text, at: anchor, angle: angle, size: size, priority: priority)
    }

    public static func png(target: RailTile, datum: MapAlignment, parents: [(RailTile, StreetBasemapTile)],
                           scale: CGFloat, prefersChinese: Bool = true, geography: SatelliteGeography? = nil, labelScale:CGFloat = 1) throws -> Data {
        let scale = max(1, min(3, scale.rounded())), n = Int(256 * scale)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n*4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw DataError.invalid("地名画布无效") }
        ctx.clear(CGRect(x: 0, y: 0, width: n, height: n))
        ctx.translateBy(x: 0, y: CGFloat(n)); ctx.scaleBy(x: scale, y: -scale)
        var occupied: [CGRect] = [], names = Set<String>()
        let anchors = geography?.draw(ctx,target:target,datum:datum,labelScale:labelScale) ?? []
        let ordinary = parents.flatMap {
            $1.satelliteSymbols(in: $0, target: target, datum: datum, prefersChinese: prefersChinese, geography: geography)
        }
        let symbols = (anchors + ordinary).sorted {
            ($0.priority, $0.text, $0.at.x, $0.at.y) < ($1.priority, $1.text, $1.at.x, $1.at.y)
        }
        for s in symbols where s.priority < -50 || (occupied.count < 32 && !names.contains(s.text)) {
            let size = s.size * min(1.8,max(0.75,labelScale))
            let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s.text, attributes: [
                .init(kCTFontAttributeName as String):font, .init(kCTForegroundColorFromContextAttributeName as String):true]))
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let transform = CGAffineTransform(translationX: s.at.x, y: s.at.y).rotated(by: s.angle)
            let rect = CGRect(x: -w/2-2, y: -size/2-2, width: w+4, height: size+4).applying(transform)
            guard s.priority < 0 || CGRect(x: 0, y: 0, width: 256, height: 256).contains(rect), s.priority < -50 || !occupied.contains(where: { $0.intersects(rect) }) else { continue }
            if s.priority >= -50 { names.insert(s.text) }
            occupied.append(rect)
            ctx.saveGState(); ctx.concatenate(transform); ctx.scaleBy(x: 1, y: -1)
            ctx.setLineJoin(.round); ctx.setLineWidth(2.6)
            ctx.setStrokeColor(gray: 0.10, alpha: 0.9)
            if s.priority < -50 {ctx.setFillColor(red:1,green:0.91,blue:0.67,alpha:1)}
            else {ctx.setFillColor(gray: 1, alpha: 1)}
            let origin = CGPoint(x: -w/2, y: -(CTFontGetAscent(font) - CTFontGetDescent(font))/2)
            ctx.textMatrix = .identity; ctx.textPosition = origin; ctx.setTextDrawingMode(.fillStroke); CTLineDraw(line, ctx)
            ctx.textPosition = origin; ctx.setTextDrawingMode(.fill); CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        let data = NSMutableData()
        guard let image = ctx.makeImage(), let dst = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw DataError.invalid("地名图层不可用") }
        CGImageDestinationAddImage(dst, image, nil)
        guard CGImageDestinationFinalize(dst) else { throw DataError.invalid("地名图层编码失败") }
        return data as Data
    }
}
