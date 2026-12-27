import Foundation
import MapKit
import RailwayCore

private struct TileAttempt: Sendable {
    let key: RailTileKey
    let result: RailTileResult?
    let error: String?
}

extension RailwayMapStore {
    @discardableResult
    private func acceptTile(_ result: RailTileResult) -> Bool {
        // A cell evicted from memory must not regain historical completeness
        // merely because a later partial result reintroduces the same key.
        completeMetroKeys.formIntersection(tileFeatures.keys)
        guard let features = RailTileContinuity.accepting(result, existing: tileFeatures[result.key],
            existingFallback: fallbackKeys.contains(result.key)) else { return false }
        tileFeatures[result.key] = features
        // Expiry does not undo spatial completeness. Partial additions must
        // never revoke evidence already learned for this source and cell.
        if result.key.layer == .metroNetwork && result.coverageComplete && !result.snapshot && !result.fallback {
            completeMetroKeys.insert(result.key)
        }
        tileOrigins[result.key] = result.provider
        if result.fallback { fallbackKeys.insert(result.key) }
        else { fallbackKeys.remove(result.key) }
        return true
    }

    func viewportChanged(_ value: MKCoordinateRegion, width: Double? = nil, height: Double? = nil) {
        guard value.usableForRailMap, width.map({ $0.isFinite && $0 > 0 }) ?? true,
              height.map({ $0.isFinite && $0 > 0 }) ?? true else { return }
        region = value
        if let width { viewportWidth = max(320, width) }
        if let height { viewportHeight = max(100, height) }
        rebuildVisible()
        refreshViewport()
    }

