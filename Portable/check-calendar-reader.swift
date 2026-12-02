import Foundation
import RailwayCore

/// Public, published schedules only. Run against an isolated folder containing the calendar DB.
@main enum CalendarReaderCheck {
    static func main() async throws {
        let base=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let reader=HistoricalPassengerRoutes(directory:base.appendingPathComponent("no-raillog-files"))
        func query(_ train:String,_ date:String,_ from:String,_ to:String,_ dep:String="")async throws -> HistoricalPassengerRoutes.Evidence? {
            try await reader.evidence(for:RailJourney(date:date,train:train,from:from,to:to,departure:dep))
        }
        func require(_ condition:Bool,_ label:String)throws {
            guard condition else {throw DataError.invalid("公开排图读取回归：\(label)")}
        }
        let south=try await query("G895","2026-02-05","上海虹桥","香港西九龙","20:15")
        try require(south?.table.stops.last?.arrival==1885 && south?.table.source.note.contains("MTR PR-26-004")==true,"周四始发，次日抵港")
        try require(try await query("G895","2026-02-06","上海虹桥","香港西九龙")==nil,"周五始发的车次不同")
        let morning=try await query("G895","2026-02-06","赣州西","香港西九龙","05:21")
        try require(morning?.table.stops.first?.departure==321 && morning?.table.stops.last?.arrival==445,"周五在中途上车属于周四始发")
        try require(try await query("G895","2026-02-07","赣州西","香港西九龙")==nil,"跨日不能绕过开行日")
        try require(try await query("G896","2026-02-04","香港西九龙","上海虹桥","20:01")==nil,"票面发时不符")
        try require(try await query("G896","2026-02-04","上海虹桥","香港西九龙")==nil,"区间反向")
        try require(try await query("D5307","2025-01-06","雁门关","太原","15:13")?.table.stops.map(\.station)==["雁门关","原平西","忻州西","太原"],"一月调图与站序")
        try require(try await query("D5307","2025-01-06","雁门关","太原","15:14")==nil,"同号异时刻")
        print("PASS 8 public calendar reader checks")
    }
}
