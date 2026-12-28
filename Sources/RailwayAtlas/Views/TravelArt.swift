import SwiftUI
import RailwayCore

enum TravelScene { case journey, international, city, station }

/// Printed destination scenes are local assets. Only the station directory's
/// exact names are eligible for the city override; no substring geocoding.
@MainActor
enum DestinationPrint {
    struct Index:Decodable {
        let city:[String:[String]]
        let country:[String:[String]]
        let stations:[String:String]
        let fallback:[String:[String]]
    }
    static let root:URL? = {
        var bundles = [Bundle.main]
        #if SWIFT_PACKAGE && !ATLAS_STANDALONE_MAC
        bundles.append(Bundle.module)
        #endif
        for bundle in bundles {
            for sub in ["Resources/TravelPrints","TravelPrints"] {
                if let url = bundle.url(forResource:"index",withExtension:"json",subdirectory:sub) {
                    return url.deletingLastPathComponent()
                }
            }
        }
        return nil
    }()
    static let index:Index? = {
        guard let root, let bytes = try? Data(contentsOf:root.appendingPathComponent("index.json")) else { return nil }
        return try? JSONDecoder().decode(Index.self,from:bytes)
    }()
    static let cache:NSCache<NSString,CGImage> = {
        let value = NSCache<NSString,CGImage>()
        value.countLimit = 36
        return value
    }()
    static func entry(_ name:String, country:String, station:Bool) -> [String] {
        guard let index else { return [] }
        let key = station ? index.stations[name] : name
        if let exact = key.flatMap({ index.city[$0] }) ?? index.country[country] { return exact }
        let choices = index.fallback.keys.sorted()
        if !station, !country.isEmpty, !choices.isEmpty {
            let seed = (country + "/" + name).utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
            return index.fallback[choices[Int(seed) % choices.count]] ?? []
        }
        return index.fallback["default"] ?? []
    }
    static func load(_ key:String) -> CGImage? {
        if let image = cache.object(forKey:key as NSString) { return image }
        guard let root, let provider = CGDataProvider(url:root.appendingPathComponent(key+".png") as CFURL),
              let cg = CGImage(pngDataProviderSource:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else { return nil }
        cache.setObject(cg,forKey:key as NSString)
        return cg
    }
}

private struct DestinationLabel: View {
    let title:String
    let caption:String
    let icon:String
    let station:Bool
    var body:some View {
        let entry = DestinationPrint.entry(title,country:caption,station:station)
        let color = UInt32(entry.last?.dropFirst() ?? "",radix:16) ?? 0x092e46
        let sky = Color(red:Double(color>>16)/255,green:Double(color>>8 & 255)/255,blue:Double(color & 255)/255)
        VStack(alignment:.leading,spacing:0) {
            VStack(alignment:.leading,spacing:4) {
                Text(title).atlasFont(.system(size:station ? 17:16,weight:.bold))
                    .fixedSize(horizontal:false,vertical:true)
                HStack(spacing:5) {
                    Image(systemName:icon).accessibilityHidden(true)
                    Text(caption).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                    Image(systemName:"arrow.up.right").accessibilityHidden(true)
                }.atlasFont(.subheadline).foregroundStyle(.white.opacity(0.90))
            }.padding(.horizontal,10).padding(.top,10)
            if let image = DestinationPrint.load(entry.first ?? "fallback0") ?? DestinationPrint.load("fallback0") {
                Image(decorative:image,scale:2).resizable().aspectRatio(320.0/150,contentMode:.fit)
                    .frame(maxWidth:320).frame(maxWidth:.infinity,alignment:.trailing)
            } else {
                Image(systemName:"train.side.front.car").frame(height:48).accessibilityHidden(true)
            }
        }
        .foregroundStyle(.white).background(sky).clipShape(RoundedRectangle(cornerRadius:13,style:.continuous))
        .contentShape(Rectangle())
    }
}

private struct TravelArt:View {
    let scene: TravelScene

