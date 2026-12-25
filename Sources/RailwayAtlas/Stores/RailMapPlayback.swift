import Foundation
import MapKit
import RailwayCore
import SwiftUI
import QuartzCore

// The link retains its target. Keep the playback owner weak.
@MainActor
private final class TrainFrameTarget: NSObject {
    weak var owner: RailMapPlayback?
    @objc func tick(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.advanceTrain(at: link.timestamp)
    }
}

struct ExperienceMapLine: Identifiable {
    let id: String
    let coordinates: [Coordinate]
    let colour: String?
    var uncertain = false
    var reference = false
}

@MainActor
final class RailMapPlayback: ObservableObject {
    enum Mode { case train, history }
    @Published private(set) var mode: Mode?
    @Published var seconds = 0.0
    @Published var speed = 60.0
    @Published var follow = true {
        didSet {
            // A paused player produces no marker ticks to update MapKit's zoom gestures.
            if follow != oldValue { map?.objectWillChange.send() }
        }
    }
    @Published private(set) var playing = false
    @Published private(set) var timetable: RailTimetable?
    @Published private(set) var region: RailHistoryRegion?
    @Published var historyIndex = 0
    var historyRate = 1.0
    var historyMonths = 0
    @Published var showUnknown = false { didSet { if mode == .history { drawHistory() } } }
    private weak var map: RailwayMapStore?
    private var route: RailTrackJourney?
    let guide = RideGuideStore()
    var playbackMap: RailwayMapStore? { map }
    var playbackTrack: RailTrackJourney? { route }
    var holdsZoom: Bool { mode == .train && follow && guide.zoomLocked }
    func browse() { guide.selectCamera(.sightseeing); follow = false }
    func userPanned() { if mode == .train && follow { follow = false } }
    func resumeFollowing() {
        map?.ridePlace = nil
        guide.selectCamera(.train); follow = true; updateTrain(forceCamera: true,time:simulatedSeconds)
    }
    func lockZoom(_ enabled: Bool) {
        guide.setLock(enabled ? map?.region.span : nil)
        if mode == .train { updateTrain(forceCamera: true) }
    }
    func inspectPlace(_ place: RidePlace) {
        browse(); map?.ridePlace = place; focus(.init(place.lat,place.lon), span: 0.045)
    }
    private var distances: [[Double]] = []
    private var stationMetres: [Double] = []
    private var work: Task<Void, Never>?
    private var previousRegion: MKCoordinateRegion?
    private var displayLink: CADisplayLink?
    private var lastFrame = 0.0
    private var lastText = 0.0
    private var simulatedSeconds = 0.0
    private var frameTarget = TrainFrameTarget()
    // MapKit can move the annotation and camera without rebuilding SwiftUI.
    var renderFrame: ((Coordinate, Bool) -> Bool)?
    // Read the same leg geometry as the marker, including curves and station stops.
    func nextCameraPoint() -> Coordinate? {
        guard playing, follow, mode == .train, let timetable, let route else { return nil }
        let now = timetable.playbackPosition(at: simulatedSeconds, waits: waits)
        guard now.phase == .running, waits[now.from]?.paused(simulatedSeconds) != true else { return nil }
        let next = timetable.playbackPosition(at: simulatedSeconds + min(25, max(3, speed * 0.25)), waits: waits)
        return route.coordinate(at: next, distances: distances)
    }

