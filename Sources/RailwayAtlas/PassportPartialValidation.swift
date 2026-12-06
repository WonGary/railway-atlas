import Foundation
import RailwayCore
#if os(macOS)
import AppKit
import SwiftUI
#endif

@MainActor
enum PassportPartialValidation {
    /// Negative-path smoke checks. All ticket variants stay in memory.
    static func run(journey:RailJourney, history:HistoricalPassengerRoutes.Evidence, model:ExperienceStore) async throws -> Int {
        var other=journey; other.id=UUID(); other.setPassenger(.other)
        var unknown=journey; unknown.id=UUID(); unknown.setPassenger(.unknown)
        var pending=journey; pending.id=UUID(); pending.status = .needsReview
        let excluded = [other,unknown,pending]
        for row in excluded {
            guard try await model.passportPartialRoute(row,evidence:history)==nil else { throw DataError.invalid("非本人或待确认的票进入分段地图") }
        }
        var requests=0
        let ignored=try await PassportFootprint.load(excluded,timetableEvidence:{_ in requests+=1;return history},
            partialRoute:{_,_ in requests+=1;return nil}) { _ in requests+=1;throw DataError.invalid("不应查径路") }
        guard requests==0, ignored.confirmed.isEmpty, ignored.stamps.isEmpty else {throw DataError.invalid("非本人足迹触发查询或解锁印章")}
        let rejected=try await PassportFootprint.load([journey],timetableEvidence:{_ in history},partialRoute:{_,_ in
            throw DataError.invalid("同期经由冲突测试")
        }) {_ in throw DataError.invalid("整段未匹配")}
        guard rejected.missing.count==1, rejected.missing[0].coverage==nil,
              rejected.missing[0].coverageIssue?.contains("同期经由冲突测试")==true else {throw DataError.invalid("分段冲突原因丢失")}
        // Reuse a real stop table but feed artificial short lines only to the snapshot calculator.
        let stops=history.table.stops.map(\.station)
        var intervals=Array(repeating:PassportRouteCoverage.Match.unresolved("验证缺口"),count:stops.count-1)
        if intervals.count > 1 {
            intervals[0] = .verified([Coordinate(30,108),Coordinate(30.001,108)],source:"仅测试")
        }
        let coverage=try PassportRouteCoverage(stops:stops,intervals:intervals)
        let shown=try await PassportFootprint.load([journey],timetableEvidence:{_ in history},partialRoute:{_,_ in coverage}) {
            _ in throw DataError.invalid("整段未匹配")
        }
        guard shown.missing.first?.coverage?.matched == (intervals.count > 1 ? 1 : 0), shown.sections.isEmpty, shown.metres==0,
              shown.stamps.map(\.id)==rejected.stamps.map(\.id) else {throw DataError.invalid("部分径路改变了完整里程或印章")}
        // 每段都有轨迹（其余用自动补全）时拼成一条足迹，自动补全的长度单列，不算整段核实。
        var filled=intervals
        filled[0] = .verified([Coordinate(30,108),Coordinate(30.001,108)],source:"仅测试")
        for i in filled.indices.dropFirst() {
            let lat=30+Double(i)*0.001
            filled[i] = .inferred([Coordinate(lat,108),Coordinate(lat+0.001,108)],source:"仅测试",manual:false,choice:"test",kilometres:1)
        }
        let whole=try PassportRouteCoverage(stops:stops,intervals:filled)
        let joined=try await PassportFootprint.load([journey],timetableEvidence:{_ in history},partialRoute:{_,_ in whole}) {
            _ in throw DataError.invalid("整段未匹配")
        }
        guard joined.missing.isEmpty, joined.sections.count==1, joined.sections[0].assembled,
              joined.sections[0].inferred.count==stops.count-2,
              stops.count==2 || joined.sections[0].inferredMetres>0 else {throw DataError.invalid("逐段拼成的足迹未按自动补全计入")}
        return excluded.count+4
    }

    #if os(macOS)
    /// Uses invented station names and coordinates, never an existing passport.
    static func captureSynthetic(at directory:URL)throws {
        let stops=["示例甲","示例乙","示例丙","示例丁","示例戊"]
        func line(_ a:Double,_ b:Double)->PassportRouteCoverage.Match {
            .verified([Coordinate(30,a),Coordinate(30.002,b)],source:"示例轨迹")
        }
        let coverage=try PassportRouteCoverage(stops:stops,intervals:[line(110,110.009),.unresolved("历史经由不唯一"),
            line(110.02,110.029),line(110.035,110.044)])
        for (label,scheme,appearance) in [("light",ColorScheme.light,NSAppearance.Name.aqua),("dark",.dark,.darkAqua)] {
            let view=PassportPartialRouteView(coverage:coverage).padding(14)
                .frame(width:490,height:380,alignment:.topLeading).background(Color(nsColor:.windowBackgroundColor))
                .environment(\.colorScheme,scheme)
            let host=NSHostingView(rootView:view)
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:490,height:380),styleMask:[.borderless],backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:appearance);window.isReleasedWhenClosed=false;window.contentView=host
            defer {window.close()}
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            guard let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw DataError.invalid("示例分段地图未渲染")}
            host.cacheDisplay(in:host.bounds,to:rep)
            guard let png=rep.representation(using:.png,properties:[:]) else {throw DataError.invalid("示例分段图未编码")}
            try png.write(to:directory.appendingPathComponent("synthetic-partial-\(label).png"),options:.withoutOverwriting)
        }
    }
    #endif
}
