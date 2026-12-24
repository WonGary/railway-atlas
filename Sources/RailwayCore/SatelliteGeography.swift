import Foundation
import CoreGraphics
import CryptoKit

/// Shared with the two MapLibre styles. Masks only exclude provider labels.
public struct SatelliteGeography: Sendable {
    struct Entry: Decodable, Sendable {
        let name,kind: String
        let lo,hi: Int
        let x,y: Double
    }
    private struct Detail:Decodable,Sendable {
        let box:[Double],kind:String,path:String
        let sides:[String]?
        func intersects(_ v:CGRect)->Bool {
            box[0]<=v.maxX && box[2]>=v.minX && box[1]<=v.maxY && box[3]>=v.minY
        }
        // Signed delta pairs in millionths of a degree; decode only visible blocks.
        func decoded()->[CGPoint] {
            var points=[CGPoint](), x=0,y=0,k=0,bits=0,longitude=true
            for byte in path.utf8 {
                guard byte>=63,byte<=126,bits<=30 else{return []}
                let v=Int(byte)-63
                k |= (v & 31) << bits
                if v>=32 { bits+=5;continue }
                let delta = k & 1 == 1 ? -(k+1)/2 : k/2
                if longitude { x+=delta }
                else { y+=delta;points.append(CGPoint(x:Double(x)/1e6,y:Double(y)/1e6)) }
                longitude.toggle();bits=0;k=0
            }
            return longitude && bits==0 ? points : []
        }
    }
    private struct File: Decodable {
        struct Supplement: Decodable { let water, overview, detail: [Line] }
        let supplement:Supplement?
        let detailIndex:[String:Item]?
        struct Item:Decodable,Sendable { let hash:String;let bytes:Int }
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
    private final class Cells:@unchecked Sendable {
        let index:[String:File.Item]
        final class Cell {
            let rows:[String:Detail]
            init(_ rows:[String:Detail]) {self.rows=rows}
        }
        let directory:URL?
        let cache=NSCache<NSString,Cell>()
        init(_ index:[String:File.Item],directory:URL?) {
            self.index=index;self.directory=directory
            cache.countLimit=20;cache.totalCostLimit=6_000_000
        }
        func load(_ v:CGRect)->[Detail]? {
            guard !index.isEmpty else{return nil}
            var rows=[String:Detail]()
            for x in Int(floor((v.minX+180)/5.625))...Int(floor((v.maxX+180)/5.625)){
                for y in Int(floor((v.minY+90)/5.625))...Int(floor((v.maxY+90)/5.625)){
                    let id="\((x+64)%64)-\(y)"
                    guard let item=index[id] else{continue}
                    let cell:[String:Detail]
                    if let stored=cache.object(forKey:id as NSString) {cell=stored.rows}
                    else {
                        let basename=id+"-"+item.hash.prefix(16)
                        guard let url=directory?.appendingPathComponent(String(basename)+".json"),
                              let bytes=try? Data(contentsOf:url),bytes.count==item.bytes,
                              SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==item.hash,
                              let decoded=try? JSONDecoder().decode([String:Detail].self,from:bytes),
                              decoded.values.allSatisfy({$0.box.count==4 && ($0.sides?.count ?? 2)==2}) else{return nil}
                        cell=decoded
                        cache.setObject(Cell(decoded),forKey:id as NSString,cost:bytes.count)
                    }
                    for (key,row) in cell where row.intersects(v){rows[key]=row}
                }
            }
            return rows.keys.sorted().compactMap{rows[$0]}
        }
    }
    private let extra:[(String,Path)]
    private let cells:Cells
    private let lines:[(String,Path)], masks:[Path], admin:[Path]
    let entries:[Entry]
    public init(_ bytes:Data, detailDirectory:URL?=Bundle.main.resourceURL?.appendingPathComponent("frontiers")) throws {
        let data=try JSONDecoder().decode(File.self,from:bytes)
        guard (data.protected + data.admin + data.lines.map(\.points)).allSatisfy({$0.allSatisfy{$0.count==2}}),
              !data.labels.isEmpty else{throw DataError.invalid("卫星地名资料不完整")}
        cells=Cells(data.detailIndex ?? [:],directory:detailDirectory)
        let water = data.supplement?.water ?? []
        let overview = data.supplement?.overview ?? []
        let detail = data.supplement?.detail ?? []
        guard (water + overview + detail).allSatisfy({ $0.points.allSatisfy { $0.count == 2 } }) else {
            throw DataError.invalid("边界补充资料不完整")
        }
        extra = (water + detail).map { ($0.kind,Path($0.points)) }
        lines=(data.lines + water + overview).map { ($0.kind,Path($0.points)) }
        masks=data.protected.map(Path.init)
        admin=data.admin.map(Path.init)
        entries=data.labels
    }
    func accepts(_ anchor:CGPoint, parent:RailTile, category:String, zoom:Int)->Bool {
        guard zoom>=5 else{return false}
        let c=parent.coordinate(anchor.x,anchor.y,extent:1)
        let q=CGPoint(x:c.longitude,y:c.latitude)
        if masks.contains(where:{$0.contains(q)}) {return false}
        switch category {
        case "country","continent":return false
        case "state","province":return (5..<10).contains(zoom) && !admin.contains(where:{$0.contains(q)})
        case "city","capital","state_capital":return zoom>=5
        case "county","district":return zoom>=7
        case "town":return zoom>=8
        case "village","hamlet","suburb":return zoom>=10
        case "quarter","neighbourhood","neighborhood":return zoom>=13
        default:return true
        }
    }
    func draw(_ ctx:CGContext, target:RailTile, datum:MapAlignment,labelScale:Double=1)->[SatelliteNameTile.Symbol] {
        let b=target.bounds, z=target.z-1, side=Double(1<<target.z)
        let visible=CGRect(x:b.west,y:b.south,width:b.east-b.west,height:b.north-b.south).insetBy(dx:-0.02,dy:-0.02)
        func pixel(_ c:Coordinate)->CGPoint {
            return CGPoint(x:((c.longitude+180)/360*side-Double(target.x))*256,
                           y:((1-asinh(tan(c.latitude * .pi/180)) / .pi)/2*side-Double(target.y))*256)
        }
        var pairs=[SatelliteNameTile.Symbol]()
        var edges=[(CGPoint,CGPoint)]()
        typealias Run = (points:[CGPoint],arc:[Double],sides:[String])
        var candidates=[(rank:Double,dist:Double,run:Run)]()
        ctx.saveGState()
        ctx.setLineJoin(.round)
        func stroke(_ kind:String,_ vertices:[CGPoint],_ sides:[String]?) {
            let minor=kind=="province"
            if minor && z<5 {return}
            if kind=="maritime" && z<4 {return}
            let dashed=kind=="maritime" || kind=="junction" || kind=="pending" || kind=="separation"
            let path=CGMutablePath()
            let input=vertices.map {Coordinate($0.y,$0.x)}
            for segment in datum.displaySegments(input) where segment.count>1 {
                let projected=segment.map(pixel)
                path.addLines(between:projected)
                guard z>=8 else{continue}
                let segments=zip(projected,projected.dropFirst())
                edges.append(contentsOf:segments)
                guard let sides, !minor || z>=10 else{continue}
                var arc:[Double]=[0]
                for (a,b) in segments { arc.append(arc.last!+hypot(b.x-a.x,b.y-a.y)) }
                let run:Run=(projected,arc,sides)
                for (i,edge) in segments.enumerated(){
                    let (a,b)=edge,dx=b.x-a.x,dy=b.y-a.y,len=arc[i+1]-arc[i]
                    guard len>0.1 else{continue}
                    let t=min(1,max(0,((128-a.x)*dx+(128-a.y)*dy)/(len*len)))
                    for f in [t,0.5] {
                        let radius=hypot(a.x+f*dx-128,a.y+f*dy-128)
                        if radius<100 { candidates.append((radius-min(len,45)*0.45+(minor ? 50:0),arc[i]+len*f,run)) }
                    }
                }
            }
            let width:CGFloat = minor ? 0.65 : (z<4 ? 0.95 : 1.35)
            ctx.setLineDash(phase:0,lengths:dashed ? [5,4]:[])
            ctx.addPath(path);ctx.setStrokeColor(gray:0.1,alpha:0.48);ctx.setLineWidth(width+1.5);ctx.strokePath()
            ctx.addPath(path);if kind=="maritime" {ctx.setStrokeColor(red:0.58,green:0.90,blue:1,alpha:0.93)}
            else {ctx.setStrokeColor(red:1,green:0.86,blue:0.59,alpha:minor ? 0.5:0.93)}
            ctx.setLineWidth(width);ctx.strokePath()
        }
        if z>=7,let detail=cells.load(visible) {
            for (kind,geometry) in extra where geometry.bounds.intersects(visible) {stroke(kind,geometry.points,nil)}
            for row in detail where row.intersects(visible) {stroke(row.kind,row.decoded(),row.sides)}
        } else {
            for (kind,geometry) in lines where geometry.bounds.intersects(visible) {stroke(kind,geometry.points,nil)}
        }
        ctx.restoreGState()
        let em=12*labelScale
        func sample(_ run:Run,_ distance:Double)->CGPoint {
            var lo=0,hi=run.points.count-1
            while hi-lo>1 {
                let middle=(lo+hi)/2
                if run.arc[middle]<=distance {lo=middle} else{hi=middle}
            }
            let t=min(1,max(0,(distance-run.arc[lo])/max(1e-9,run.arc[hi]-run.arc[lo])))
            let a=run.points[lo],b=run.points[hi]
            return CGPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t)
        }
        func tangent(_ run:Run,_ d:Double)->Double {
            let a=sample(run,d-em*0.52),b=sample(run,d+em*0.52)
            return atan2(b.y-a.y,b.x-a.x)
        }
        func fits(_ p:CGPoint)->Bool {
            guard min(p.x,p.y)>em,max(p.x,p.y)<256-em else{return false}
            return edges.allSatisfy{ a,b in
                let dx=b.x-a.x,dy=b.y-a.y,len=max(1e-9,dx*dx+dy*dy)
                let t=min(1,max(0,((p.x-a.x)*dx+(p.y-a.y)*dy)/len))
                return hypot(p.x-a.x-t*dx,p.y-a.y-t*dy)>em*0.58
            }
        }
        func pair(_ run:Run,_ distance:Double,_ long:Bool)->[SatelliteNameTile.Symbol]? {
            let text=run.sides.map {Array($0.components(separatedBy:"|").prefix(long ? 2:1).joined(separator:"·"))}
            let half=Double(max(text[0].count,text[1].count))*em*0.55
            let total=run.arc.last ?? 0
            guard total>2*half else{return nil}
            let mid=min(total-half,max(half,distance))
            let theta=tangent(run,mid),dir=cos(theta)<0 ? -1.0:1.0
            var placed=[SatelliteNameTile.Symbol]()
            for side in 0...1 {
                let offset=(side==0 ? -0.84:0.84)*em
                var previous:SatelliteNameTile.Symbol?
                for (i,char) in text[side].enumerated(){
                    let d=mid+dir*(Double(i)-Double(text[side].count-1)/2)*em*1.10
                    let c=sample(run,d),angle=tangent(run,d)
                    let p=CGPoint(x:c.x-sin(angle)*offset,y:c.y+cos(angle)*offset)
                    guard cos(theta-angle)>0.78,fits(p) else{return nil}
                    let rotation=atan2(dir*sin(angle),dir*cos(angle))
                    if let prev=previous {
                        guard cos(prev.angle-rotation)>0.93,hypot(prev.at.x-p.x,prev.at.y-p.y)>em*0.88 else{return nil}
                    }
                    let symbol=SatelliteNameTile.Symbol(text:String(char),at:p,angle:rotation,size:12,priority:-60+side)
                    placed.append(symbol);previous=symbol
                }
            }
            return placed
        }
        if (target.x+target.y).isMultiple(of:2) {
            candidates.sort{$0.rank<$1.rank}
            outer: for long in z>=10 ? [true,false]:[false] {
                for c in candidates {
                    if let glyphs=pair(c.run,c.dist,long){pairs=glyphs;break outer}
                }
            }
        }
        let box=CGRect(x:-120,y:-32,width:496,height:320)
        return pairs + entries.compactMap { e in
            guard z>=5 || e.kind=="country",e.lo<=z || (e.kind=="country" && e.lo==1 && z>=0),z<e.hi else{return nil}
            let p=pixel(datum.display(Coordinate(e.y,e.x)))
            guard box.contains(p) else{return nil}
            let rank = e.kind=="country" ? -40 : e.kind=="region" ? -30 : e.kind=="admin" ? -20 : -10
            return SatelliteNameTile.Symbol(text:e.name,at:p,angle:0,size:rank <= -30 ? 15:12,priority:rank+e.lo)
        }
    }
}