    fileprivate func advanceTrain(at now: Double) {
        guard playing, mode == .train, let timetable, now > lastFrame else { return }
        let end = Double(timetable.end * 60)
        simulatedSeconds = min(end, simulatedSeconds + (now - lastFrame) * speed)
        lastFrame = now
        if now - lastText >= 0.1 || simulatedSeconds >= end {
            seconds = simulatedSeconds
            lastText = now
        }
        updateTrain(time: simulatedSeconds)
        if simulatedSeconds >= end { pause() }
    }
    init(map: RailwayMapStore) { self.map = map }
    var historyDates: [String] {
        guard let region, let first = region.dates.first else { return [] }
        // An empty initial frame makes the first construction step visible.
        return [String((Int(first.prefix(4)) ?? 1900) - 1) + "-12-31"] + region.dates
    }
    var date: String { historyDates.indices.contains(historyIndex) ? historyDates[historyIndex] : "" }
    var visibleSegmentCount: Int { region?.segments.filter { $0.visible(on: date) }.count ?? 0 }
    var nextCall: String {
        guard let timetable else { return "" }
        let p = timetable.position(at: seconds)
        let dwell = p.phase == .dwelling
        guard let t = dwell ? timetable.stops[p.from].departure : timetable.stops[p.to].arrival,
              p.phase == .running || dwell else { return "" }
        return RailTimetable.clock(Double(t*60), includeSeconds:false) + (dwell ? " 发" : " 到")
    }
    private var night: [Int:NightRide] = [:]
    var hasNightEstimate: Bool { !night.isEmpty }
    @Published var simulateNightWait = true {
        didSet { if mode == .train { updateTrain(forceCamera:true,time:simulatedSeconds) } }
    }
    private var waits: [Int:NightRide] { simulateNightWait ? night : [:] }
    var simulationNote: String {
        guard simulateNightWait, let entry=night.sorted(by:{$0.key<$1.key}).first(where:{$0.key >= (timetable?.position(at:seconds).from ?? 0)}) else {
            return "按排图到发时刻在轨道上插值。未提供时刻的站所只用于确定路线。"
        }
        let w=entry.value
        return "模拟待避 · 参考同向同径路 \(w.samples) 趟日间列车，按区间里程推算停留约 \(Int((w.wait/60).rounded())) 分钟。时间和位置均为推算，未列入实际停站。"
    }
    var liveSpeed: String {
        guard let timetable else {return ""}
        let p=timetable.position(at:seconds)
        guard p.phase == .running, stationMetres.indices.contains(p.to),
              let start=timetable.stops[p.from].departure,let end=timetable.stops[p.to].arrival,
              waits[p.from]?.paused(seconds) != true else {return "0 km/h"}
        let duration=waits[p.from]?.running ?? Double((end-start)*60)
        return String(format:"%.0f km/h", (stationMetres[p.to]-stationMetres[p.from])*3.6/max(1,duration))
    }
    var trainStatus: String {
        guard let timetable else { return "" }
        let p = timetable.position(at: seconds), a = timetable.stops[p.from].station
        switch p.phase {
        case .running:
            if let wait=waits[p.from] {
                if wait.paused(seconds) { return "模拟待避 · 区间推算" }
                return "\(a) → \(timetable.stops[p.to].station) · 含推算"
            }
            return "\(a) → \(timetable.stops[p.to].station)"
        case .dwelling: return "停靠 · \(a)"
        case .arrived: return "已抵达 · \(a)"
        case .waiting: return "候车 · \(a)"
        case .unknown: return "时刻不完整 · 位置未知"
        }
    }
    var runDetails: String {
        guard let timetable, mode == .train else { return "" }
        let position = timetable.playbackPosition(at: seconds, waits: waits)
        guard position.phase != .unknown, stationMetres.indices.contains(position.from) else { return "" }
        let i = position.from
        var details: [String] = []
        var travelled = stationMetres[i], speed = 0.0
        if i + 1 < timetable.stops.count {
            let next = timetable.stops[i + 1]
            if let arrival = next.arrival {
                let remaining = max(0, Int(ceil(Double(arrival) - seconds / 60)))
                let time = RailTimetable.clock(Double(arrival * 60), includeSeconds: false)
                details.append("下一站 \(next.station) \(time)（\(remaining) 分后）")
                if position.phase == .running, let departure = timetable.stops[i].departure, arrival > departure {
                    let length = stationMetres[i + 1] - stationMetres[i]
                    travelled += length * position.fraction
                    speed = waits[i]?.paused(seconds) == true ? 0 : length * 3.6 / (waits[i]?.running ?? Double((arrival-departure)*60))
                }
            }
            if position.phase == .dwelling, let departure = timetable.stops[i].departure {
                details.append("本站还停 \(max(0, Int(ceil(Double(departure) - seconds / 60)))) 分")
            }
            if let plan = timetable.routing, plan.stopIndices.count == timetable.stops.count {
                let names = plan.edges[plan.stopIndices[i]..<plan.stopIndices[i + 1]].map(\.lineName)
                var seen = Set<String>()
                details.append(names.filter { seen.insert($0).inserted }.joined(separator: " / "))
            }
        }
        details.append(String(format: "已行 %.1f km", travelled / 1000))
        details.append("模拟 \(Int(speed.rounded())) km/h")
        details.append("已用 \(max(0, Int(seconds / 60) - timetable.start)) 分")
        details.append("终到 \(RailTimetable.clock(Double(timetable.end * 60), includeSeconds: false))")
        if timetable.id.hasPrefix("sample:") { details.append("参考模拟 · "+timetable.timeZone) }
        if timetable.id.hasPrefix("gtfs:") { details.append("GTFS "+timetable.timeZone) }
        return details.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    func start(_ timetable: RailTimetable, route: RailTrackJourney, continuing: Bool = false) throws {
        try route.validate(for: timetable)
        map?.ridePlace = nil
        if continuing { guide.advanced() } else { guide.reset(timetable); follow = true }
        map?.clearLineFocus()
        pause()
        rememberCamera()
        var playback = timetable
        let library = timetable.id.hasPrefix("sample:") ? nil : map?.journeyWorkspace.library.lulu
        if playback.routing == nil, playback.routingIssue == nil, !playback.id.hasPrefix("national:") {
            playback.routing = library?.playbackPlan(for: playback)
        }
        night = library?.nightRides(for: playback) ?? [:]
        self.timetable = playback; self.route = route; region = nil; mode = .train
        distances = route.cumulativeDistances()
        stationMetres = [0]
        for leg in distances { stationMetres.append((stationMetres.last ?? 0) + (leg.last ?? 0)) }
        seconds = Double(timetable.start * 60); simulatedSeconds = seconds
        map?.historyMapActive = false
        let reference = (route.referenceLegs ?? []).enumerated().map {
            ExperienceMapLine(id: "\(route.id)/reference/\($0.offset)", coordinates: $0.element, colour: "#788188", reference: true)
        }
        map?.experienceLines = reference + route.legs.enumerated().map {
            ExperienceMapLine(id: "\(route.id)/\($0.offset)", coordinates: $0.element, colour: nil)
        }
        map?.experienceGeometryRevision += 1
        if !continuing, let point = route.legs.first?.first { focus(point, span: 0.12) }
        updateTrain()
        play()
    }
    func start(_ region: RailHistoryRegion) {
        guide.reset()
        map?.ridePlace = nil
        map?.clearLineFocus()
        pause()
        rememberCamera()
        self.region = region; timetable = nil; route = nil; mode = .history
        distances = []; stationMetres = []
        historyIndex = 0
        map?.historyMapActive = true
        map?.experienceMarker = nil
        if let map {
            let b = region.bounds
            map.region = MKCoordinateRegion(center: b.center.location,
                span: MKCoordinateSpan(latitudeDelta: max(0.05, (b.north - b.south) * 1.2),
                                       longitudeDelta: max(0.05, (b.east - b.west) * 1.2)))
            map.cameraRevision += 1
        }
        drawHistory()
    }
    func seek(_ value: Double) {
        if let timetable, mode == .train {
            seconds = max(Double(timetable.start * 60), min(Double(timetable.end * 60), value))
            simulatedSeconds = seconds
            lastFrame = CACurrentMediaTime()
            updateTrain(forceCamera: true)
        } else if mode == .history {
            historyIndex = max(0, min(historyDates.count - 1, Int(value)))
            drawHistory()
        }
    }
    func toggle() { if playing { pause() } else { play() } }
    func pause() {
        let wasFollowing = playing && mode == .train && follow
        if playing && mode == .train { seconds = simulatedSeconds }
        playing = false
        if wasFollowing,let map {map.supplementTracks(map.viewportBounds)}
        displayLink?.invalidate(); displayLink = nil
        work?.cancel(); work = nil
    }
    func play() {
        guard mode != nil else { return }
        pause()
        if mode == .train, let timetable, seconds >= Double(timetable.end * 60) { seek(Double(timetable.start * 60)) }
        if mode == .history, historyIndex >= historyDates.count - 1 { seek(0) }
        playing = true
        if mode == .train {
            simulatedSeconds = seconds
            lastFrame = CACurrentMediaTime()
            lastText = lastFrame
            frameTarget.owner = self
            #if os(macOS)
            let link = (NSApp?.keyWindow?.screen ?? NSScreen.main)?.displayLink(target: frameTarget, selector: #selector(TrainFrameTarget.tick(_:)))
            #else
            let link: CADisplayLink? = CADisplayLink(target: frameTarget, selector: #selector(TrainFrameTarget.tick(_:)))
            #endif
            if let link {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                displayLink = link
                link.add(to: .main, forMode: .common)
            } else {
                work = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                        guard let self else { return }
                        self.advanceTrain(at: CACurrentMediaTime())
                    }
                }
            }
            return
        }
        work = Task { [weak self] in
            var last = ProcessInfo.processInfo.systemUptime, elapsed = 0.0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let self, self.playing else { return }
                let now = ProcessInfo.processInfo.systemUptime, delta = now - last
                last = now
                if self.mode == .history {
                    elapsed += delta
                    if elapsed >= 1.5 / max(1, self.historyRate) {
                        elapsed = 0
                        self.seek(Double(self.nextHistoryIndex))
                        if self.historyIndex >= self.historyDates.count - 1 { self.pause() }
                    }
                }
            }
        }
    }
    private var nextHistoryIndex: Int {
        let dates = historyDates
        guard historyMonths > 0, dates.indices.contains(historyIndex) else { return historyIndex + 1 }
        let p = dates[historyIndex].split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return historyIndex + 1 }
        let month = p[0] * 12 + p[1] - 1 + historyMonths
        let end = String(format: "%04d-%02d-31", month / 12, month % 12 + 1)
        return min(dates.count - 1, max(historyIndex + 1, dates.lastIndex(where: { $0 <= end }) ?? 0))
    }

    func stop() {
        guide.reset()
        map?.ridePlace = nil
        pause(); mode = nil; distances = []; stationMetres = []; night = [:]
        map?.experienceLines = []; map?.experienceMarker = nil
        map?.historyMapActive = false; map?.experienceGeometryRevision += 1
        if let previousRegion { map?.region = previousRegion; map?.cameraRevision += 1 }
        previousRegion = nil
    }
    private func rememberCamera() { if previousRegion == nil { previousRegion = map?.region } }
    private func focus(_ point: Coordinate, span: Double? = nil) {
        guard let map else { return }
        map.region = MKCoordinateRegion(center: point.location,
            span: span.map { MKCoordinateSpan(latitudeDelta: $0, longitudeDelta: $0 * 1.4) }
                ?? (holdsZoom ? guide.lockedSpan : nil) ?? map.region.span)
        map.cameraRevision += 1
    }
    private func updateTrain(forceCamera: Bool = false, time: Double? = nil) {
        guard let timetable, let route, let map else { return }
        let point = route.coordinate(at: timetable.playbackPosition(at: time ?? seconds, waits: waits), distances: distances)
        if !forceCamera && time != nil && map.experienceMarker == point { return }
        if !forceCamera, time != nil, let point, map.mapMode == .apple, renderFrame?(point, follow) == true {
            map.experienceMarker = point
            return
        }
        map.experienceMarker = point
        map.objectWillChange.send()
        if follow, let point, forceCamera || time != nil { focus(point) }
    }
    private func drawHistory() {
        guard let region, let map else { return }
        map.experienceLines = region.segments.compactMap { segment in
            if segment.visible(on: date) {
                return ExperienceMapLine(id: segment.id, coordinates: segment.coordinates,
                                         colour: segment.colour ?? "#2DAD87")
            }
            if let construction = segment.construction, RailDatedSegment.upperBound(construction) <= date,
               let opened = segment.opened, RailDatedSegment.upperBound(opened) > date {
                return ExperienceMapLine(id: segment.id, coordinates: segment.coordinates, colour: "#DE9946", uncertain: true)
            }
            if showUnknown, segment.opened == nil {
                return ExperienceMapLine(id: segment.id, coordinates: segment.coordinates, colour: "#819096", uncertain: true)
            }
            return nil
        }
        map.experienceGeometryRevision += 1
    }
}