    func refreshViewport(force: Bool = false) {
        scheduleStationLayouts()
        supplementTracks(MapBounds(region:region))
        loadViewportDirections()
        guard mapMode != .offline else { refreshOfflineTracks();return }
        let plan = RailTilePlan(bounds: MapBounds(region: region), width: viewportWidth)
        guard force || lastTileKeys != plan.keys else { return }
        lastTileKeys = plan.keys
        viewportWork?.cancel()
        refreshMetro(keys: plan.keys.filter { $0.layer.isMetro }, force: force)
        wikiWork?.cancel()
        paletteWork?.cancel()
        paletteWork = nil
        paletteAttempted = []
        wikiWork = nil
        wikiAttempted = []
        wikiColourLoading = false
        let generation = UUID()
        viewportGeneration = generation
        // A new viewport invalidates an in-flight first assembly. With no
        // track tiles (offline cache or upstream outage), there may be no
        // later response to merge the already loaded urban network.
        if showsNationalMetroOverview, nationalMetroSnapshot != nil,
           tileFeatures.isEmpty, onlineLines.isEmpty, onlineStations.isEmpty {
            publishTiles()
        }
        requestFirstFrame(plan,generation:generation)
        let repository = tileRepository, source = tileSource
        let online = mapMode == .apple
        tileZoom = plan.zoom
        onlineLoading = true
        onlineStatus = online ? "读取缓存并更新视野…" : "读取视野内缓存…"
        onlineError = nil
        failedTiles = 0
        railAccessPaused = false
        fallbackTiles = 0
        tilesExpected = plan.keys.filter { !$0.layer.isMetro }.count
        tilesReady = 0
        viewportWork = Task { [weak self] in
            do {
                if !force { try await Task.sleep(for: .milliseconds(65)) }
                let cached = try await repository.viewportCached(plan.keys, source: source)
                guard !Task.isCancelled, let self, self.viewportGeneration == generation else { return }
                var received = Set(cached.map(\.key))
                var replacements = Set(cached.filter {
                    !$0.fallback && (!$0.key.layer.isMetro || (!$0.stale && !$0.snapshot))
                }.map(\.key))
                let bounds = MapBounds(region: self.region)
                let retained = RailTileContinuity.retainedKeys(existing: Set(self.tileFeatures.keys),
                    requested: plan.keys, ready: replacements, bounds: bounds)
                self.tileFeatures = self.tileFeatures.filter { retained.contains($0.key) }
                self.tileOrigins = self.tileOrigins.filter { retained.contains($0.key) }
                self.fallbackKeys.formIntersection(retained)
                for result in cached {
                    self.acceptTile(result)
                }
                let missingTracks = plan.keys.filter {
                    !$0.layer.isMetro && !replacements.contains($0)
                }
                if !missingTracks.isEmpty {
                    let parents = try await repository.cachedParents(missingTracks, source: source)
                    guard !Task.isCancelled, self.viewportGeneration == generation else { return }
                    for parent in parents where self.tileFeatures[parent.key] == nil {
                        self.tileFeatures[parent.key] = parent.features
                        self.tileOrigins[parent.key] = parent.provider
                    }
                }
                self.tilesReady = received.filter { !$0.layer.isMetro }.count
                if !self.tileFeatures.isEmpty || !self.onlineLines.isEmpty || !self.onlineStations.isEmpty {
                    self.publishTiles()
                }
                let initialStats = try await repository.stats()
                guard !Task.isCancelled,self.viewportGeneration==generation else{return}
                self.cacheStats=initialStats
                guard online else {
                    self.onlineLoading = false
                    self.onlineStatus = "缓存覆盖 \(self.tilesReady)/\(self.tilesExpected) · Z\(plan.zoom)"
                    if self.tilesReady < self.tilesExpected {
                        self.onlineError = "当前缩放还有未缓存区域。可缩小查看概览，或切回“全国在线”补齐；空白不表示没有铁路。"
                    }
                    return
                }
                self.onlineStatus = "补充铁路细节 \(self.tilesReady)/\(self.tilesExpected)"
                let fresh = Set(cached.filter { !$0.stale && (!$0.fallback || !force) }.map(\.key))
                let pending = plan.keys.filter { !$0.layer.isMetro && !fresh.contains($0) }
                let stations = pending.filter{$0.layer.isStations}
                let tracks = pending.filter{!$0.layer.isStations}
                var remaining = [RailTileKey]()
                // Interleave the two layers in centre-first order. Do not queue all
                // station work behind an entire screen of large track tiles.
                for i in 0..<max(stations.count,tracks.count) {
                    if i<tracks.count {remaining.append(tracks[i])}
                    if i<stations.count {remaining.append(stations[i])}
                }
                var dirty=false
                var running = 0
                var lastPublished = Date.distantPast
                var staleCount = 0
                await withTaskGroup(of: TileAttempt.self) { group in
                    func fillSlots() {
                        while running < 6, !remaining.isEmpty, !Task.isCancelled {
                            let key = remaining.removeFirst()
                            running += 1
                            group.addTask {
                                do {
                                    return TileAttempt(key: key, result: try await repository.load(key, source: source, refresh: force), error: nil)
                                } catch {
                                    return TileAttempt(key: key, result: nil, error: error.localizedDescription)
                                }
                            }
                        }
                    }
                    fillSlots()
                    while let attempt = await group.next() {
                        guard !Task.isCancelled, self.viewportGeneration == generation else { group.cancelAll(); break }
                        running -= 1
                        if let result = attempt.result {
                            received.insert(result.key)
                            if !result.fallback { replacements.insert(result.key) }
                            let retained = RailTileContinuity.retainedKeys(existing: Set(self.tileFeatures.keys),
                                requested: plan.keys, ready: replacements, bounds: MapBounds(region: self.region))
                            self.tileFeatures = self.tileFeatures.filter { retained.contains($0.key) }
                            self.tileOrigins = self.tileOrigins.filter { retained.contains($0.key) }
                            self.fallbackKeys.formIntersection(retained)
                            // A stale result is the same primary we already published.
                            // A failed refresh must not trigger a second full assembly.
                            if !result.cached || !cached.contains(where: {
                                $0.key==result.key && $0.provider==result.provider && $0.fallback==result.fallback
                            }) {
                                if self.acceptTile(result) {dirty=true}
                            }
                            if result.stale { staleCount += 1 }
                        } else {
                            self.failedTiles += 1
                            self.onlineError = attempt.error
                        }
                        self.tilesReady = received.filter { !$0.layer.isMetro }.count
                        self.onlineStatus = self.tilesReady == self.tilesExpected ? "轨道已就绪" : "加载视野内铁路 \(self.tilesReady)/\(self.tilesExpected)"
                        if dirty && Date().timeIntervalSince(lastPublished) > 0.8 {
                            dirty=false
                            self.publishTiles()
                            let statuses=await repository.sourceStatus()
                            guard !Task.isCancelled,self.viewportGeneration==generation else {group.cancelAll();break}
                            self.sourceStates=statuses
                            lastPublished = .now
                        }
                        fillSlots()
                    }
                }
                guard !Task.isCancelled, self.viewportGeneration == generation else { return }
                if dirty {self.publishTiles()}
                self.onlineLoading = false
                let finalStats=try await repository.stats()
                let sources=await repository.sourceStatus()
                let paused=await repository.primaryPaused(source)
                guard !Task.isCancelled,self.viewportGeneration==generation else{return}
                self.cacheStats=finalStats
                self.sourceStates=sources
                if paused || self.fallbackTiles>0 { self.supplementTracks(MapBounds(region:self.region)) }
                self.railAccessPaused=paused
                if self.railAccessPaused {
                    self.onlineStatus="主图源暂停 · 备用 \(self.fallbackTiles) 块 · 已加载 \(self.tilesReady)/\(self.tilesExpected)"
                    self.onlineError=self.failedTiles>0 ? "主图源暂停，保留本地资料并使用可用的独立数据源。" : nil
                } else if self.failedTiles > 0 {
                    self.onlineStatus = "已加载 \(self.tilesReady)/\(self.tilesExpected) · \(self.failedTiles) 块待重试"
                } else if staleCount > 0 {
                    self.onlineStatus = "使用已有缓存 · 部分更新暂不可用"
                } else {
                    self.onlineStatus = self.fallbackTiles > 0 ? "视野已缓存 · \(self.fallbackTiles) 块使用备用源" : "视野已缓存 · Z\(plan.zoom)"
                }
            } catch {
                guard !Task.isCancelled, let self, self.viewportGeneration == generation else { return }
                self.onlineLoading = false
                self.onlineError = error.localizedDescription
                self.onlineStatus = "当前视野加载未完成"
            }
        }
    }

