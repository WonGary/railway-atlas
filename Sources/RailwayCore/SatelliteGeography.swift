import Foundation
import CoreGraphics

/// Shared with the two MapLibre styles. Masks only exclude provider labels.
public struct SatelliteGeography: Sendable {
    struct Entry: Decodable, Sendable {
        let name,kind: String
        let lo,hi: Int
        let x,y: Double
    }
    private struct File: Decodable {
        struct Line: Decodable { let kind:String; let points:[[Double]] }
        let lines:[Line], labels:[Entry], protected:[[[Double]]], admin:[[[Double]]]
    }
    private struct Path: Sendable {
        let points:[CGPoint]
        let bounds:CGRect
        init(_ pairs:[[Double]]) {
            points=pairs.map { CGPoint(x:$0[0],y:$0[1]) }
            bounds=points.reduce(CGRect.null) { $0.union(CGRect(origin:$1,size:.zero)) }
        }
        func contains(_ q:CGPoint)->Bool {
            guard bounds.contains(q),var a=points.last else{return false}
            var inside=false
            for b in points {
                if (a.y>q.y) != (b.y>q.y), q.x < (b.x-a.x)*(q.y-a.y)/(b.y-a.y)+a.x {inside.toggle()}
                a=b
            }
            return inside
        }
    }
    private let lines:[(String,Path)], masks:[Path], admin:[Path]
    let entries:[Entry]
    public init(_ bytes:Data) throws {
        let data=try JSONDecoder().decode(File.self,from:bytes)
        guard (data.protected + data.admin + data.lines.map(\.points)).allSatisfy({$0.allSatisfy{$0.count==2}}),
              !data.labels.isEmpty else{throw DataError.invalid("卫星地名资料不完整")}
        lines=data.lines.map { ($0.kind,Path($0.points)) }
        masks=data.protected.map(Path.init)
        admin=data.admin.map(Path.init)
        entries=data.labels
    }
    func accepts(_ anchor:CGPoint, parent:RailTile, category:String, zoom:Int)->Bool {
        let c=parent.coordinate(anchor.x,anchor.y,extent:1)
        let q=CGPoint(x:c.longitude,y:c.latitude)
        if masks.contains(where:{$0.contains(q)}) {return false}
        switch category {
        case "country","continent":return false
        case "state","province":return (4..<10).contains(zoom) && !admin.contains(where:{$0.contains(q)})
        case "city","capital","state_capital":return zoom>=4
        case "county","district":return zoom>=7
        case "town":return zoom>=8
        case "village","hamlet","suburb":return zoom>=10
        case "quarter","neighbourhood","neighborhood":return zoom>=13
        default:return true
        }
    }
    func draw(_ ctx:CGContext, target:RailTile, datum:MapAlignment)->[SatelliteNameTile.Symbol] {
        let b=target.bounds, z=target.z-1, side=Double(1<<target.z)
        let visible=CGRect(x:b.west,y:b.south,width:b.east-b.west,height:b.north-b.south).insetBy(dx:-0.02,dy:-0.02)
        func pixel(_ c:Coordinate)->CGPoint {
            return CGPoint(x:((c.longitude+180)/360*side-Double(target.x))*256,
                           y:((1-asinh(tan(c.latitude * .pi/180)) / .pi)/2*side-Double(target.y))*256)
        }
        ctx.saveGState()
        ctx.setLineJoin(.round)
        for (kind,geometry) in lines where geometry.bounds.intersects(visible) {
            let minor=kind=="province"
            if minor && z<4 {continue}
            let dashed=kind=="pending" || kind=="separation"
            let path=CGMutablePath()
            let input=geometry.points.map {Coordinate($0.y,$0.x)}
            for segment in datum.displaySegments(input) where segment.count>1 {
                path.addLines(between:segment.map(pixel))
            }
            let width:CGFloat = minor ? 0.65 : (z<4 ? 0.95 : 1.35)
            ctx.setLineDash(phase:0,lengths:dashed ? [5,4]:[])
            ctx.addPath(path);ctx.setStrokeColor(gray:0.1,alpha:0.48);ctx.setLineWidth(width+1.5);ctx.strokePath()
            ctx.addPath(path);ctx.setStrokeColor(red:1,green:0.86,blue:0.59,alpha:minor ? 0.5:0.93)
            ctx.setLineWidth(width);ctx.strokePath()
        }
        ctx.restoreGState()
        let box=CGRect(x:-120,y:-32,width:496,height:320)
        return entries.compactMap { e in
            guard e.lo<=z,z<e.hi else{return nil}
            let p=pixel(datum.display(Coordinate(e.y,e.x)))
            guard box.contains(p) else{return nil}
            let rank = e.kind=="country" ? -40 : e.kind=="region" ? -30 : e.kind=="admin" ? -20 : -10
            return SatelliteNameTile.Symbol(text:e.name,at:p,angle:0,size:rank <= -30 ? 15:12,priority:rank+e.lo)
        }
    }
}
