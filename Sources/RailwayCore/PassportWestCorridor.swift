import Foundation

/// Public evidence: Portable/xichang-evidence.json. Only this station pair has been
/// measured against both original GTFS curves; never use this as a general name alias.
extension LuluRoutePlan {
    public static func mappedWestAlignment(_ plans:[Self],date:String)->Self? {
        typealias Mark = (String,String,Int,String)
        let older:[Mark] = [
            ("北京西","BXP",0,"西长线"),("长阳村所","CYI",27,"京广线"),("良乡","LAP",31,"京广线"),
            ("涿州","ZXP",64,"京广线"),("高碑店","GBP",84,"京广线"),("徐水","XSP",122,"京广线"),("保定","BDP",146,"")]
        let newer:[Mark] = [
            ("北京西","BXP",0,"西长铁路"),("衙门口东","YMI",9,"西长铁路"),("后吕村","HIP",19,"西长铁路"),
            ("房山东","CYI",28,"西长铁路"),("良乡","LAP",31,"京广线"),("涿州","ZXP",64,"京广线"),
            ("高碑店","GBP",84,"京广线"),("徐水","XSP",122,"京广线"),("保定","BDP",146,"")]
        guard RailCivilDate.valid(date),"2024-11-01"<=date,date<="2026-11-01",let first=plans.first else{return nil}
        let reverse=first.nodes.first?.station=="保定"
        func fits(_ p:Self,old:Bool)->Bool {
            let rows=old ? older:newer
            let dates=old ? ["2025-12-19","2026-03-28"]:["2026-11-14","2026-11-20","2026-11-27"]
            guard dates.contains(p.edition),p.nodes.count==rows.count,p.edges.count==rows.count-1,p.stopIndices==[0,rows.count-1] else{return false}
            for i in rows.indices {
                let j=reverse ? rows.count-1-i:i,v=rows[j],n=p.nodes[i]
                guard n.station==v.0,n.code==v.1,n.kilometre==(reverse ? 146-v.2:v.2) else{return false}
                if i<p.edges.count && p.edges[i].lineName != rows[reverse ? j-1:j].3 {return false}
            }
            return true
        }
        guard plans.allSatisfy({fits($0,old:true) || fits($0,old:false)}),
              plans.contains(where:{fits($0,old:true)}) else{return nil}
        return plans.first(where:{fits($0,old:false)})
    }
}
