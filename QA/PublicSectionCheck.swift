import Foundation
import ImageIO
import RailwayCore
import Vision

@main enum PublicSectionCheck {
    static func require(_ ok: Bool, _ message: String) throws {
        if !ok { throw NSError(domain:"PublicSection",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    }
    static func main() async throws {
        var ride = RailJourney(date:"2026-11-26",train:"D174",from:"陇南",to:"广元",departure:"13:22",
                               status:.travelled,source:"TEST-IMPORT",note:"SELFTEST")
        var paper = PassportTicket(); paper.seat="017a"; paper.printedNumber="F000001"; ride.ticket=paper
        let base = try await PostcardRouteShare.url(ride)
        for (input, expected) in [("D174","D174"),("D174/SELFTEST","D174"),("D174/D175","D174/D175"),("D175","D175")] {
            ride.train=input
            let url = try await PostcardRouteShare.url(ride)
            let exact = "https://wongary.github.io/railway-atlas/#ride=1&train=\(expected)&day=2026-11-26&from=陇南&to=广元&depart=13:22&trip=880000D17403"
            try require(url.absoluteString.removingPercentEncoding == exact,input)
            print("PASS \(input) → \(expected)")
        }
        ride.train="D174"
        guard var table = try await NationalJourneyPaths.shared.timetable(train:"D174",date:ride.date),
              let idx=table.stops.firstIndex(where:{$0.station=="陇南"}) else {throw CocoaError(.fileReadUnknown)}
        ride.timetable=table
        let withSaved = try await PostcardRouteShare.url(ride)
        try require(withSaved==base,"matching private timetable")
        table.stops[idx].departure=803; ride.timetable=table
        var rejected=false
        do { _ = try await PostcardRouteShare.url(ride) } catch { rejected=true }
        try require(rejected,"conflicting time"); print("PASS 相差一分钟拒绝分享")
        guard let qr = PostcardRouteShare.qr(base) else {throw CocoaError(.coderInvalidValue)}
        let data=try PostcardOutput.png.encode(qr)
        try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
        let req=VNDetectBarcodesRequest(); req.symbologies=[.qr]
        try VNImageRequestHandler(data:data).perform([req])
        try require(req.results?.map(\.payloadStringValue)==[base.absoluteString],"decoded PNG")
        print("PASS 实际 PNG 扫回七字段公开链接")
    }
}