    /// The active attempt has no retry deadline until its result arrives.
    /// Derive it from the existing scheduler state, without adding map-store
    /// properties that would require a separate integration hook.
    private var activeMetroKey: RailTileKey? {
        metroKeys.first {
            metroAttempts[$0, default: 0] > 0
                && !metroCompleted.contains($0) && metroRetryAfter[$0] == nil
        }
    }

    /// Keep one relation job across track-tile changes. Newly exposed spatial
    /// cells join the queue; a request that left the buffered view is cancelled.
    func refreshMetro(keys: [RailTileKey], force: Bool) {
        let wanted = Set(keys)
        let sourceChanged = metroTaskSource != tileSource
        let reset = force || sourceChanged || mapMode != .apple
        let obsolete = activeMetroKey.map { !wanted.contains($0) } ?? false
        var draining: Task<Void, Never>?
        if reset || obsolete || keys.isEmpty {
            draining = metroWork
            draining?.cancel()
            metroWork = nil
            metroGeneration = UUID()
        }
        if reset {
            metroCompleted = []
            metroAttempts = [:]
            metroRetryAfter = [:]
            metroNeedsRetry = false
        }
        metroKeys = keys
        metroCompleted.formIntersection(wanted)
        metroAttempts = metroAttempts.filter { wanted.contains($0.key) }
        metroRetryAfter = metroRetryAfter.filter { wanted.contains($0.key) }
        metroTaskSource = tileSource
        guard mapMode == .apple, !keys.isEmpty else { metroLoading = false; return }
        guard metroWork == nil else { return }
        guard keys.contains(where: { !metroCompleted.contains($0) }) else { metroLoading = false; return }
        let id = metroGeneration, repository = tileRepository, source = tileSource
        let previousWork = draining
        metroLoading = true
        metroStatus = "补充线路归属 · 已知线路先用本地配色"
        metroWork = Task { [weak self] in
            // Do not overlap a cancelled job's two Overpass transfers with
            // the replacement job while URLSession is draining cancellation.
            await previousWork?.value
            try? await Task.sleep(for: .milliseconds(220))
            var failures = Set<RailTileKey>(), snapshots = Set<RailTileKey>(), replacements = Set<RailTileKey>()
            while let self, !Task.isCancelled, self.metroGeneration == id {
                let current = Set(self.metroKeys)
                failures.formIntersection(current)
                snapshots.formIntersection(current)
                replacements.formIntersection(current)
                let pending = self.metroKeys.filter { !self.metroCompleted.contains($0) }
                guard !pending.isEmpty else { break }
                guard let key = pending.first(where: { self.metroRetryAfter[$0, default: .distantPast] <= .now }) else {
                    self.metroLoading = false
                    self.metroStatus = "部分线路归属待补齐 · 稍后自动重试"
                    // A short cancellable wait also lets newly exposed cells
                    // join immediately when the camera moves within this city.
                    try? await Task.sleep(for: .milliseconds(500))
                    continue
                }
                self.metroLoading = true
                self.metroRetryAfter.removeValue(forKey: key)
                self.metroAttempts[key, default: 0] += 1
                var needsRetry = false
                do {
                    let result = try await repository.load(key, source: source, refresh: force)
                    guard !Task.isCancelled, self.metroGeneration == id else { return }
                    needsRetry = result.stale
                    if result.snapshot { snapshots.insert(key) } else { snapshots.remove(key) }
                    if result.stale { failures.insert(key) } else { failures.remove(key) }
                    if self.metroKeys.contains(key) {
                        self.acceptTile(result)
                        if !result.stale && !result.snapshot { replacements.insert(key) }
                        let retained = RailTileContinuity.retainedKeys(existing: Set(self.tileFeatures.keys),
                            requested: self.lastTileKeys, ready: replacements, bounds: MapBounds(region: self.region))
                        self.tileFeatures = self.tileFeatures.filter { retained.contains($0.key) }
                        self.tileOrigins = self.tileOrigins.filter { retained.contains($0.key) }
                        self.fallbackKeys.formIntersection(retained)
                        self.publishTiles()
                    }
                } catch {
                    guard !Task.isCancelled, self.metroGeneration == id else { return }
                    failures.insert(key)
                    needsRetry = true
                }
                let attempt = self.metroAttempts[key, default: 1]
                self.metroNeedsRetry = !failures.isEmpty
                if needsRetry, attempt <= self.metroRetryDelays.count {
                    self.metroRetryAfter[key] = Date().addingTimeInterval(self.metroRetryDelays[attempt - 1])
                } else {
                    self.metroCompleted.insert(key)
                    self.metroRetryAfter.removeValue(forKey: key)
                }
            }
            guard let self, !Task.isCancelled, self.metroGeneration == id else { return }
            self.metroWork = nil
            self.metroLoading = false
            self.metroStatus = !snapshots.isEmpty ? "使用内置 OSM 线路快照 · 在线更新暂不可用，可重试" :
                !failures.isEmpty ? "部分线路归属待补齐 · 已保留现有配色，可重试" : "线路归属已缓存 · 本地配色可离线使用"
            self.sourceStates = await repository.sourceStatus()
            self.cacheStats = (try? await repository.stats()) ?? self.cacheStats
        }
    }

