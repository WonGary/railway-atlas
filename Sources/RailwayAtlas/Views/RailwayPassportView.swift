import RailwayCore
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

private extension UTType {
    static let passportDatabase = UTType(exportedAs: "app.railwayatlas.passport", conformingTo: .database)
}

struct ExperienceFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText, .png, .plainText, .passportDatabase] }
    var data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct JourneyImportBatch: Identifiable {
    let id = UUID()
    var journeys: [RailJourney]
    var notes: [String]
    var isSection = false
    var stationOptions: [UUID: [String]] = [:]
    var isBookReview = false
    var paperReviews: [UUID:PaperScanReview] = [:]
    var captureBatchID: UUID?
    var backupIDs: Set<UUID> = []

    static func section(_ journey: RailJourney) -> Self {
        .init(journeys: [PassportActivity.pending(journey, source: journey.source)], notes: [], isSection: true)
    }

    static func selection(_ drafts: [RailJourney], existing: [RailJourney]) -> (selected: Set<UUID>, duplicates: Set<UUID>) {
        let duplicates = Set(PassportDuplicates.review(drafts, existing: existing).keys)
        return (Set(drafts.filter { $0.validationMessage == nil && !duplicates.contains($0.id) }.map(\.id)), duplicates)
    }
}

struct RailwayPassportView: View {
    @EnvironmentObject private var passport: JourneyStore
    @EnvironmentObject private var model: ExperienceStore
    @State private var importing = false
    @State private var databasesOnly = false
    @State private var passportJSONOnly = false
    @State private var reading = false
    @State private var batch: JourneyImportBatch?
    private struct EditTarget: Identifiable {
        var journey: RailJourney
        var fareOnly = false
        var id: UUID { journey.id }
    }
    @State private var editing: EditTarget?
    @State private var routeJourney: RailJourney?
    @State private var lookup: TrainSearchSeed?
    @State private var exporting = false
    @State private var exportFile = ExperienceFile(Data())
    @State private var exportType = UTType.json
    @State private var exportName = "铁路护照"
    @State private var query = ""
    @State private var showingFootprint = false
    @State private var showingArchive = false
    @State private var statusFilter: RailJourney.Status?
    @State private var missingFareOnly = false
    @AppStorage("passportShowsDetailedRides") private var detailedRides = false
    @AppStorage("passportShowsTicketPreview") private var showingTicketPreview = false
    @State private var ticketPreview: RailJourney?
    @State private var afterPreview: (() -> Void)?
    private func closePreview(then action: @escaping () -> Void) {
        afterPreview = action
        ticketPreview = nil
    }
    @State private var ownershipScope = OwnerScope.all
    private enum OwnerScope: String, CaseIterable {
        case all = "全部归属", redemption = "积分兑换票", unknown = "归属待核对", other = "非本人", mine = "已确认本人"
        func includes(_ r: RailJourney) -> Bool {
            switch self {
            case .all: true
            case .redemption: r.isPointsRedemption
            case .unknown: r.passengerOwner == .unknown
            case .other: r.passengerOwner == .other
            case .mine: r.passengerOwner == .mine
            }
        }
    }
    @State private var activityKind: PassportActivityKind?
    @State private var sectionRequest: PassportSectionRequest?
    @State private var selecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var request: StatusChange?
    @State private var batchFareIDs: Set<UUID> = []
    private struct LedgerSelection: Identifiable { let id = UUID(); let rows: [RailJourney] }
    @State private var ledgerSelection: LedgerSelection?
    @State private var checkingDuplicates = false
    #if os(iOS)
    @State private var scanning = false
    @State private var cameraOnScreen = false
    @ObservedObject private var inbox = TicketCaptureInbox.shared
    @State private var reviewAfterCapture = false
    @State private var discardInbox = false
    @State private var selectedPhoto: PhotosPickerItem?
    #endif
    private struct StatusChange: Identifiable {
        let id = UUID()
        let ids: Set<UUID>
        var status: RailJourney.Status?
        var passenger: PassportPassenger?
        var title: String {
            if let passenger { return "将所选 \(ids.count) 条的乘车人标为「\(passenger.rawValue)」？" }
            return "将 \(ids.count) 条行程改为「\(status?.title ?? "")」？"
        }
    }
    private var visibleIDs: Set<UUID> { Set(filtered.map(\.id)) }
    private var selectedVisible: Set<UUID> { selectedIDs.intersection(visibleIDs) }

