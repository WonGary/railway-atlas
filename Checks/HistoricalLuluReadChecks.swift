import Foundation
import RailwayCore

enum HistoricalLuluReadChecks {
    static func run() throws {
        func need(_ condition:Bool,_ label:String)throws {if !condition {throw DataError.invalid("旧路路通回归：\(label)")}}
        func dictionary(_ s:[String])->Data {
            var buf=[UInt8(s.count >> 8),UInt8(s.count & 255)]
            for name in s {let bytes=Array(name.utf8);buf += [0,UInt8(bytes.count)]+bytes}
            return Data(buf)
        }
        func record(_ id:Int,_ until:Int=20251231)->Data {
            func packed(_ date:Int)->[UInt8] {(0..<4).map{UInt8((date>>(7*$0))&127)}}
            var body:[UInt8]=[0,UInt8(id),0,0,0]
            body+=packed(20250101);body+=packed(until);body += [0,0,0,2]
            body += [0,0,9,0,0,0,0,0,1,10,0,0,0,57]
            return Data(body)
        }
        let length=101
        var resources=["labels":dictionary((0..<length).map{"G\($0+1)"}),
                       "stops":dictionary((0..<length).map{"站"+String(UnicodeScalar(0x4e01+$0)!)}),
                       "ver.txt":Data("20251219".utf8)]
        let all=(0..<length).reduce(into:Data()){$0+=record($1)}
        let partial=(0..<length).reduce(into:Data()){$0+=record($1,$1==3 ? 22251227:20251231)}
        func read(_ bag:[String:Data])throws->LuluTimetableSnapshot.HistoricalRead {
            try LuluTimetableSnapshot.decodeHistoricalResources(bag,retrievedOn:"2026-12-02",etag:"test")
        }
        func strict(_ bag:[String:Data])->Bool {(try? LuluTimetableSnapshot.decodeResources(bag,retrievedOn:"2026-12-02")) != nil}
        resources["times.dat"]=all
        let good=try read(resources)
        try need(strict(resources) && good.omitted.isEmpty && good.snapshot.services.count==length,"普通排图")
        resources["times.dat"]=partial
        let older=try read(resources)
        try need(!strict(resources) && older.omitted==[3:"unsupportedValidity:20250101:22251227"]
                 && older.snapshot.services.count==100 && !older.snapshot.services.contains(where:{$0.id==3}),"不改变异常日期，也不丢同块其他车次")
        resources["duplicate.dat"]=record(3)
        try need((try? read(resources))==nil,"剔除行的编号也必须唯一")
        resources.removeValue(forKey:"duplicate.dat")
        resources["times.dat"]=partial.dropLast(1)
        try need((try? read(resources))==nil,"截断的块拒绝入库")
        resources["times.dat"]=partial.dropLast(record(100).count)
        try need((try? read(resources))==nil,"缺少源编号不能称覆盖全库")
        resources["times.dat"]=all;resources["second.txt"]=Data("20251220".utf8)
        try need((try? read(resources))==nil,"同包版号冲突")
        print("PASS 6 historical Lulu reader checks")
    }
}