    func publishTiles() {
        assemblyNeedsUpdate = true
        // At most one CPU worker. Incoming tiles coalesce into its next pass;
        // cancelling a detached task does not stop synchronous Swift work.
        guard assemblyTask == nil, mapMode != .offline else { return }
        let id = UUID()
        assemblyID = id
        assemblyTask = Task { [weak self] in
          while let self, !Task.isCancelled, self.assemblyID == id, self.mapMode != .offline {
            // Coalesce bursts without delaying the first render behind network
            // completion.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, self.assemblyID == id else { return }
            self.assemblyNeedsUpdate = false
            let generation = self.viewportGeneration, source = self.tileSource
            let tiles = self.tileFeatures, palette = self.paletteRecords, wiki = self.wikiRecords
            let requested = self.lastTileKeys, fallback = self.fallbackKeys
            let enrich = self.enrichWikiColours, ledger = self.identityLedger
            let preview = self.tileZoom >= 10 && (28.3...29.0).contains(self.region.center.latitude)
                && (115.5...116.3).contains(self.region.center.longitude) ? self.metroPreview : nil
            let overview = self.showsNationalMetroOverview ? self.nationalMetroSnapshot : nil
            self.recordAssemblyPass()
            let worker = Task.detached(priority: .userInitiated) {
                let result = RailFeatureAssembler.assemble(tiles: tiles, palette: palette, wiki: wiki,
                                               enrichWiki: enrich, ledger: ledger, preview: preview,
                                               requested: requested, fallbackKeys: fallback)
                let features = NationalMetroDisplay.merging(overview, into: result.features,
                    palette: palette, wiki: wiki, enrichWiki: enrich)
                guard !Task.isCancelled else { return nil as (RailAssembly, RailTileFeatures, PreparedMapData)? }
                return (result, features, PreparedMapData(lines: features.lines, stations: features.stations))
            }
            let value = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, self.assemblyID == id, self.mapMode != .offline else { return }
            // A previous viewport/source cannot replace the one now on screen.
            guard generation == self.viewportGeneration, source == self.tileSource, let (result, features, prepared) = value else {
                if self.assemblyNeedsUpdate { continue }
                self.assemblyTask = nil
                return
            }
            self.applyingConfiguration = true
            self.identityLedger = result.ledger
            // Only retire the overview when a replacement is ready to draw.
            self.committedRailKeys=Set(tiles.compactMap { key,value in
                guard !key.layer.isMetro else{return nil}
                if fallback.contains(key) {
                    if value.lines.isEmpty && value.stations.isEmpty{return nil}
                    if !key.layer.isStations,key.tile.z<=10,
                       !value.lines.contains(where:{RailSpeed.maximum(in:$0.tags) != nil}) {return nil}
                }
                return key
            })
            for key in requested where !key.layer.isMetro && !key.layer.isStations && !self.committedRailKeys.contains(key) {
                let inherited=tiles.contains { parent,value in
                    guard !parent.layer.isMetro,!parent.layer.isStations,parent.tile.z<key.tile.z,!fallback.contains(parent),
                          !value.lines.isEmpty else{return false}
                    let shift=key.tile.z-parent.tile.z
                    return key.tile.x>>shift==parent.tile.x && key.tile.y>>shift==parent.tile.y
                }
                if inherited {self.committedRailKeys.insert(key)}
            }
            self.onlineLines = features.lines
            self.onlineStations = features.stations
            if !self.hiddenRoutes.isEmpty {
                var hidden = self.hiddenRoutes
                for route in self.onlineLines.flatMap({ $0.routes ?? [] }) where route.visibilityKey != route.sourceVisibilityKey {
                    if hidden.remove(route.sourceVisibilityKey) != nil { hidden.insert(route.visibilityKey) }
                }
                if hidden != self.hiddenRoutes { self.hiddenRoutes = hidden }
            }
            self.showsMetroPreview = result.usesPreview
            self.fallbackTiles = self.fallbackKeys.count
            self.activeProviders = Set(self.tileOrigins.values).sorted().joined(separator: " · ")
            self.rebuildIndex(precomputed: prepared)
            self.applyingConfiguration = false
            self.rebuildVisible()
            self.loadPaletteIfNeeded()
            self.loadWikiColoursIfNeeded()
            if !self.assemblyNeedsUpdate {
                self.assemblyTask = nil
                return
            }
          }
        }
    }