    private var filtered: [RailJourney] {
        passport.journeys.filter {
            ownershipScope.includes($0) && (statusFilter == nil || statusFilter == $0.status)
            && (!missingFareOnly || ($0.ticket?.fare ?? "").isEmpty)
            && (query.isEmpty || [$0.date, $0.train, $0.from, $0.to, $0.note, $0.ticket?.printedNumber ?? "", $0.ticket?.printedSerial ?? ""]
                .joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PassportFlow(spacing: 12) {
                Picker("经历", selection: $activityKind) {
                    Text("真实乘车").tag(Optional<PassportActivityKind>.none)
                    ForEach(PassportActivityKind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityIdentifier("passport-shelves")
                Button("按日期查车次", systemImage: "calendar.badge.clock") { lookup = TrainSearchSeed() }
                    .accessibilityIdentifier("passport-dated-lookup")
            }
            #if os(iOS)
            if activityKind == nil {
                HStack {
                    if TicketCameraInput.available {
                        Button("拍摄纸票", systemImage:"camera") { cameraOnScreen = true; scanning = true }
                    }
                    PhotosPicker(selection: $selectedPhoto, matching: .images) { Label("从照片识票", systemImage:"photo") }
                        .onChange(of: selectedPhoto) { _, item in
                            guard let item else { return }
                            Task {
                                reading = true
                                defer { reading = false; selectedPhoto = nil }
                                do {
                                    guard let data = try await item.loadTransferable(type: Data.self) else { throw DataError.invalid("无法打开这张照片") }
                                    await reviewPhoto(data)
                                } catch { passport.error = error.localizedDescription }
                            }
                        }
                }.disabled(passport.readOnly || reading || !inbox.loaded)
                .task { await inbox.restore() }
                .fullScreenCover(isPresented:$scanning,onDismiss:{
                    cameraOnScreen = false
                    if reviewAfterCapture { openInboxIfReady() }
                }) {
                    TicketBatchCameraSurface(inbox: inbox,
                        onDone: { reviewAfterCapture = true; scanning = false },
                        onCancel: { reviewAfterCapture = false; scanning = false }).ignoresSafeArea()
                        .interactiveDismissDisabled()
                }
                if !inbox.rows.isEmpty {
                    HStack {
                        Text("暂存 \(inbox.rows.count) 张 · 已处理 \(inbox.processed) 张").atlasFont(.caption)
                        Button("核对本批") { reviewAfterCapture = true; openInboxIfReady() }
                            .disabled(inbox.processed != inbox.rows.count || passport.readOnly)
                        Menu { Button("丢弃尚未登记的暂存票", role: .destructive) { discardInbox = true } }
                            label: { Image(systemName: "ellipsis.circle").accessibilityLabel("暂存票操作") }
                    }
                    .confirmationDialog("丢弃这 \(inbox.rows.count) 张暂存照片？已登记的行程不受影响。",
                        isPresented: $discardInbox, titleVisibility: .visible) {
                            Button("丢弃暂存照片", role: .destructive) {
                                reviewAfterCapture = false
                                let ids = Set(inbox.rows.map(\.id)), id = inbox.batchID
                                Task { await inbox.remove(batch: id, ids: ids) }
                            }
                        }
                    .onChange(of: inbox.processed) { _, _ in if reviewAfterCapture && !scanning { openInboxIfReady() } }
                }
                if let issue = inbox.issue {
                    HStack { Text(issue).atlasFont(.caption).foregroundStyle(.orange); Button("重试") { Task { await inbox.restore() } } }
                }
            }
            #endif
            if let activityKind {
                PassportActivityList(store: model.passportActivity, kind: activityKind,
                    review: { batch = .section($0) }, adjust: { sectionRequest = $0 },
                    preview: { routeJourney = $0 }, canImport: !passport.readOnly)
            } else {
                rideLedger
            }
            DisclosureGroup("已保存的车次与离线时刻库") {
                VStack(alignment: .leading, spacing: 12) {
                    if !model.timetables.isEmpty {
                        Menu("选择已保存的日期车次") {
                            ForEach(model.timetables) { train in
                                Button("\(train.train) · \(train.serviceDate)") { sectionRequest = PassportSectionRequest(train) }
                            }
                        }
                    }
                    TimetableLibraryPanel(library: model.library) { sectionRequest = PassportSectionRequest($0) }
                }.padding(.top, 8)
            }

        }
        #if os(iOS)
        // 查车次和选区间推进到导航栈，不再叠一层弹层。
        .navigationDestination(isPresented: Binding(get: { lookup != nil }, set: { if !$0 { lookup = nil } })) {
            if let seed = lookup { DatedTrainSearchSheet(seed: seed).environmentObject(model).environmentObject(passport) }
        }
        .navigationDestination(isPresented: Binding(get: { sectionRequest != nil }, set: { if !$0 { sectionRequest = nil } })) {
            if let request = sectionRequest { PassportSectionPicker(request: request).environmentObject(model).environmentObject(passport) }
        }
        #else
        .sheet(item: $lookup) { seed in
            DatedTrainSearchSheet(seed: seed).environmentObject(model).environmentObject(passport)
        }
        .sheet(item: $sectionRequest) { request in
            PassportSectionPicker(request: request).environmentObject(model).environmentObject(passport)
        }
        #endif
        .sheet(item: $batch) { batch in
            JourneyImportReviewView(batch: batch, onSaved: { ids in
                #if os(iOS)
                if let capture = batch.captureBatchID { Task { await inbox.remove(batch: capture, ids: ids) } }
                #endif
            }, onDraftChange: { row in
                #if os(iOS)
                if let capture = batch.captureBatchID { inbox.edit(row, batch: capture) }
                #endif
            }).environmentObject(passport)
            #if os(iOS)
            .onDisappear { if batch.captureBatchID != nil { inbox.forgetIdentityLines() } }
            #endif
        }
        .sheet(isPresented: $checkingDuplicates) {
            PassportDuplicateLedgerView(rows: passport.journeys)
        }
        .sheet(item: $editing) { target in
            if target.fareOnly {
                JourneyFareEditor(journey: target.journey).environmentObject(passport)
            } else {
                JourneyEditorView(journey: target.journey).environmentObject(passport).environmentObject(model)
            }
        }
        .sheet(isPresented: Binding(
            get: { !batchFareIDs.isEmpty },
            set: { if !$0 { batchFareIDs.removeAll() } }
        )) {
            PassportBatchFareEditor(ids: batchFareIDs)
                .environmentObject(passport)
        }
        .sheet(item: $ledgerSelection) { selection in
            PassportLedgerEditor(rows: selection.rows).environmentObject(passport)
        }
        .sheet(item: $routeJourney) { journey in
            PassengerRouteView(journey: journey).environmentObject(model)
        }
        .sheet(item: $ticketPreview, onDismiss: {
            let action = afterPreview; afterPreview = nil; action?()
        }) { journey in
            VStack(spacing: 10) {
                HStack {
                    Text("行程详情").atlasFont(.headline)
                    Spacer()
                    Button("完成") { ticketPreview = nil }.keyboardShortcut(.cancelAction)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        PassportTicketThumbnail(journey: journey, large: true)
                        Text([journey.train, journey.date, journey.departure].filter { !$0.isEmpty }.joined(separator: "  ")).atlasFont(.title3.bold())
                        Text("\(journey.from) → \(journey.to) · \(journey.status.title)")
                        if let owner = journey.passengerOwner { Text(owner.rawValue) }
                        if let fare = journey.ticket?.fare, !fare.isEmpty { Text("票价 ¥" + fare) }
                        ticketDetails(journey)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(16)
            #if os(macOS)
            .frame(width: 620, height: 590)
            #endif
            .accessibilityIdentifier("passport-ticket-preview-sheet")
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: passportJSONOnly ? [.json] : databasesOnly ? [.passportDatabase, .database, .data]
                         : [.json, .commaSeparatedText, .tabSeparatedText, .plainText, .pdf, .image, .passportDatabase, .database, .data],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                reviewFiles(urls, databasesOnly: databasesOnly)
            case .failure(let error): passport.error = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $exporting, document: exportFile, contentType: exportType,
                      defaultFilename: exportName) { result in
            if case .failure(let error) = result { passport.error = error.localizedDescription }
        }
        .alert(item: $request) { action in
            Alert(title: Text(action.title),
                  message: Text(action.passenger == nil ? "只修改乘坐状态，乘车人归属不变。" : "保留原票和乘坐状态。非本人和归属待核对的票不计入个人足迹。"),
                  primaryButton: .default(Text("确认修改")) {
                      guard action.ids.isSubset(of: visibleIDs) else { return }
                      if let p = action.passenger, passport.setPassenger(p, ids: action.ids) { selectedIDs.removeAll() }
                      else if let s = action.status, passport.setStatus(s, ids: action.ids) { selectedIDs.removeAll() }
                  }, secondaryButton: .cancel(Text("取消")))
        }
        .onChange(of: visibleIDs) { _, ids in selectedIDs.formIntersection(ids) }
        .onChange(of: activityKind) { _, _ in selecting = false; selectedIDs.removeAll() }
    }

    private var rideLedger: some View {
        VStack(alignment: .leading, spacing: 10) {
            metricsHeader
            if showingFootprint {
                PassportFootprintPanel(rides: passport.travelled, activity: model.passportActivity, library: model.library)
            }
            if showingArchive { dataSection }
            if passport.journeys.contains(where: { $0.passengerOwner == .unknown }) {
                let n = passport.journeys.filter { $0.passengerOwner == .unknown }.count
                PassportFlow {
                    Button("核对 \(n) 条乘车人不明的记录") {
                        query = ""; statusFilter = nil; missingFareOnly = false
                        ownershipScope = .unknown; selecting = true; selectedIDs.removeAll()
                    }
                    Text("确认本人乘坐后计入足迹。")
                        .atlasFont(.caption).foregroundStyle(.secondary)
                }
                .atlasFont(.caption)
            }
            ledgerToolbar
            if reading { ProgressView("正在本机读取与识别票据…").atlasFont(.caption) }
            if let error = passport.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .atlasFont(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
            if passport.deleted != nil {
                HStack {
                    Text("已移除一条记录").atlasFont(.caption).foregroundStyle(.secondary)
                    Button("撤销") { passport.undoRemoval() }.buttonStyle(.borderless)
                }
            }
            if selecting { selectionPanel }
            if passport.journeys.isEmpty {
                ContentUnavailableView("你的第一枚旅程印章", systemImage: "book.closed",
                    description: Text("导入已保存的车票、截图、PDF 或 CSV，也可以补记一段旧旅程。\n确认已乘坐后，才会计入护照。"))
                    .frame(maxWidth: .infinity).padding(.vertical, 28)
                    .background(.quaternary.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if filtered.isEmpty {
                Text("没有符合筛选条件的记录。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                PassportGrid(minimum: showingTicketPreview ? 290 : detailedRides ? 304 : 272) {
                    ForEach(filtered) { journey in
                        journeyCard(journey)
                    }
                }
            }
        }
    }

    private var metricsHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                metric("\(passport.travelled.count)", label: "本人已乘坐")
                metric("\(passport.visitedStations)", label: "到访车站")
                metric("\(passport.pendingCount)", label: "待核对")
            }
            PassportFlow {
                actions
                Toggle(isOn: $showingFootprint) { Label("实乘足迹", systemImage: "map") }
                    .toggleStyle(.button).accessibilityIdentifier("passport-footprint-toggle")
                Toggle(isOn: $showingArchive) { Label("资料管理", systemImage: "externaldrive") }
                    .toggleStyle(.button).accessibilityIdentifier("passport-archive-toggle")
            }
        }
    }

    private var ledgerToolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("车次、车站、日期、票号", text: $query).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("搜索行程")
                Picker("状态", selection: $statusFilter) {
                    Text("全部记录").tag(Optional<RailJourney.Status>.none)
                    ForEach(RailJourney.Status.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .labelsHidden()
                .frame(width: 132)
            }
            PassportFlow(spacing: 10) { ledgerControls }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var ledgerControls: some View {
        Picker("行程视图", selection: Binding<Int>(
            get: { showingTicketPreview ? 2 : detailedRides ? 1 : 0 },
            set: { mode in
                showingTicketPreview = mode == 2
                if mode != 2 { detailedRides = mode == 1 }
            })) {
            Text("简洁").tag(0)
            Text("详细").tag(1)
            Text("票根").tag(2).accessibilityIdentifier("passport-ticket-preview")
        }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("行程视图")
        .accessibilityIdentifier("passport-view-mode")
        Toggle("只看缺票价", isOn: $missingFareOnly)
            .fixedSize()
            .accessibilityIdentifier("passport-missing-fare")
        Button("连续编辑", systemImage: "tablecells") {
            ledgerSelection = LedgerSelection(rows: selecting ? filtered.filter { selectedVisible.contains($0.id) } : filtered)
        }
        .disabled(passport.readOnly || (selecting ? selectedVisible.isEmpty : filtered.isEmpty))
        Picker("乘车人", selection: $ownershipScope) {
            ForEach(OwnerScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden().fixedSize().accessibilityLabel("乘车人")
        Button(selecting ? "结束多选" : "多选行程") {
            selecting.toggle(); selectedIDs.removeAll()
        }
        .disabled(passport.readOnly)
        if selecting {
            Text("已选 \(selectedVisible.count) / \(filtered.count)")
                .atlasFont(.caption).foregroundStyle(.secondary)
        }
    }

    private var selectionPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("已选 \(selectedVisible.count) 条", systemImage: "checkmark.circle")
                    .atlasFont(.subheadline.weight(.medium))
                Spacer()
                Button("取消选择") { selectedIDs.removeAll(); selecting = false }
                    .buttonStyle(.borderless)
            }
            PassportBatchBar(allTitle: "全选筛选结果", isEmpty: selectedVisible.isEmpty,
                selectAll: { selectedIDs = visibleIDs }, clear: { selectedIDs.removeAll() },
                change: { request = StatusChange(ids: selectedVisible, status: $0) })
            PassportFlow { selectionActions }
        }
        .padding(12)
        .background(Color.railwayAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.railwayAccent.opacity(0.2), lineWidth: 1))
    }

    @ViewBuilder private var selectionActions: some View {
        Button("批量票价") { batchFareIDs = selectedVisible }
            .disabled(selectedVisible.isEmpty)
        Menu("设置乘车人") {
            ForEach(PassportPassenger.allCases, id: \.self) { p in
                Button(p.rawValue) { request = StatusChange(ids: selectedVisible, passenger: p) }
            }
        }
        .disabled(selectedVisible.isEmpty)
        Button("批量明信片", systemImage: "photo.stack") {
            model.makePostcards(filtered.filter { selectedVisible.contains($0.id) })
        }
        .disabled(selectedVisible.isEmpty)
        .accessibilityIdentifier("passport-batch-postcards")
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    private func statusBadge(_ status: RailJourney.Status) -> some View {
        Text(status.title).atlasFont(.caption2.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(status == .travelled ? Color.green.opacity(0.12) : Color.orange.opacity(0.12),
                        in: Capsule())
    }

    private func journeyCard(_ journey: RailJourney) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if selecting {
                Button { toggleSelection(journey.id) } label: {
                    Image(systemName: selectedIDs.contains(journey.id) ? "checkmark.circle.fill" : "circle")
                        .atlasFont(.title3)
                        .foregroundStyle(selectedIDs.contains(journey.id) ? Color.railwayAccent : Color.secondary)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .accessibilityLabel(selectedIDs.contains(journey.id) ? "取消选择" : "选择")
            }
            if showingTicketPreview {
                Button { ticketPreview = journey } label: {
                    PassportTicketThumbnail(journey: journey)
                }.buttonStyle(.plain)
                .accessibilityLabel("查看票根 \(journey.train) \(journey.date) \(journey.from) 至 \(journey.to)")
                .contextMenu { management(journey) }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Button { ticketPreview = journey } label: {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) { heading(journey) }
                                    .fixedSize()
                                PassportFlow(spacing: 5) { heading(journey) }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("查看行程详情")
                        Menu { management(journey) } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).fixedSize()
                            .accessibilityLabel("管理 \(journey.date) \(journey.from) 至 \(journey.to)")
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Button { ticketPreview = journey } label: {
                            Text("\(journey.from) → \(journey.to)").atlasFont(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                        }.buttonStyle(.plain)
                        Spacer(minLength: 0)
                        let fare = journey.ticket?.fare ?? ""
                        Button(fare.isEmpty ? "补票价" : "¥" + fare) {
                            editing = EditTarget(journey: journey, fareOnly: true)
                        }.buttonStyle(.borderless).disabled(passport.readOnly).fixedSize()
                            .accessibilityIdentifier("passport-edit-fare")
                    }
                    PassportFlow(spacing: 5) {
                        statusBadge(journey.status)
                        if let p = journey.passengerOwner, detailedRides || p != .mine {
                            Text(p == .mine ? "本人" : "\(p.rawValue) · 不计足迹").foregroundStyle(.secondary)
                        }
                        if detailedRides, let t = journey.ticket {
                            let seat = [t.seatClass, t.coach.isEmpty ? "" : t.coach + "车", t.place.label, t.attribute]
                                .filter { !$0.isEmpty }.joined(separator: " · ")
                            if !seat.isEmpty { Text(seat).atlasFont(.callout) }
                        }
                    }.atlasFont(.caption)
                }
            }
        }
        .padding(showingTicketPreview ? 0 : 9)
        .background(Color.railwayAccent.opacity(selectedIDs.contains(journey.id) ? 0.12 : 0.035), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.railwayAccent.opacity(0.18)).allowsHitTesting(false))
        .accessibilityIdentifier("passport-ride-\(journey.id)")
    }

    @ViewBuilder private func heading(_ journey: RailJourney) -> some View {
        Text(journey.train.isEmpty ? "车次未记" : journey.train)
            .atlasFont(.system(size: 21, weight: .bold, design: .rounded)).foregroundStyle(Color.railwayAccent)
        if !journey.departure.isEmpty { Text(journey.departure).atlasFont(.system(size: 16, weight: .semibold).monospacedDigit()) }
        Text(journey.date).atlasFont(.system(size: 14, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
    }

    @ViewBuilder private func management(_ journey: RailJourney) -> some View {
        Button("行程详情") { ticketPreview = journey }
        Button("核对或编辑") { editing = EditTarget(journey: journey) }.disabled(passport.readOnly)
        Button("编辑票价") { editing = EditTarget(journey: journey, fareOnly: true) }.disabled(passport.readOnly)
        rideLinks(journey)
        Button("制成明信片") { model.makePostcard(journey) }
        Divider()
        Button("移除记录", role: .destructive) { passport.remove(journey) }.disabled(passport.readOnly)
    }

    @ViewBuilder private func ticketDetails(_ journey: RailJourney) -> some View {
        if let ticket = journey.ticket {
            let seat = [ticket.seatClass, ticket.coach.isEmpty ? "" : "\(ticket.coach)车", ticket.place.label,
                        ticket.attribute, ticket.paperKind ?? "", ticket.printedMarks ?? "", ticket.paperUsage ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            if !seat.isEmpty { Text(seat).atlasFont(.callout).textSelection(.enabled) }
            if let number = ticket.printedNumber, !number.isEmpty { ticketLine("上票号", number) }
            if let serial = ticket.printedSerial, !serial.isEmpty { ticketLine("下票号", serial) }
            if !ticket.fareBasisLabel.isEmpty { Text(ticket.fareBasisLabel).atlasFont(.caption).foregroundStyle(.secondary) }
        }
        if !journey.note.isEmpty { Text(journey.note).atlasFont(.callout).textSelection(.enabled) }
        if !journey.source.isEmpty {
            Text(journey.source == "manual" ? "手动录入" : journey.source)
                .atlasFont(.caption).foregroundStyle(.secondary)
        }
        PassportFlow {
            Button("编辑") { closePreview { editing = EditTarget(journey: journey) } }.disabled(passport.readOnly)
            Button("查看乘车路线") { closePreview { previewRide(journey) } }
            if !journey.train.isEmpty && RailCivilDate.valid(journey.date) {
                Button("查时刻") { closePreview { lookup = TrainSearchSeed(ride: journey) } }
            }
            Button("制成明信片") { closePreview { model.makePostcard(journey) } }
        }.buttonStyle(.bordered)
    }

    private func ticketLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).fixedSize()
            Text(value).monospaced().textSelection(.enabled).privacySensitive()
        }.atlasFont(.caption)
    }
    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                VStack(alignment: .leading, spacing: 12) {
                    databasePanel
                    PassportEvidencePanel { batch = $0 }.disabled(passport.readOnly)
                    DisclosureGroup("用 12306 积分助手导入") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("在电脑上的 Edge、Chrome 或 Chromium 安装扩展，在 12306 官网展开积分明细。点「导出护照导入文件」，再用「导入票据」选取 CSV。")
                            Text("座位号、铺位不能自动填写。可对照手机 12306 手填，也可留空。")
                                .fontWeight(.medium)
                            Link("下载积分助手 ZIP", destination: URL(string: "https://wongary.github.io/railway-atlas/guide/railway-passport-points-1.4.1.zip")!)
                            Link("GitHub 备用下载", destination: URL(string: "https://github.com/WonGary/railway-atlas/releases/download/web-v0.9.0-r2/railway-passport-points-1.4.1.zip")!)
                            Link("安装和使用说明", destination: URL(string: "https://wongary.github.io/railway-atlas/guide/points.html")!)
                        }.atlasFont(.callout).padding(.top, 6)
                    }.accessibilityIdentifier("passport-points-helper")
                    DisclosureGroup("粘贴短信或邮件文字") {
                        VStack(alignment: .leading, spacing: 8) {
                            TextEditor(text: $model.pastedJourneyText).font(.system(.body, design: .monospaced))
                                .frame(height: 110).overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                            Text("保留日期、车次和“出发站→到达站”。只提取候选字段，缺项请在核对页补全。")
                                .atlasFont(.caption).foregroundStyle(.secondary)
                            Button("提取并核对") {
                                batch = JourneyImportBatch(journeys: JourneyImport.text(model.pastedJourneyText), notes: [])
                            }.disabled(model.pastedJourneyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || passport.readOnly)
                        }.padding(.top, 8)
                    }.atlasFont(.subheadline)
                }.padding(.top, 8)
            }
            .atlasFont(.callout)
            VStack(alignment: .leading, spacing: 7) {
                Label("个人记录保存在本机，可随时导出备份。", systemImage: "internaldrive").atlasFont(.caption)
                Text("12306 网站订单保存 30 日。符合条件的电子发票可在行程结束等情形后 180 天内开具；这不等于能恢复多年前的乘车历史。旧记录可来自已留存的票据、邮箱、报销资料和购票平台。")
                    .atlasFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link("12306 订单说明", destination: URL(string: "https://kyfw.12306.cn/otn/view/train_order.html")!)
                    Link("电子发票说明", destination: URL(string: "https://kyfw.12306.cn/otn/view/invoice_index.html")!)
                }.atlasFont(.caption2)
            }.padding(14).background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder private func rideLinks(_ journey: RailJourney) -> some View {
        Button("查看乘车路线", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { previewRide(journey) }
        if !journey.train.isEmpty && RailCivilDate.valid(journey.date) {
            Button("查这趟车的时刻", systemImage: "clock") { lookup = TrainSearchSeed(ride: journey) }
        }
    }

    private var databasePanel: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                if let summary = passport.databaseSummary {
                    Text("本机数据库 · \(summary.journeyCount) 条行程")
                    if let stamp = summary.updatedAt, let date = ISO8601DateFormatter().date(from: stamp) {
                        Text("上次同步 \(date.formatted(date: .abbreviated, time: .standard))")
                            .atlasFont(.caption).foregroundStyle(.secondary)
                    }
                }
                if passport.readOnly { Label("当前护照只读", systemImage: "lock") }
                if let issue = passport.databaseError {
                    Text(issue).atlasFont(.caption).foregroundStyle(.orange).textSelection(.enabled)
                }
                if let file = passport.archiveForReview {
                    Button("核对与数据库不同的 JSON 记录") { reviewFiles([file]) }
                        .disabled(passport.readOnly || reading)
                }
                PassportFlow { databaseActions }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        } label: {
            Label("护照数据库", systemImage: "externaldrive")
        }
        .padding(14).background(Color.railwayAccent.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var databaseActions: some View {
        Button("导入护照数据库") { passportJSONOnly = false; databasesOnly = true; importing = true }
            .disabled(reading || passport.readOnly)
        Button("导出护照数据库") {
            do {
                exportFile = ExperienceFile(try passport.databaseData())
                exportType = .passportDatabase; exportName = "铁路护照"; exporting = true
            } catch { passport.error = error.localizedDescription }
        }.disabled(!passport.hasReadableSnapshot)
        Button("同步数据库") { passport.syncDatabase() }.disabled(passport.readOnly || reading)
    }

    private func reviewFiles(_ urls: [URL], databasesOnly: Bool = false) {
        reading = true
        Task {
            let result = await JourneyDocumentImport.read(urls, databasesOnly: databasesOnly)
            var seen = Set(passport.journeys.map(\.id)), notes = result.notes
            let rows = result.journeys.filter { !result.backupIDs.contains($0.id) || seen.insert($0.id).inserted }
            if rows.count != result.journeys.count {
                notes.append("跳过 \(result.journeys.count - rows.count) 条已有编号的备份记录，保留原有行程和本机修改。")
            }
            batch = JourneyImportBatch(journeys: rows, notes: notes, paperReviews: result.paperReviews, backupIDs:result.backupIDs)
            reading = false
        }
    }

    #if os(iOS)
    private func openInboxIfReady() {
        guard !cameraOnScreen, !scanning, reviewAfterCapture, batch == nil, !inbox.rows.isEmpty,
              inbox.processed == inbox.rows.count else { return }
        reviewAfterCapture = false
        let draftRows = inbox.rows.map { row -> RailJourney in
            if let ride = row.journey { return ride }
            var blank = RailJourney(id: row.id, source: "纸票拍摄 · 待手填")
            var ticket = PassportTicket(); ticket.paperKind = ""; blank.ticket = ticket
            return blank
        }
        batch = .init(journeys: draftRows, notes: ["仅登记勾选的票；未选的照片继续保留在暂存箱。"],
                      paperReviews: Dictionary(uniqueKeysWithValues: inbox.rows.map { ($0.id, inbox.review($0)) }),
                      captureBatchID: inbox.batchID)
    }

    @MainActor private func reviewPhoto(_ data: Data, cameraGuide: CGRect? = nil) async {
        reading = true
        defer { reading = false }
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                guard data.count <= 20_000_000 else { throw DataError.invalid("照片超过 20 MB") }
                var result = JourneyDocumentImport.Result()
                try result.addPhoto(data, cameraGuide: cameraGuide)
                return result
            }.value
            batch = .init(journeys:result.journeys, notes:result.notes, paperReviews:result.paperReviews)
        } catch { passport.error=error.localizedDescription }
    }
    #endif

    private func previewRide(_ journey: RailJourney) {
        routeJourney = journey
        Task {
            let table: RailTimetable?
            if let local = try? model.timetable(for: journey) { table = local }
            else {
                table = try? await NationalJourneyPaths.shared.timetable(train: journey.train, date: journey.date,
                    from: journey.from, to: journey.to, boarding: true, departure: journey.departure)
            }
            if let table, let range=table.passengerRange(for:journey), let segment = try? PassportActivity.segment(table, indices:range) {
                model.passportActivity.record(segment, as: .browsed)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button("导入票据", systemImage: "square.and.arrow.down") { passportJSONOnly = false; databasesOnly = false; importing = true }
            .buttonStyle(.borderedProminent).disabled(passport.readOnly)
        Button("补记旅程", systemImage: "plus") { editing = EditTarget(journey: RailJourney()) }.disabled(passport.readOnly)
        Button("检查重复行程", systemImage: "doc.on.doc") { checkingDuplicates = true }
            .disabled(passport.journeys.count < 2)
        Menu("备份与模板") {
            Button("导入护照 JSON…", systemImage: "square.and.arrow.down") {
                databasesOnly = false
                passportJSONOnly = true
                importing = true
            }.disabled(reading || passport.readOnly)
            Button("导出完整护照 JSON") {
                do {
                    exportFile = ExperienceFile(try passport.archiveData())
                    exportType = .json; exportName = "铁路护照"; exporting = true
                } catch { passport.error = error.localizedDescription }
            }.disabled(!passport.hasReadableSnapshot)
            Button("导出 CSV 空白模板") {
                exportFile = ExperienceFile(Data("date,train,from,to,departure,note,票价（元）,席别,车厢,座位号,车票属性,上票号,下票号,纸票种类,票面标记,票面用语\r\n".utf8))
                exportType = .commaSeparatedText; exportName = "乘车记录模板"; exporting = true
            }
        }
    }
    private func metric(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).atlasFont(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).atlasFont(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
            .overlay(alignment: .leading) { Capsule().fill(Color.railwayAccent.opacity(0.55)).frame(width: 3) }
    }
}

private struct PassportTicketThumbnail: View {
    private struct RenderInput: Equatable {
        let journey: RailJourney
        let large: Bool
        let retry: Int
    }
    let journey: RailJourney
    var large = false
    @State private var image: CGImage?
    @State private var failed = false
    @State private var retry = 0
    @MainActor private static let cache: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>()
        c.totalCostLimit = 16 * 1024 * 1024
        c.countLimit = 72
        return c
    }()

    var body: some View {
        Color.clear.aspectRatio(85.6 / 54.0, contentMode: .fit)
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
                else if failed {
                    VStack(spacing: 5) {
                        Text("票根暂时未生成").font(.caption)
                        Button("重试") { retry += 1 }.font(.caption)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView("正在绘制票根…").controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .task(id: RenderInput(journey: journey, large: large, retry: retry)) {
                image = nil
                failed = false
                await Task.yield()
                guard !Task.isCancelled else { return }
                do {
                    let data = try png()
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                          let bitmap = CGImageSourceCreateImageAtIndex(source, 0, nil) else { failed = true; return }
                    image = bitmap
                } catch { failed = true }
            }
            .onDisappear { image = nil }
            .privacySensitive()
    }

    @MainActor private func png() throws -> Data {
        var key = Hasher()
        key.combine(journey.id); key.combine(journey.ticket); key.combine(journey.train)
        key.combine(journey.from); key.combine(journey.to); key.combine(journey.date)
        key.combine(journey.departure); key.combine(large)
        let id = NSString(string: journey.id.uuidString + String(key.finalize()))
        if let data = Self.cache.object(forKey: id) { return data as Data }
        var ticket = RailwayPostcardTicket.forJourney(journey)
        ticket.linkNumbers(false)
        ticket.manualSerial = journey.ticket?.printedSerial ?? ""
        ticket.ticketNumber = journey.ticket?.printedNumber ?? ""
        if ticket.manualSerial.isEmpty { ticket.printStationName = "" }
        if journey.ticket == nil { ticket.seatClass = ""; ticket.coachNumber = ""; ticket.seatNumber = "" }
        if journey.ticket?.paperKind?.isEmpty != false { ticket.selectKind(.ride) }
        let face = ReferenceTicketFace(blue: true, receipt: ticket.kind == .receipt,
            ticket: ticket, journey: journey, shareCode: nil)
            .overlay(alignment: .topTrailing) {
                Text("纪念票根 · 不可乘车或报销").atlasFont(.system(size: 14, weight: .medium))
                    .foregroundStyle(.black.opacity(0.68)).padding(6).background(.white.opacity(0.8))
                    .padding(6)
            }.environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: face)
        renderer.scale = large ? 2 : 1
        guard let bitmap = renderer.cgImage else { throw CocoaError(.fileReadCorruptFile) }
        let data = try PostcardOutput.png.encode(bitmap)
        Self.cache.setObject(data as NSData, forKey: id, cost: data.count)
        return data
    }
}

private struct JourneyFareField: View {
    @Binding var input: String
    let original: String
    var focusOnOpen = false
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("可留空，如 98.5", text: $input)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("票价（元）").accessibilityIdentifier("passport-fare")
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .focused($focused)
            if input != original && PassportFare.normalized(input) == nil {
                Text(PassportFare.inputHint).atlasFont(.caption).foregroundStyle(.red)
            }
        }.onAppear { if focusOnOpen { focused = true } }
    }
}

