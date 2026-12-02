import Foundation

// The artifact is generated from fixed public sources; it contains no journey IDs,
// ticket dates, account information or source-specific passenger fares.
struct PassportRailFerry: Decodable {
    static let fingerprint="94dde020a7adfd411a92352fdd6206738727fa037fa6de934d3f98aa0a962524"
    struct Service: Decodable {
        let key,fromStation,toStation:String
        let aliases,originDays:[String]
        let departure,arrival,operatingKm:Int
    }
    let version,osmWay,osmVersion:Int
    let track:[[Int]],service:Service
    static func read(_ resource:URL)throws -> Self? {
        guard let s=try? resource.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              s.isRegularFile==true,s.isSymbolicLink != true,(1...40000).contains(s.fileSize ?? 0) else{return nil}
        let raw=try Data(contentsOf:resource)
        guard PassportCorridorTrack.hash(raw)==fingerprint else{throw DataError.invalid("历史铁路轮渡轨迹与来源校验值不符")}
        return try JSONDecoder().decode(Self.self,from:raw)
    }
    func match(_ leg:HistoricalPassengerRoutes.Evidence) -> [Coordinate]? {
        let stops=leg.table.stops
        guard version==1,osmWay==25172513,osmVersion==21,service.key=="240000Z5010I",
              !leg.corridorDistance,stops.count==2,
              stops.map(\.station)==[service.fromStation,service.toStation],
              leg.trainNumbers==Set(service.aliases),
              !LuluRouteDatabase.trainNames(leg.table.train).isDisjoint(with:leg.trainNumbers),
              let origin=leg.originDay,service.originDays.contains(origin),
              RailCivilDate.addingDays(service.departure/1440,to:origin)==leg.table.serviceDate,
              stops[0].departure==service.departure%1440,
              stops[1].arrival==service.arrival-(service.departure/1440)*1440,
              leg.kilometres.count==2,leg.kilometres[0]==0,leg.kilometres[1]>0,
              (2...5000).contains(track.count),track.allSatisfy({$0.count==2}) else{return nil}
        let p=track.map{Coordinate(Double($0[0])/1e7,Double($0[1])/1e7)}
        return p.allSatisfy(\.isValid) ? p:nil
    }
}