    func loadPaletteIfNeeded() {
        guard mapMode != .offline, paletteWork == nil else { return }
        let needed = colourRequests.palette.filter { !paletteAttempted.contains($0.key) }
        let routes = needed.sorted { $0.key < $1.key }.map(\.value)
        guard !routes.isEmpty else { return }
        paletteAttempted.formUnion(needed.keys)
        let requestedKeys = Set(needed.keys)
        let generation = viewportGeneration, repository = tileRepository, online = mapMode == .apple
        paletteWork = Task { [weak self] in
            let records = try? await repository.paletteColours(for: routes, online: online)
            guard let self, !Task.isCancelled, self.viewportGeneration == generation else { return }
            let changed = records?.contains { key, record in
                guard requestedKeys.contains(key) else { return false }
                return self.paletteRecords[key]?.hex != record.hex
                    || self.paletteRecords[key]?.url != record.url
            } ?? false
            if let records { self.paletteRecords.merge(records) { _, new in new } }
            self.paletteWork = nil
            if changed { self.publishTiles() }
            else { self.loadPaletteIfNeeded() }
        }
    }

    func loadWikiColoursIfNeeded() {
        guard mapMode != .offline, enrichWikiColours, wikiWork == nil else { return }
        let needed = colourRequests.wiki.filter { !wikiAttempted.contains($0.key) }
            .sorted { $0.key < $1.key }.prefix(50)
        let routes = needed.map(\.value)
        guard !routes.isEmpty else { return }
        wikiAttempted.formUnion(needed.map(\.key))
        let generation = viewportGeneration, repository = tileRepository
        let online = mapMode == .apple
        wikiColourLoading = online
        wikiColourStatus = online ? "正在补充百科线路色…" : "读取百科配色缓存…"
        wikiWork = Task { [weak self] in
            do {
                let update = try await repository.wikiColours(for: routes, online: online)
                guard let self, !Task.isCancelled, self.viewportGeneration == generation else { return }
                let changed = update.records.contains { key, record in
                    self.wikiRecords[key]?.hex != record.hex
                        || (record.hex != nil && (self.wikiRecords[key]?.sourceURL != record.sourceURL
                            || self.wikiRecords[key]?.sourceName != record.sourceName))
                }
                self.wikiRecords.merge(update.records) { _, new in new }
                self.wikiColourStatus = update.message
                self.wikiColourLoading = false
                self.wikiWork = nil
                if changed { self.publishTiles() }
                else { self.loadWikiColoursIfNeeded() }
            } catch {
                guard let self, !Task.isCancelled, self.viewportGeneration == generation else { return }
                self.wikiColourStatus = "百科服务暂不可用 · 保留已有线路色"
                self.wikiColourLoading = false
                self.wikiWork = nil
            }
        }
    }