private struct JourneyFareEditor: View {
    let journey: RailJourney
    @EnvironmentObject private var passport: JourneyStore
    @Environment(\.dismiss) private var dismiss
    @State private var input: String
    init(journey: RailJourney) {
        self.journey = journey
        _input = State(initialValue: journey.ticket?.fare ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("票价（元）").atlasFont(.headline)
            Text("\(journey.date)　\(journey.train)　\(journey.from) → \(journey.to)").atlasFont(.subheadline)
            if let t = journey.ticket, !t.description.isEmpty { Text(t.description).atlasFont(.caption) }
            if let owner = journey.passengerOwner { Text("乘车人：\(owner.rawValue)").atlasFont(.caption) }
            JourneyFareField(input: $input, original: journey.ticket?.fare ?? "", focusOnOpen: true)
            if let t = journey.ticket, !t.fareBasisLabel.isEmpty {
                Text(t.fareBasisLabel).atlasFont(.caption).foregroundStyle(.secondary)
            }
            if let error = passport.error { Text(error).atlasFont(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { if passport.saveFare(input, for: journey) { dismiss() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(passport.readOnly || journey.applyingFare(input) == nil)
            }
        }.padding(20)
        #if os(macOS)
        .frame(minWidth: 340, idealWidth: 420)
        #endif
    }
}

private struct PassportLedgerEditor: View {
    @EnvironmentObject var passport: JourneyStore
    @Environment(\.dismiss) var dismiss
    let rows: [RailJourney]
    @State private var edits: [UUID: PassportTicket] = [:]
    @State private var message = ""
    private func field(_ row: RailJourney, _ key: WritableKeyPath<PassportTicket,String>) -> Binding<String> {
        Binding(get: { (edits[row.id] ?? row.ticket ?? PassportTicket())[keyPath:key] }, set: {
            var t = edits[row.id] ?? row.ticket ?? PassportTicket()
            t[keyPath:key] = $0; edits[row.id] = t
        })
    }
    private func number(_ row: RailJourney, _ key: WritableKeyPath<PassportTicket, String?>) -> Binding<String> {
        Binding(get: { (edits[row.id] ?? row.ticket)?[keyPath: key] ?? "" }, set: { input in
            var t = edits[row.id] ?? row.ticket ?? PassportTicket()
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            t[keyPath: key] = value.isEmpty ? nil : value
            edits[row.id] = t
        })
    }
    var body: some View {
        VStack(alignment: .leading) {
            Text("连续编辑 · \(rows.count) 条").atlasFont(.headline)
            ScrollView { LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(rows) { row in
                    Text("\(row.date)  \(row.train)  \(row.from) → \(row.to)").atlasFont(.callout)
                    HStack {
                        TextField("票价", text: field(row, \.fare)).accessibilityLabel("票价")
                        TextField("席别", text: field(row, \.seatClass))
                        TextField("车厢", text: field(row, \.coach))
                        TextField("座铺位", text: field(row, \.seat))
                        TextField("票种", text: field(row, \.attribute))
                    }.textFieldStyle(.roundedBorder)
                    HStack {
                        TextField("上票号（选填）", text: number(row, \.printedNumber)).frame(maxWidth: 138)
                        TextField("下票号（选填）", text: number(row, \.printedSerial))
                    }.textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    Divider()
                }
            } }
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
            HStack { Spacer(); Button("取消") { dismiss() }; Button("保存所有修改") { save() }.disabled(edits.isEmpty) }
        }.padding()
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 400)
        #endif
    }
    private func save() {
        var changes: [(before: RailJourney, after: RailJourney)] = []
        for row in rows {
            guard var t = edits[row.id] else { continue }
            let fare = t.fare; t.fare = row.ticket?.fare ?? ""
            var r = row; r.ticket = t.isEmpty ? nil : t
            guard let updated = r.applyingFare(fare) else { message = "\(row.date) \(row.train)：\(PassportFare.inputHint)"; return }
            if row != updated { changes.append((row, updated)) }
        }
        if passport.saveLedgerRows(changes) { dismiss() } else { message = passport.error ?? "保存失败" }
    }
}

private struct PassportBatchFareEditor: View {
    let ids: Set<UUID>
    @EnvironmentObject private var passport: JourneyStore
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("批量票价").atlasFont(.headline)
            Text("将同一个票价填入已选的 \(ids.count) 条记录。各票金额不同时，请用「连续编辑」。")
                .atlasFont(.caption).foregroundStyle(.secondary)
            JourneyFareField(input: $input, original: "", focusOnOpen: true)
            if let error = passport.error {
                Text(error).atlasFont(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if passport.saveFare(input, ids: ids) { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(passport.readOnly || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || PassportFare.normalized(input) == nil)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(minWidth: 360, idealWidth: 440)
        #endif
    }
}

struct JourneyFields: View {
    @Binding var journey: RailJourney
    @Binding var fareInput: String
    private func ticketField(_ key: WritableKeyPath<PassportTicket,String>) -> Binding<String> {
        Binding(get:{ journey.ticket?[keyPath:key] ?? "" },set:{ value in
            var t = journey.ticket ?? PassportTicket(); t[keyPath:key] = value
            journey.ticket = t.isEmpty ? nil : t
        })
    }
    private func paperField(_ key: WritableKeyPath<PassportTicket,String?>) -> Binding<String> {
        Binding(get:{ journey.ticket?[keyPath:key] ?? "" },set:{ value in
            var t = journey.ticket ?? PassportTicket()
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            t[keyPath:key] = trimmed.isEmpty ? nil : trimmed
            if key == \PassportTicket.printedMarks {
                if value.contains("学") { t.attribute = "学生票" }
                else if value.contains("惠") { t.attribute = "优惠票" }
            }
            journey.ticket = t.isEmpty ? nil : t
        })
    }
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow { Text("乘车日期"); TextField("YYYY-MM-DD", text: $journey.date) }
            GridRow { Text("车次"); TextField("可留空", text: $journey.train) }
            GridRow { Text("出发站"); TextField("车站名称", text: $journey.from) }
            GridRow { Text("到达站"); TextField("车站名称", text: $journey.to) }
            GridRow { Text("发车时间"); TextField("HH:mm，可留空", text: $journey.departure) }
            GridRow { Text("席别 / 车厢"); HStack {
                TextField("如 硬卧",text:ticketField(\.seatClass))
                TextField("车厢号",text:ticketField(\.coach))
            } }
            GridRow { Text("座位 / 铺位"); TextField("如 17B、17a、3下铺、0031",text:ticketField(\.seat))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            }
            GridRow { Text("票价（元）"); JourneyFareField(input: $fareInput, original: journey.ticket?.fare ?? "") }
            GridRow { Text("上票号"); TextField("可留空", text: paperField(\.printedNumber))
                .autocorrectionDisabled().accessibilityIdentifier("passport-upper-number") }
            GridRow { Text("下票号"); TextField("可留空", text: paperField(\.printedSerial))
                .autocorrectionDisabled().accessibilityIdentifier("passport-lower-number") }
            GridRow {
              DisclosureGroup("其他票面信息（选填）") {
               Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { Text("票面标记"); TextField("网、学、惠等，可留空",text:paperField(\.printedMarks)) }
                GridRow { Text("票价属性"); Picker("票价属性",selection:ticketField(\.attribute)) {
                    ForEach(["","全价票","学生票","优惠票"],id:\.self) { Text($0.isEmpty ? "待核对" : $0).tag($0) }
                }.labelsHidden() }
                GridRow { Text("票种"); Picker("票种",selection:paperField(\.paperKind)) {
                    ForEach(["","乘车票","报销凭证","退票费凭证","中转签证","通票"],id:\.self) { Text($0.isEmpty ? "待核对" : $0).tag($0) }
                }.labelsHidden() }
                GridRow { Text("票面用语"); TextField("请照录票面用语",text:paperField(\.paperUsage)) }
               }
              }.gridCellColumns(2)
            }
            if let t = (journey.applyingFare(fareInput) ?? journey).ticket {
                GridRow { Text("识别结果"); VStack(alignment:.leading) {
                    Text(t.description)
                    if t.place.kind == "待核对" { Text("保留原文；可写明座号或上、中、下铺。") }
                    if !t.fareBasisLabel.isEmpty { Text(t.fareBasisLabel) }
                }.atlasFont(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            GridRow {
                Text("乘车人")
                Picker("乘车人", selection: Binding(get: { journey.passengerOwner }, set: {
                    if let p = $0 { journey.setPassenger(p) }
                })) {
                    if journey.passengerOwner == nil { Text("未单独标记").tag(Optional<PassportPassenger>.none) }
                    ForEach(PassportPassenger.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.labelsHidden()
            }
            GridRow {
                Text("是否乘坐")
                Picker("是否乘坐", selection: $journey.status) {
                    ForEach(RailJourney.Status.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden()
            }
            GridRow { Text("备注"); TextField("可留空", text: $journey.note, axis: .vertical).lineLimit(2...4) }
        }.textFieldStyle(.roundedBorder).atlasFont(.subheadline)
            .onChange(of: journey.from) { _, _ in journey.updateBoardingTime() }
    }
}

struct JourneyEditorView: View {
    @EnvironmentObject private var passport: JourneyStore
    @EnvironmentObject private var model: ExperienceStore
    @Environment(\.dismiss) private var dismiss
    @State var journey: RailJourney
    @State private var fareInput: String
    @State private var duplicateWarning = ""
    @State private var confirmSimilar = false
    init(journey: RailJourney) {
        _journey = State(initialValue: journey)
        _fareInput = State(initialValue: journey.ticket?.fare ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("核对旅程").atlasFont(.title2.weight(.semibold))
            ScrollView { JourneyFields(journey: $journey, fareInput: $fareInput).padding(2) }
            Text("购票、截图或发票不能单独证明已经乘坐，请自行核对。").atlasFont(.caption).foregroundStyle(.secondary)
            if let message = journey.validationMessage { Text(message).atlasFont(.caption).foregroundStyle(.orange) }
            if let error = passport.error { Text(error).atlasFont(.caption).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    guard var edited = journey.applyingFare(fareInput) else { return }
                    if passport.journeys.first(where: { $0.id == edited.id })?.duplicateKey != edited.duplicateKey,
                       let train = try? model.timetable(for: edited) { edited.timetable = train }
                    let others = passport.journeys.filter { $0.id != edited.id }
                    if let hit = PassportDuplicates.review([edited], existing: others)[edited.id]?.first {
                        duplicateWarning = "\(hit.detail)（\(hit.reason)）。仍要保存这条行程吗？"
                        journey = edited; confirmSimilar = true; return
                    }
                    if passport.save(edited) { dismiss() }
                }.buttonStyle(.borderedProminent)
                    .disabled(journey.validationMessage != nil || journey.applyingFare(fareInput) == nil || passport.readOnly)
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(28)
        .alert("可能重复的行程", isPresented: $confirmSimilar) {
            Button("返回核对", role: .cancel) {}
            Button("仍然保存") { if let ride = journey.applyingFare(fareInput), passport.save(ride) { dismiss() } }
        } message: { Text(duplicateWarning) }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 500, minHeight: 420, idealHeight: 570)
        #endif
    }
}

private struct PaperIdentityReview: View {
    @State var value: String
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            TextField("票面证件号及姓名",text:$value).textFieldStyle(.roundedBorder)
                .privacySensitive().autocorrectionDisabled()
            Text("身份行只供本次核对，关闭后清除。").atlasFont(.caption).foregroundStyle(.secondary)
        }
    }
}

struct JourneyImportReviewView: View {
    @EnvironmentObject private var passport: JourneyStore
    @Environment(\.dismiss) private var dismiss
    let batch: JourneyImportBatch
    let onSaved: (Set<UUID>) -> Void
    let onDraftChange: (RailJourney) -> Void
    @State private var drafts: [RailJourney]
    @State private var fareInputs: [UUID: String] = [:]
    @State private var selected: Set<UUID> = []
    @State private var duplicates: Set<UUID> = []
    @State private var matches: [UUID:[PassportDuplicates.Hit]] = [:]
    @State private var confirmSimilar = false
    @State private var initialized = false
    @State private var stagedSkip: RailJourney?

    init(batch: JourneyImportBatch, onSaved: @escaping (Set<UUID>) -> Void = { _ in },
         onDraftChange: @escaping (RailJourney) -> Void = { _ in }) {
        self.batch = batch
        self.onSaved = onSaved
        self.onDraftChange = onDraftChange
        // Normalize repeated file UUIDs before SwiftUI evaluates ForEach.
        var ids = Set<UUID>()
        let drafts = batch.journeys.map { input -> RailJourney in
            var item = input
            if !ids.insert(item.id).inserted { item.id = UUID(); ids.insert(item.id) }
            return item
        }
        _drafts = State(initialValue: drafts)
    }
    private var selectedDrafts: [RailJourney] { drafts.filter { selected.contains($0.id) } }
    private func priced(_ ride: RailJourney) -> RailJourney? {
        guard let input = fareInputs[ride.id] else { return ride }
        return ride.applyingFare(input)
    }
    private func recomputeDuplicates() {
        let new = PassportDuplicates.review(drafts, existing: passport.journeys)
        let ids = Set(new.keys)
        selected.subtract(ids.subtracting(duplicates))
        matches = new; duplicates = ids
        if batch.isBookReview { selected.subtract(ids) }
    }
    private func register(allowSimilar: Bool = false) {
        let rows = selectedDrafts.compactMap(priced)
        guard !rows.isEmpty, rows.count == selected.count, !passport.readOnly,
              rows.allSatisfy({ $0.validationMessage == nil }) else { return }
        let fresh = PassportDuplicates.review(drafts, existing: passport.journeys)
        let conflicts = selected.intersection(Set(fresh.keys))
        if batch.isBookReview, !conflicts.isEmpty { selected.subtract(conflicts); recomputeDuplicates(); return }
        if !conflicts.isEmpty, !allowSimilar { matches = fresh; confirmSimilar = true; return }
        if passport.importReviewed(rows, keepingExisting:batch.backupIDs) { onSaved(Set(rows.map(\.id))); dismiss() }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(batch.captureBatchID == nil ? "导入前核对" : "核对本次拍摄").atlasFont(.title2.weight(.semibold))
            Text(batch.isSection ? "区间将存为待核对。实际乘车后，可在护照里改为已乘坐。重复候选默认跳过。" : batch.isBookReview ? "这里只修改草稿。原票册不会改变，已导入的卡不会再新建。" : "请核对候选记录。重复候选默认跳过，手动勾选会另存一条。")
                .atlasFont(.caption).foregroundStyle(.secondary)
            ForEach(Array(batch.notes.enumerated()), id: \.offset) { _, note in
                Text(note).atlasFont(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
            if !batch.isSection && !drafts.isEmpty {
                if batch.isBookReview {
                    Text("仍缺到站：\(drafts.filter { $0.to.isEmpty }.count) 张。补完后点「全选可导入项」，或勾选单张。").atlasFont(.caption)
                }
                PassportBatchBar(allTitle: "全选可导入项", isEmpty: selected.isEmpty,
                    selectAll: {
                        let available = JourneyImportBatch.selection(drafts, existing: passport.journeys).selected
                        selected = available
                    }, clear: { selected.removeAll() },
                    change: { status in
                        for i in drafts.indices where selected.contains(drafts[i].id) { drafts[i].status = status }
                    })
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach($drafts) { $journey in
                        HStack(alignment: .top, spacing: 10) {
                            Toggle("选入", isOn: Binding(get: { selected.contains(journey.id) }, set: { value in
                                if value { selected.insert(journey.id) } else { selected.remove(journey.id) }
                            })).labelsHidden().padding(.top, 3)
                                .disabled(batch.isBookReview && duplicates.contains(journey.id))
                            DisclosureGroup {
                                if batch.isSection {
                                    Text("\(journey.departure) 上车 · \(journey.source) · 待核对").atlasFont(.caption)
                                } else {
                                    if let options = batch.stationOptions[journey.id] {
                                        Menu("选择来源中出现的到站") {
                                            ForEach(options, id: \.self) { name in Button(name) { journey.to = name } }
                                        }
                                    }
                                    JourneyFields(journey: $journey, fareInput: Binding(
                                        get: { fareInputs[journey.id] ?? journey.ticket?.fare ?? "" },
                                        set: { fareInputs[journey.id] = $0 }
                                    )).padding(.top, 14)
                                    if let review = batch.paperReviews[journey.id] {
                                        PaperIdentityReview(value:review.identity)
                                    }
                                    #if os(iOS)
                                    if batch.captureBatchID != nil {
                                        TicketCaptureThumbnail(id: journey.id)
                                        Button("不登记这张，移出暂存箱", role: .destructive) { stagedSkip = journey }
                                    }
                                    #endif
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("\(journey.date.isEmpty ? "日期待补" : journey.date) · \(journey.train)")
                                        .atlasFont(.subheadline.weight(.medium))
                                    Text("\(journey.from.isEmpty ? "出发站待补" : journey.from) → \(journey.to.isEmpty ? "到达站待补" : journey.to)")
                                        .atlasFont(.subheadline)
                                    Text(journey.status.title).atlasFont(.caption).foregroundStyle(.secondary)
                                    if let review = batch.paperReviews[journey.id] {
                                        if !review.qrMessage.isEmpty { Text(review.qrMessage).atlasFont(.caption) }
                                        ForEach(review.warnings,id:\.self) { Text($0).atlasFont(.caption).foregroundStyle(.orange) }
                                    }
                                    if let p = journey.passengerOwner { Text("乘车人：\(p.rawValue)").atlasFont(.caption) }
                                    if batch.stationOptions[journey.id] != nil && journey.to.isEmpty {
                                        Text("有多个可能匹配，展开核对").atlasFont(.caption).foregroundStyle(.orange)
                                    }
                                    if let hits = matches[journey.id] {
                                        ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in
                                            Text("可能重复：\(hit.detail)（\(hit.reason)）").atlasFont(.caption).foregroundStyle(.orange)
                                        }
                                    }
                                    if let message = journey.validationMessage { Text(message).atlasFont(.caption).foregroundStyle(.orange) }
                                }
                            }
                        }.padding(14).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }.frame(minHeight: 180, idealHeight: 360, maxHeight: 500)
            if let error = passport.error { Text(error).atlasFont(.caption).foregroundStyle(.orange) }
            HStack {
                Text("\(drafts.count) 条候选 · 已选 \(selected.count) 条").atlasFont(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(batch.captureBatchID == nil ? "取消" : "稍后核对") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(batch.captureBatchID == nil ? "导入所选" : "登记所选") { register() }.buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("passport-import-selected")
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || selectedDrafts.contains { $0.validationMessage != nil || priced($0) == nil } || passport.readOnly)
            }
        }.padding(24)
        .alert("所选行程可能重复", isPresented: $confirmSimilar) {
            Button("返回核对", role: .cancel) {}
            Button("仍然登记所选") { register(allowSimilar: true) }
        } message: { Text("标有「可能重复」的条目也会另存一条，原记录保持不变。") }
        .confirmationDialog("移出这张暂存票？", isPresented: Binding(
            get: { stagedSkip != nil }, set: { if !$0 { stagedSkip = nil } }
        ), titleVisibility: .visible, presenting: stagedSkip) { row in
            Button("移出这张", role: .destructive) {
                selected.remove(row.id); drafts.removeAll { $0.id == row.id }
                onSaved([row.id]); if drafts.isEmpty { dismiss() }
            }
        } message: { _ in Text("只移除这张待登记的票面，不修改铁路护照。") }
        #if os(macOS)
        .frame(minWidth: 530, idealWidth: 660)
        #endif
        .onAppear {
            guard !initialized else { return }; initialized = true
            let result = JourneyImportBatch.selection(drafts, existing: passport.journeys)
            selected = result.selected
            recomputeDuplicates()
        }
        .onChange(of: drafts) { old, next in
            recomputeDuplicates()
            if batch.captureBatchID != nil {
                for (before, after) in zip(old, next) where before != after { if let r = priced(after) { onDraftChange(r) } }
            }
        }
        .onChange(of: fareInputs) { old, next in
            if batch.captureBatchID != nil {
                for r in drafts where old[r.id] != next[r.id] { if let value = priced(r) { onDraftChange(value) } }
            }
        }
        .onChange(of: passport.journeys) { _, _ in recomputeDuplicates() }
    }
}

#if os(iOS)
/// Own the observation inside the cover so its live counters don't depend on the presenting view redrawing.
private struct TicketBatchCameraSurface: View {
    @ObservedObject var inbox: TicketCaptureInbox
    let onDone: () -> Void
    let onCancel: () -> Void
    var body: some View {
        TicketCameraInput(saved: inbox.rows.count, processed: inbox.processed, onImage: { photo in
            try await inbox.stage(photo.data, guide: photo.guide)
            return (inbox.rows.count, inbox.processed)
        }, onDone: onDone, onCancel: onCancel)
    }
}

private struct TicketCaptureThumbnail: View {
    let id: UUID
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("框内票面照片") }
            else { Text("正在读取暂存票面…").atlasFont(.caption) }
        }.privacySensitive().task(id: id) {
            if let data = try? await TicketCaptureInbox.shared.image(id), !Task.isCancelled { image = UIImage(data: data) }
        }
    }
}
#endif

private struct PassportDuplicateLedgerView: View {
    let rows: [RailJourney]
    @Environment(\.dismiss) private var dismiss
    @State private var matches: [UUID:[PassportDuplicates.Hit]]?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("检查重复行程").atlasFont(.title2.bold())
            if let matches {
                if matches.isEmpty { Text("没有找到疑似重复的行程。") }
                else {
                    Text("有 \(matches.count) 条记录与更早列出的条目相似。请核对车次、区间和席位，原记录都已保留。").atlasFont(.caption)
                    List(rows.filter { matches[$0.id] != nil }) { row in
                        VStack(alignment: .leading) {
                            Text(PassportDuplicates.label(row)).bold()
                            if let ticket = row.ticket { Text(ticket.description).atlasFont(.caption) }
                            ForEach(Array((matches[row.id] ?? []).enumerated()), id: \.offset) { _, hit in
                                Text("\(hit.reason)：\(hit.detail)").atlasFont(.caption)
                            }
                        }
                    }
                }
            } else { ProgressView("正在检查护照…") }
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding()
        .task {
            let input = rows
            matches = await Task.detached(priority: .userInitiated) {
                var index = PassportDuplicates(), result: [UUID:[PassportDuplicates.Hit]] = [:]
                for r in input {
                    let hits = index.matches(r)
                    if !hits.isEmpty { result[r.id] = hits }
                    index.add(r, label: [PassportDuplicates.label(r), r.ticket?.description ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                }
                return result
            }.value
        }
    }
}

private struct PassportBatchBar: View {
    let allTitle: String
    let isEmpty: Bool
    let selectAll, clear: () -> Void
    let change: (RailJourney.Status) -> Void
    @ViewBuilder private var buttons: some View {
        Button(allTitle, action: selectAll)
        Button("清空选择", action: clear).disabled(isEmpty)
        Menu("批量改状态") {
            ForEach(RailJourney.Status.allCases, id: \.self) { status in
                Button(status.title) { change(status) }
            }
        }.disabled(isEmpty)
    }
    var body: some View {
        ViewThatFits(in: .horizontal) { HStack { buttons }; VStack(alignment: .leading) { buttons } }
            .atlasFont(.subheadline)
    }
}

private struct PassportOwnerComparison: View {
    let rows: [PassportEvidence.OwnerChange]
    let evidence: [RailJourney]
    @Binding var message: String
    @EnvironmentObject private var passport: JourneyStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID>
    @State private var failure: String?

    init(rows:[PassportEvidence.OwnerChange], evidence:[RailJourney], message:Binding<String>) {
        self.rows = rows; self.evidence = evidence; _message = message
        _selected = State(initialValue: Set(rows.filter{!$0.needsExplicitChoice}.map(\.id)))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("核对乘车人").atlasFont(.headline)
            Text("逐票比较账本和积分明细。与原标记不符的票请单独勾选。只改归属，保留座位、票价和乘坐状态。")
                .atlasFont(.callout)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:9) {
                    ForEach([true,false],id:\.self) { conflict in
                        let group = rows.filter{$0.needsExplicitChoice == conflict}
                        if !group.isEmpty {
                            Text(conflict ? "与原标记不同（\(group.count) 张）" : "可补的归属（\(group.count) 张）").atlasFont(.subheadline.bold())
                            ForEach(group) { row in
                                let r = row.before
                                Toggle(isOn:Binding(get:{selected.contains(row.id)},set:{ on in
                                    if on { selected.insert(row.id) } else { selected.remove(row.id) }
                                })) {
                                    VStack(alignment:.leading,spacing:3) {
                                        Text("\(r.date)　\(r.train)　\(r.from) → \(r.to)")
                                        Text("账本：\(r.passengerOwner?.rawValue ?? (r.isPersonalTravel ? "未单列，计入本人" : "未填写"))　积分明细：\(row.owner.rawValue)")
                                        if let text = r.ticket?.description, !text.isEmpty { Text(text).atlasFont(.caption).foregroundStyle(.secondary) }
                                    }
                                }.accessibilityIdentifier("passport-owner-choice")
                            }
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("应用选中的 \(selected.count) 张") {
                    if passport.saveReviewedOwners(evidence,preview:rows,selected:selected) {
                        message = "已更新 \(selected.count) 张票的乘车人。"; dismiss()
                    } else { failure = passport.error ?? "未保存，请重新核对。" }
                }.disabled(selected.isEmpty).buttonStyle(.borderedProminent)
            }
        }.padding(20)
        #if os(macOS)
        .frame(minWidth:500,minHeight:370)
        #endif
    }
}

private struct PassportEvidencePanel: View {
    let review: (JourneyImportBatch) -> Void
    @EnvironmentObject private var passport: JourneyStore
    @State private var ticketPreview: TicketPreview?
    private enum TicketPreview: Identifiable {
        case fields([RailJourney]), owners([PassportEvidence.OwnerChange])
        var id: String { switch self { case .fields: "fields"; case .owners: "owners" } }
    }
    private enum Picking { case album, evidence }
    @State private var picking = Picking.album
    @State private var choosing = false
    @State private var busy = false
    @State private var source = PassportEvidenceSource.points
    @State private var text = ""
    @State private var personalName = ""
    @State private var book: [RailJourney] = []
    @State private var evidence: [RailJourney] = []
    @State private var message = ""
    var body: some View {
        DisclosureGroup("用积分或航旅纵横补到站") {
            VStack(alignment: .leading, spacing: 10) {
                Text("可选积分 CSV、截图或 PDF。CSV 可带席别、车厢、座位和票价；支持 17B、17a、3下铺，以及卧铺编码 0031。")
                    .atlasFont(.caption).foregroundStyle(.secondary)
                Button(book.isEmpty ? "选择纪念票册（可选）" : "重新选择纪念票册") { picking = .album; choosing = true }
                if !book.isEmpty {
                    Text("票册 \(book.count) 张，\(book.filter { $0.to.isEmpty }.count) 张缺到站").atlasFont(.caption)
                }
                Picker("明细来源", selection: $source) {
                    ForEach(PassportEvidenceSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu)
                if source == .points {
                    SecureField("本人票面姓名（可选）", text: $personalName)
                        .accessibilityIdentifier("passport-points-personal-name")
                        .disabled(busy || !evidence.isEmpty)
                    Text("表里有「乘车人归属」可直接读。只有姓名时，先填自己的票面姓名。也可一次粘贴一张票的文字，保留「乘车人：」「乘车日期」和「车次」标签。多张票一起核对请用表格；姓名只在本机比对。")
                        .atlasFont(.caption).foregroundStyle(.secondary)
                }
                TextEditor(text: $text).frame(minHeight: 60, idealHeight: 80)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary)).accessibilityLabel("粘贴乘车明细")
                HStack {
                    Button("提取文字") { extractText() }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("多选截图或文件") { picking = .evidence; choosing = true }
                }
                if busy { ProgressView("正在本机读取…") }
                if !message.isEmpty { Text(message).atlasFont(.caption).textSelection(.enabled) }
                if !evidence.isEmpty {
                    HStack {
                        Text("已收集 \(evidence.count) 条来源明细").atlasFont(.caption)
                        Button("清空本次明细") { evidence = []; personalName = ""; message = ""; ticketPreview = nil }
                            .disabled(busy)
                    }
                    Button("核对来源行程") {
                        review(.init(journeys: evidence, notes: ["请核对后再存入护照。"]))
                    }
                    if !passport.journeys.isEmpty {
                        Button("用明细核对已有行程的乘车人") {
                            let rows = PassportEvidence.ownershipReview(book: passport.journeys, evidence: evidence)
                            if rows.isEmpty { message = "没有可核实的归属差异。若仍有疑问，请检查乘车人或归属列；同车厢多人还需能对上座铺位。" }
                            else { ticketPreview = .owners(rows) }
                        }
                        Button("给已有行程补票面信息") {
                            let rows = PassportEvidence.ticketUpdates(book:passport.journeys,evidence:evidence)
                            if rows.isEmpty { message = "没有可安全补入的空字段：请检查区间、重复记录或已有座位。" }
                            else { ticketPreview = .fields(rows) }
                        }
                    }
                }
                if !book.isEmpty {
                    Button("核对票册与到站") {
                        let match = PassportEvidence.reconcile(book: book, evidence: evidence)
                        review(.init(journeys: match.drafts, notes: [
                            "补出 \(match.filled) 个到站、\(match.ticketFilled) 张票的票面字段；\(match.options.count) 张需手选到站；\(match.unmatched) 条明细未匹配。"
                        ], stationOptions: match.options, isBookReview: true))
                    }.buttonStyle(.borderedProminent)
                }
                if !evidence.isEmpty || !book.isEmpty {
                    Button("清空本轮材料") { book = []; evidence = []; text = ""; message = "" }
                        .atlasFont(.caption)
                }
            }.padding(.top, 8).disabled(busy)
        }.sheet(item:$ticketPreview) { preview in
            switch preview {
            case let .owners(rows):
                PassportOwnerComparison(rows:rows, evidence:evidence, message:$message)
            case let .fields(rows):
            VStack(alignment:.leading,spacing:12) {
                Text("补全 \(rows.count) 条已有行程").atlasFont(.headline)
                Text("只补空缺的票面信息。座位冲突和同区间多条记录会跳过，乘坐状态保持原样。").atlasFont(.caption)
                ScrollView { LazyVStack(alignment:.leading,spacing:8) {
                    ForEach(rows) { r in
                        Text("\(r.date) \(r.train)　\(r.from) → \(r.to)\n\(r.ticket?.description ?? "")").atlasFont(.callout)
                    }
                } }
                HStack { Spacer(); Button("取消") { ticketPreview = nil }
                    Button("确认补全") {
                        if passport.fillTicketFields(evidence,expecting:rows) { message = "已更新 \(rows.count) 条已有行程。" }
                        else { message = passport.error ?? "未保存。" }
                        ticketPreview = nil
                    }.buttonStyle(.borderedProminent)
                }
            }.padding(20)
            #if os(macOS)
            .frame(minWidth:480,minHeight:320)
            #endif
            }
        }.fileImporter(isPresented: $choosing,
            allowedContentTypes: picking == .album ? [.passportDatabase, .database, .data] : [.image, .pdf, .plainText, .commaSeparatedText, .data],
            allowsMultipleSelection: picking == .evidence) { selection in
                guard case let .success(urls) = selection, let first = urls.first else { return }
                let mode = picking, origin = source, name = personalName
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        if mode == .album {
                            book = try await JourneyDocumentImport.readBook(first); message = ""
                        } else {
                            let r = await JourneyDocumentImport.read(urls, evidence: origin, personalName: name)
                            add(r.journeys, notes: r.notes)
                        }
                    } catch { message = error.localizedDescription }
                }
            }
    }
    private func add(_ rides: [RailJourney], notes: [String]) {
        let oldCount = evidence.count
        evidence = PassportEvidence.mergeBatch(evidence, rides)
        message = (["本次新增 \(evidence.count - oldCount) 条。"] + notes.prefix(4)).joined(separator: " ")
    }
    private func extractText() {
        let input = text, origin = source, name = personalName
        busy = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { PassportEvidence.extract(input, source: origin, personalName: name) }.value
            add(r.rides, notes: r.skipped > 0 ? ["\(r.skipped) 段缺少乘车字段或不属于铁路乘车。"] : [])
            if !r.rides.isEmpty && r.skipped == 0 { text = "" }
            busy = false
        }
    }

}