    var body: some View {
        let night = Color(red:0.06,green:0.12,blue:0.23)
        let jade = Color(red:0.18,green:0.68,blue:0.62)
        let sand = Color(red:1,green:0.8,blue:0.49)
        let cream = Color(red:1,green:0.95,blue:0.82)
        let sky = scene == .journey ? Color(red:0.01,green:0.26,blue:0.27) : night
        LinearGradient(colors:[sky, sky, sky.opacity(0.74)],startPoint:.topLeading,endPoint:.bottomTrailing)
            .background(scene == .international ? jade : sand)
            .overlay(alignment:.bottomTrailing) {
                Canvas { c,size in
                    let w = size.width, h = size.height
                    // Design units measure up from the card's lower edge.
                    func rect(_ x:CGFloat,_ y:CGFloat,_ a:CGFloat,_ b:CGFloat,_ color:Color) {
                        c.fill(Path(CGRect(x:x,y:h-y-b,width:a,height:b)),with:.color(color))
                    }
                    func shape(_ points:[(CGFloat,CGFloat)],_ color:Color) {
                        var p = Path()
                        p.addLines(points.map { CGPoint(x:$0.0,y:h-$0.1) })
                        p.closeSubpath()
                        c.fill(p,with:.color(color))
                    }
                    func dot(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:Color) {
                        c.fill(Path(ellipseIn:CGRect(x:x-r,y:h-y-r,width:2*r,height:2*r)),with:.color(color))
                    }
                    func rail(_ x:CGFloat,_ y:CGFloat,_ end:CGFloat,_ top:CGFloat,_ color:Color,_ weight:CGFloat=1) {
                        var p = Path()
                        p.move(to:CGPoint(x:x,y:h-y))
                        p.addLine(to:CGPoint(x:end,y:h-top))
                        c.stroke(p,with:.color(color),lineWidth:weight)
                    }
                    func dome(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat) {
                        rect(x-r,y,r*2,r,sand)
                        dot(x,y+r,r,jade)
                        shape([(x-r,y+r),(x,y+2.4*r),(x+r,y+r)],jade)
                        rect(x-r,y+r-2,r*2,2,cream)
                        rect(x-2,y,4,r*0.65,night)
                        dot(x,y+r*0.65,2,night)
                        rail(x,y+r*2.4,x,y+r*2.8,sand)
                    }
                    if scene == .international {
                        for i in 0..<12 {
                            dot(CGFloat(i)*w/12+4,CGFloat((i*17)%28+20),i%3 == 0 ? 1.1:0.6,cream)
                        }
                        dot(w-23,42,8,sand)
                        dot(w-20,45,7.5,night)
                        let a = w*0.68
                        for x in [a-17,a+17] {
                            rect(x-2,12,4,24,sand)
                            rect(x-3,33,6,2,cream)
                            shape([(x-3,36),(x,43),(x+3,36)],jade)
                        }
                        dome(a,11,11)
                        dome(a+30,11,6)
                        for i in 0..<7 {
                            let x = CGFloat(i)*34
                            rect(x,0,34,10,Color(red:0.24,green:0.47,blue:0.49))
                            dot(x+17,-6,14,night)
                        }
                        rect(0,9,w,1,cream)
                        for i in 0..<4 {
                            let x = w*0.56-CGFloat(i+1)*25
                            rect(x,11,24,7,sand)
                            rect(x,11,24,2,Color.orange)
                            for j in 0..<4 { rect(x+2+CGFloat(j)*6,14,3,2,night) }
                        }
                        let x = w*0.56
                        shape([(x,11),(x,18),(x+6,18),(x+15,11)],cream)
                        shape([(x+3,14),(x+3,17),(x+6,17),(x+10,14)],night)
                    } else if scene == .journey {
                        for i in 0..<5 {
                            rail(0,CGFloat(i)*8-20,w,CGFloat(i)*8+10,jade.opacity(0.38))
                        }
                        let x = w-55
                        dot(x,21,20,sand)
                        dot(x,21,18,sky)
                        dot(x,21,16,sand)
                        dot(x,21,15,sky)
                        for i in 0..<12 {
                            let t = CGFloat(i) * .pi / 6
                            dot(x+cos(t)*12,21+sin(t)*12,0.9,cream)
                        }
                        rail(x,21,x-5,27,cream,1.6)
                        rail(x,21,x+7,24,cream,1.6)
                        dot(x,21,1.6,sand)
                        for i in 0..<3 {
                            let a = CGFloat(i)*31-6
                            rect(a,6,30,13,cream)
                            for j in 0..<4 { rect(a+2+CGFloat(j)*7,11,5,5,sky) }
                            rect(a,7,30,2,Color.orange)
                            dot(a+7,5,2,night)
                            dot(a+23,5,2,night)
                        }
                        shape([(86,6),(86,19),(92,19),(112,9),(112,6)],cream)
                        shape([(89,12),(89,17),(92,17),(102,12)],sky)
                        rect(86,7,25,2,.orange)
                        rail(0,3,w,3,night,2)
                    }
                }.frame(height:52)
            }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct TravelLabel: View {
    let title:String
    let caption:String
    let scene:TravelScene
    var icon:String
    var expanded:Bool? = nil
    var body:some View {
        if scene == .station || scene == .city {
            DestinationLabel(title:title,caption:caption,icon:icon,station:scene == .station)
        } else {
            VStack(alignment:.leading,spacing:6) {
                HStack(alignment:.firstTextBaseline,spacing:7) {
                    Image(systemName:icon).atlasFont(.title3).accessibilityHidden(true)
                    Text(title).atlasFont(.system(size:17,weight:.bold)).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                    Image(systemName:expanded.map { $0 ? "chevron.up":"chevron.down" } ?? "arrow.up.right")
                        .atlasFont(.caption.bold()).accessibilityHidden(true)
                }
                if expanded != nil {
                    ViewThatFits(in:.horizontal) {
                        Text(caption).fixedSize()
                        VStack(alignment:.leading,spacing:2) {
                            Text("6 国 · 10 条线路")
                            Text("31 个车次")
                        }
                    }.atlasFont(.subheadline)
                } else {
                    Text(caption).atlasFont(.subheadline).foregroundStyle(Color.white.opacity(0.92))
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            .foregroundStyle(.white).padding(13).padding(.bottom,44)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background { TravelArt(scene:scene) }
            .clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
            .contentShape(Rectangle())
        }
    }
}

extension RailCategory {
    var travelIcon:String {
        switch self {
        case .speed350,.speed300,.speed250,.speed200: "bolt.fill"
        case .speed160,.below160: "train.side.front.car"
        case .unknown: "questionmark.circle"
        case .freight: "shippingbox.fill"
        case .urban: "tram.fill"
        case .construction: "hammer.fill"
        case .branch: "arrow.triangle.branch"
        case .service: "wrench.fill"
        case .disused,.abandoned: "pause.circle"
        }
    }
}

extension RailNetwork {
    var travelIcon:String {
        switch self {
        case .railway: "train.side.front.car"
        case .metro: "tram.fill"
        case .lightRail: "tram"
        case .tram: "cablecar.fill"
        case .industrial: "shippingbox.fill"
        case .narrowGauge: "arrow.left.and.right"
        case .other: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct OperatorStamp:View {
    let name:String
    private var mark:(String,Color) {
        switch name {
        case "上海地铁","Shanghai Metro": ("申",Color(red:0.68,green:0.08,blue:0.15))
        case "北京地铁","Beijing Subway": ("京",Color(red:0.05,green:0.27,blue:0.51))
        case "广州地铁","Guangzhou Metro": ("穗",Color(red:0.65,green:0.04,blue:0.11))
        case "成都地铁","Chengdu Metro": ("蓉",Color(red:0.02,green:0.31,blue:0.56))
        case "深圳地铁","Shenzhen Metro": ("深",Color(red:0.03,green:0.37,blue:0.31))
        case "港铁","港鐵","MTR": ("港",Color(red:0.48,green:0.06,blue:0.19))
        default: ("",Color(red:0.06,green:0.31,blue:0.34))
        }
    }
    var body:some View {
        HStack(spacing:7) {
            Group {
                if mark.0.isEmpty { Image(systemName:"building.2.fill") }
                else { Text(mark.0) }
            }
            .atlasFont(.headline).foregroundStyle(.white).padding(6)
            .background(mark.1,in:RoundedRectangle(cornerRadius:8)).accessibilityHidden(true)
            Text(name).atlasFont(.subheadline.weight(.semibold)).fixedSize(horizontal:false,vertical:true)
        }
    }
}