    func applySource() {
        do {
            let source = try RailwayTileRepository.normalizeSource(sourceDraft)
            tileSource = source
            UserDefaults.standard.set(source, forKey: "railway.tileSource")
            committedRailKeys = []
            tileFeatures = [:]
            tileOrigins = [:]
            fallbackKeys = []
            completeMetroKeys = []
            identityLedger = RailIdentityLedger()
            publishTiles()
            refreshViewport(force: true)
        } catch { showMessage(error.localizedDescription, error: true) }
    }

    func retryViewport() {
        Task {
            await tileRepository.retrySources(respectDenials:true)
            // Cancel/drain the active job and reset attempts/deadlines together;
            // clearing only completed keys makes old attempts look active.
            refreshViewport(force: true)
        }
    }

    func importCache(_ url: URL) {
        guard !isLoading else { return }
        isLoading = true
        Task {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() }; isLoading = false }
            do {
                let count = try await tileRepository.importCache(from: url)
                cacheStats = try await tileRepository.stats()
                showMessage("已合并 \(count) 块铁路缓存，可在“仅使用缓存”模式浏览。")
                lastTileKeys = []
                if mapMode == .offline { changeMode(.cached) }
                else { refreshViewport() }
            } catch { showMessage("缓存导入失败：\(error.localizedDescription)", error: true) }
        }
    }

    func prepareCacheExport() {
        guard !isLoading else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("RailwayAtlas-\(UUID().uuidString).railcache")
                try await tileRepository.exportCache(to: file)
                if let previous = cacheFile?.file { try? FileManager.default.removeItem(at: previous) }
                cacheFile = RailwayCacheFile(file: file)
                showCacheExporter = true
            } catch { showMessage("缓存导出失败：\(error.localizedDescription)", error: true) }
        }
    }

    func goTo(_ place: AtlasPlace) {
        selection = nil
        searchText = ""
        if mapMode == .offline { changeMode(.apple) }
        region = MKCoordinateRegion(center: place.coordinate.location, span: MKCoordinateSpan(latitudeDelta: place.span, longitudeDelta: place.span * 1.4))
        cameraRevision += 1
        rebuildVisible()
        refreshViewport()
    }

    var matchingPlaces: [AtlasPlace] {
        let query = RailwaySearch.normalized(searchText)
        return AtlasPlace.presets.filter { RailwaySearch.normalized($0.name).contains(query) }
    }

    func searchPlaces() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, mapMode == .apple else { return }
        localSearch?.cancel()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        let service = MKLocalSearch(request: request)
        localSearch = service
        isSearchingPlaces = true
        Task {
            do {
                let response = try await service.start()
                guard self.localSearch === service else { return }
                placeResults = response.mapItems.prefix(10).enumerated().map { index, item in
                    RailwaySelection(id: "place/\(index)", name: item.name ?? query, subtitle: "地点 · 在线搜索",
                                     tags: [:], coordinate: alignment.original(Coordinate(item.placemark.coordinate.latitude, item.placemark.coordinate.longitude)))
                }
            } catch {
                guard self.localSearch === service else { return }
                showMessage("地点搜索暂不可用：\(error.localizedDescription)", error: true)
            }
            if self.localSearch === service { isSearchingPlaces = false }
        }
    }
}

