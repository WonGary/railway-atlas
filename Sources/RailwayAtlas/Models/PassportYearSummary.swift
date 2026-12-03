import Foundation
import RailwayCore

/// 一年的实乘统计：只算归属本人且标为“已乘坐”的记录；里程只含能完整匹配轨迹的区间。
struct PassportYearSummary {
    let year: String
    let rides: [RailJourney]
    let sections: [PassportFootprint.Section]

    init(year: String, rides: [RailJourney], sections: [PassportFootprint.Section]) {
        self.year = year
        self.rides = rides.filter { $0.isPersonalTravel && $0.date.hasPrefix(year) }
            .sorted { ($0.date, $0.departure) < ($1.date, $1.departure) }
        self.sections = sections.filter { $0.journey.date.hasPrefix(year) }
    }

    /// 有实乘记录的年份，新的在前。
    static func years(_ rides: [RailJourney]) -> [String] {
        Set(rides.filter(\.isPersonalTravel).map { String($0.date.prefix(4)) }
            .filter { $0.count == 4 && $0.allSatisfy(\.isNumber) }).sorted(by: >)
    }

    var metres: Double { sections.reduce(0) { $0 + $1.metres } }
    var stations: Int { Set(rides.flatMap { [$0.from, $0.to] }.filter { !$0.isEmpty }).count }
    var trains: Int { Set(rides.map(\.train).filter { !$0.isEmpty }).count }
    var unmatched: Int { rides.count - sections.count }
    /// 自动补全的区段长度（已含在 `metres` 里）。
    var inferredMetres: Double { sections.reduce(0) { $0 + $1.inferredMetres } }

    /// 1–12 月各几次。
    var months: [Int] {
        var counts = Array(repeating: 0, count: 12)
        for ride in rides {
            let parts = ride.date.split(separator: "-")
            if parts.count >= 2, let month = Int(parts[1]), (1...12).contains(month) { counts[month - 1] += 1 }
        }
        return counts
    }

    /// 按车次首字母归类；数字车次归“普速”。
    var kinds: [(name: String, count: Int)] {
        let names: [Character: String] = ["G": "高速", "D": "动车", "C": "城际", "Z": "直达", "T": "特快", "K": "快速"]
        var counts = [String: Int]()
        for ride in rides where !ride.train.isEmpty {
            let key = ride.train.first.flatMap { names[Character($0.uppercased())] } ?? "普速"
            counts[key, default: 0] += 1
        }
        let order = ["高速", "动车", "城际", "直达", "特快", "快速", "普速"]
        return order.compactMap { name in counts[name].map { (name, $0) } }
    }

    var topTrain: (train: String, count: Int)? {
        let counts = Dictionary(grouping: rides.map(\.train).filter { !$0.isEmpty }, by: { $0 }).mapValues(\.count)
        guard let best = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), best.value > 1 else { return nil }
        return (best.key, best.value)
    }

    var topRoute: (route: String, count: Int)? {
        let counts = Dictionary(grouping: rides.filter { !$0.from.isEmpty && !$0.to.isEmpty }.map { "\($0.from) → \($0.to)" }, by: { $0 })
            .mapValues(\.count)
        guard let best = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), best.value > 1 else { return nil }
        return (best.key, best.value)
    }

    var longest: PassportFootprint.Section? { sections.max { $0.metres < $1.metres } }
    var first: RailJourney? { rides.first }
    var last: RailJourney? { rides.last }

    func kilometres(_ metres: Double) -> String {
        (metres / 1000).formatted(.number.precision(.fractionLength(0)))
    }
}