struct AtlasPlace: Identifiable {
    let name: String
    let coordinate: Coordinate
    var span: Double = 0.23
    var id: String { name }
    static let presets: [Self] = [
        .init(name: "欧洲", coordinate: Coordinate(54, 15), span: 37),
        .init(name: "伦敦", coordinate: Coordinate(51.51, -0.13)),
        .init(name: "巴黎", coordinate: Coordinate(48.86, 2.35)),
        .init(name: "柏林", coordinate: Coordinate(52.52, 13.40)),
        .init(name: "北京", coordinate: Coordinate(39.91, 116.40)),
        .init(name: "上海", coordinate: Coordinate(31.23, 121.47)),
        .init(name: "广州", coordinate: Coordinate(23.13, 113.27)),
        .init(name: "深圳", coordinate: Coordinate(22.55, 114.06)),
        .init(name: "成都", coordinate: Coordinate(30.66, 104.06)),
        .init(name: "重庆", coordinate: Coordinate(29.56, 106.55)),
        .init(name: "武汉", coordinate: Coordinate(30.59, 114.30)),
        .init(name: "西安", coordinate: Coordinate(34.26, 108.95)),
        .init(name: "杭州", coordinate: Coordinate(30.27, 120.15)),
        .init(name: "南京", coordinate: Coordinate(32.06, 118.80)),
        .init(name: "南昌", coordinate: Coordinate(28.68, 115.89)),
        .init(name: "哈尔滨", coordinate: Coordinate(45.76, 126.64)),
        .init(name: "乌鲁木齐", coordinate: Coordinate(43.82, 87.62)),
        .init(name: "拉萨", coordinate: Coordinate(29.65, 91.11)),
        .init(name: "香港", coordinate: Coordinate(22.32, 114.17)),
        .init(name: "台北", coordinate: Coordinate(25.04, 121.54)),
        .init(name: "澳门", coordinate: Coordinate(22.17, 113.55), span: 0.12)
    ]
}

// Display-only. These small, indexed polylines never enter the routing graph,
// the primary source cache, the feature index or the assistant's map context.
struct RailFirstFrame:Sendable {
    var lines:[RailTileKey:[RailCategory:[RailLine]]] = [:]
    var stations:[RailTileKey:[RailStation]] = [:]
}

actor RailFirstReader {
    static let shared=RailFirstReader()
    private var bytes:Data?
    private var hot:[RailTileKey:[RailCategory:[RailLine]]] = [:]
    private var hotStops:[RailTile:[RailStation]] = [:]
    private let bands:[RailCategory]=[.unknown,.below160,.speed160,.speed200,.speed250,.speed300,.speed350]

    private struct Reader {
        let raw:UnsafeRawBufferPointer
        var pos:Int
        let end:Int
        mutating func read<T:FixedWidthInteger>(_:T.Type)->T? {
            let n=MemoryLayout<T>.size
            guard pos<=end-n else{return nil}
            defer{pos+=n}
            return T(littleEndian:raw.loadUnaligned(fromByteOffset:pos,as:T.self))
        }
    }
    private func block(_ tile:RailTile, in raw:UnsafeRawBufferPointer,mainline:Bool=false)->Reader? {
        let offset:Int
        switch tile.z { case 2:offset=0;case 4:offset=16;case 6:offset=272;case 7:offset=mainline ? 20752:4368;default:return nil }
        let header=8+(20752+16384+1)*4
        guard tile.isValid,raw.count>=header else{return nil}
        let index=8+4*(offset+(tile.x<<tile.z)+tile.y)
        let start=header+Int(UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:index,as:UInt32.self)))
        let end=header+Int(UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:index+4,as:UInt32.self)))
        guard start<end,end<=raw.count else{return nil}
        return Reader(raw:raw,pos:start,end:end)
    }
    private func ancestor(_ tile:RailTile,_ z:Int)->RailTile {
        let shift=tile.z-z
        return RailTile(z:z,x:tile.x>>shift,y:tile.y>>shift)
    }
    private func tracks(_ key:RailTileKey,_ raw:UnsafeRawBufferPointer)->[RailCategory:[RailLine]] {
        if let prior=hot[key]{return prior}
        let target=key.tile
        let detailed=target.z>=8
        let source=ancestor(target,detailed ? 7:target.z>=6 ? 6:target.z>=4 ? 4:2)
        guard var r=block(source,in:raw,mainline:detailed) else{return [:]}
        let bounds=target.bounds
        let extent=detailed ? 16384:1024
        let n=1<<(target.z-source.z), unit=extent/n
        let left=(target.x-source.x*n)*unit,top=(target.y-source.y*n)*unit
        var result=[RailCategory:[RailLine]]()
        let prefix="overview/\(target.path)/"
        while r.pos<r.end && !Task.isCancelled {
            let id=r.pos
            guard let band=r.read(UInt8.self),Int(band)<bands.count,let size=r.read(UInt16.self),
                  size>1,r.pos+Int(size)*4<=r.end else{return [:]}
            let category=bands[Int(band)]
            var points=[Coordinate]()
            var minX=Int.max,maxX=Int.min,minY=Int.max,maxY=Int.min
            if detailed {
                guard r.pos+8+Int(size)*4<=r.end else{return [:]}
                minX=Int(r.read(UInt16.self)!);minY=Int(r.read(UInt16.self)!)
                maxX=Int(r.read(UInt16.self)!);maxY=Int(r.read(UInt16.self)!)
            } else {
                let start=r.pos
                for _ in 0..<Int(size) {
                    let x=Int(r.read(Int16.self)!),y=Int(r.read(Int16.self)!)
                    minX=min(x,minX);maxX=max(x,maxX);minY=min(y,minY);maxY=max(y,maxY)
                }
                r.pos=start
            }
            guard minX<=left+unit,maxX>=left,minY<=top+unit,maxY>=top else{r.pos+=Int(size)*4;continue}
            points.reserveCapacity(Int(size))
            for _ in 0..<Int(size) {
                let x=Double(r.read(Int16.self)!),y=Double(r.read(Int16.self)!)
                points.append(source.coordinate(x,y,extent:Double(extent)))
            }
            let parts=n==1 ? [points]:RailGeometryClip.segments(points,inside:bounds)
            for (part,coords) in parts.enumerated() where coords.count>=2 {
                result[category,default:[]].append(RailLine(id:prefix+"\(id)/\(part)",name:"铁路概览",
                    coordinates:coords,tags:["railway":"rail","atlas:displayOnly":"yes"]))
            }
        }
        if !Task.isCancelled {hot[key]=result}
        return result
    }
    private func stations(_ tile:RailTile,_ raw:UnsafeRawBufferPointer)->[RailStation] {
        let source=ancestor(tile,7)
        if hotStops[source]==nil {
            guard var r=block(source,in:raw) else{return []}
            var pins=[RailStation]()
            while r.pos<r.end {
                guard let id=r.read(UInt64.self),let lon=r.read(Int32.self),let lat=r.read(Int32.self),
                      let count=r.read(UInt16.self),r.pos+Int(count)<=r.end else{return []}
                let name=String(decoding:raw[r.pos..<r.pos+Int(count)],as:UTF8.self)
                r.pos+=Int(count)
                pins.append(RailStation(id:"rapid/node/\(id)",name:name,
                    coordinate:Coordinate(Double(lat)/1e7,Double(lon)/1e7),
                    tags:["railway":"station","atlas:osm":"node/\(id)","atlas:source":"OpenStreetMap · 车站快照"]))
            }
            hotStops[source]=pins
        }
        let bounds=tile.bounds
        return (hotStops[source] ?? []).filter{bounds.contains($0.coordinate)}
    }
    func read(_ keys:[RailTileKey],url:URL) throws ->RailFirstFrame {
        try Task.checkCancellation()
        if bytes==nil {
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            guard data.prefix(8).elementsEqual("RAILV002".utf8) else{throw DataError.invalid("铁路概览索引无效")}
            bytes=data
        }
        if hot.count>72 { hot=hot.filter{keys.contains($0.key)} }
        if hotStops.count>48 {hotStops.removeAll(keepingCapacity:true)}
        return try bytes!.withUnsafeBytes{ raw in
            var frame=RailFirstFrame()
            for key in keys where !key.layer.isMetro {
                try Task.checkCancellation()
                if key.layer.isStations && key.tile.z>=10 {
                    let pins=stations(key.tile,raw)
                    if !pins.isEmpty{frame.stations[key]=pins}
                } else if !key.layer.isStations && (2...12).contains(key.tile.z) {
                    let rows=tracks(key,raw)
                    if !rows.isEmpty{frame.lines[key]=rows}
                }
            }
            return frame
        }
    }
}
