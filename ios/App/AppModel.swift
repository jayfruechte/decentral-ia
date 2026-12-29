import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    private(set) var reports: [Report] = []
    private(set) var link: LinkState = .idle
    private(set) var found: [FoundRadio] = []
    private(set) var foundOnWiFi: [FoundRadio] = []
    private(set) var channels: [RadioChannel] = []
    private(set) var channel: RadioChannel?
    /// Something went wrong that the person should know about.
    private(set) var problem: String?
    var selected: Report?

    private(set) var chat: [HeardMessage] = []
    private(set) var outgoing: [Outgoing] = []
    private(set) var contacts: [ContactEntry] = []
    private(set) var notes: [MapNote] = []
    private(set) var relays: [Relay] = []
    private(set) var partialRelays: [PartialRelay] = []
    private(set) var lines: [MapLine] = []
    /// Other people's drawings, from files.
    private(set) var layers: [HeldLayer] = []
    private(set) var myLayers: [MyLayer] = []
    /// A layer file someone gave this phone, waiting for the person to look at it.
    var openedLayer: OpenedLayer?
    /// The layer whose note was tapped on the map.
    var shownLayer: HeldLayer.ID?
    /// The path being measured on the map; nil when not measuring.
    var measuring: Drawing?
    var drawingShape = Drawing.Shape.points
    /// What a drag would leave, while the finger is still down.
    var liveDrawing: Drawing?
    /// A note being written or looked at.
    var editingNote: MapNote?
    private(set) var identity: Identity?
    /// The key is there but couldn't be read just now. Nothing may replace it meanwhile.
    private(set) var identityUnreadable = false

    /// Where the map is looking, for "within so many miles of here".
    @ObservationIgnored var mapCenter = MapLibrary.start()
    /// Reports whose pins are on top of one another, to pick from.
    var stack: [Report] = []
    var filter = ReportFilter.load() { didSet { filter.save() } }
    /// Names, icons and colors the owner gave to other tags.
    var customCategories = CustomCategory.load() {
        didSet {
            CustomCategory.save(customCategories)
            // A deleted category's settings go too, so adding it again can't quietly hide reports.
            let gone = Set(oldValue.map(\.tag)).subtracting(customCategories.map(\.tag))
            if !filter.hidden.isDisjoint(with: gone) { filter.hidden.subtract(gone) }
            if gone.contains(where: { lifetimes.byCategory[$0] != nil }) { gone.forEach { lifetimes.byCategory[$0] = nil } }
            reports = reports.map { $0.named(by: customCategories) }
            if let open = selected { selected = open.named(by: customCategories) }
        }
    }
    /// Kinds of useful places drawn on the map. None until someone asks.
    var shownPlaces = Set((UserDefaults.standard.stringArray(forKey: "shownPlaces") ?? []).compactMap(UsefulPlace.Kind.init)) {
        didSet { UserDefaults.standard.set(shownPlaces.map(\.rawValue).sorted(), forKey: "shownPlaces") }
    }
    var openPlace: UsefulPlace?

    /// Where radios on the mesh say they are.
    private(set) var antennas = Antennas()
    var showingAntennas = UserDefaults.standard.object(forKey: "showAntennas") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showingAntennas, forKey: "showAntennas")
            if !showingAntennas { ringedAntenna = nil }
        }
    }
    /// From the added maps, not from any radio here.
    private var listedAntennas: [KnownAntenna] = []
    var showingKnownAntennas = UserDefaults.standard.object(forKey: "showKnownAntennas") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showingKnownAntennas, forKey: "showKnownAntennas") }
    }
    /// What your own radio says about a radio beats any list.
    var knownAntennas: [KnownAntenna] {
        guard !listedAntennas.isEmpty else { return [] }
        let heard = Set(antennas.all.map(\.id))
        return heard.isEmpty ? listedAntennas : listedAntennas.filter { !heard.contains($0.id) }
    }
    /// The known antennas under one tap.
    var openKnown: [KnownAntenna] = []
    /// The radios under one tap.
    var openAntennas: [UInt32] = []
    /// The one whose possible area is drawn on the map.
    var ringedAntenna: UInt32?

    // MARK: Maps

    private(set) var maps: [AddedMap] = []
    private(set) var places = UsefulPlaces.bundled
    /// A map file being checked and copied.
    private(set) var addingMap = false
    var addedMap: AddedMap?
    /// The copy that one took the place of.
    private(set) var replacedMap: AddedMap?
    var mapProblem: String?
    @ObservationIgnored private var bundledStreets: StreetIndex?
    private let library = MapLibrary()

    /// The map whose town a corner without a town means. Nil is Des Moines.
    var homeMap = UserDefaults.standard.string(forKey: "homeMap") {
        didSet {
            UserDefaults.standard.set(homeMap, forKey: "homeMap")
            loadMaps()
        }
    }

    var homeName: String { maps.first { $0.id == homeMap }?.name ?? "Des Moines" }

    private func loadMaps() {
        maps = library.all()
        places = UsefulPlaces([.bundled] + maps.map(library.places))
        listedAntennas = KnownAntenna.merge(maps.map(library.known))
        var indexes = maps.compactMap { map in (try? library.streets(map)).map { (id: map.id, name: map.name, streets: $0) } }
        guard let home = maps.first(where: { $0.id == homeMap }), let i = indexes.firstIndex(where: { $0.id == home.id }) else {
            inbox?.use(home: .desMoines, streets: bundledStreets, others: indexes.map { ($0.name, $0.streets) })
            return
        }
        let streets = indexes.remove(at: i).streets
        inbox?.use(home: home.home, streets: streets, others: (bundledStreets.map { [("Des Moines area", $0)] } ?? []) + indexes.map { ($0.name, $0.streets) })
    }

    /// Looking closely at a place that no map here covers.
    private(set) var noDetailedMap = false

    func mapMoved(to center: Coordinate, zoom: Double) {
        mapCenter = center
        let metro = (41.34...41.80).contains(center.latitude) && (-93.95 ... -93.35).contains(center.longitude)
        let blank = zoom >= 8.5 && !metro && !maps.contains { $0.contains(center) }
        if blank != noDetailedMap { noDetailedMap = blank }
    }

    /// Takes in a map file. Checking one takes a few seconds, so it's done in the background.
    func addMap(_ url: URL) {
        guard !addingMap else { return }
        addingMap = true
        mapProblem = nil
        let library = library
        Task {
            let result = await Task.detached { () -> Result<AddedMap, Error> in
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped { url.stopAccessingSecurityScopedResource() }
                    if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
                }
                return Result { try library.add(url) }
            }.value
            addingMap = false
            switch result {
            case .success(let map):
                replacedMap = maps.first { $0.id == map.id }
                loadMaps()
                addedMap = map
            case .failure(let error): mapProblem = error.localizedDescription
            }
        }
    }

    func delete(_ map: AddedMap) {
        do { try library.delete(map) } catch { mapProblem = "It couldn't be deleted. (\(error.localizedDescription))" }
        if homeMap == map.id { homeMap = nil } else { loadMaps() }
    }
    var mapFocus: MapFocus?
    var lifetimes = Lifetimes.load() {
        didSet {
            lifetimes.save()
            suggest()
        }
    }
    var hereLimits = HereLimits.load() {
        didSet {
            hereLimits.save()
            inbox?.limits = hereLimits
        }
    }
    /// Brought up to date now and then, so old reports leave the map while it's open.
    private(set) var now = Date()

    private var active: [Report] { reports.filter { !$0.isDeclined && !lifetimes.isExpired($0, at: now) } }
    private var current: [Report] { active.filter(filter.shows) }
    /// Weather alerts cover whole counties, so they never need a pin.
    var toReview: [Report] { current.filter { $0.coordinate == nil && $0.weatherAlert == nil } }
    var alertReports: [Report] { current.filter { $0.coordinate == nil && $0.weatherAlert != nil } }
    /// In effect now. Filters don't hide these.
    var weatherAlerts: [(alert: WeatherAlert, report: Report)] { WeatherAlert.active(reports, at: now) }
    var onMap: [Report] { current.filter { $0.coordinate != nil } }
    /// Set while the map shows an earlier moment. Lists always show now.
    var lookingBack: LookBack?
    /// What could be on the map at some moment, expired or not.
    private var placed: [Report] { reports.filter { !$0.isDeclined && $0.coordinate != nil && filter.shows($0) } }
    var pins: [Report] {
        guard let lookingBack else { return onMap }
        return placed.filter { lookingBack.shows($0, lifetimes: lifetimes) }
    }
    /// Heard after the moment on the map, including any that came in since.
    var laterCount: Int {
        guard let lookingBack else { return 0 }
        return placed.filter { $0.observedAt > lookingBack.moment && $0.category != .sos }.count
    }
    func lookBack() { lookingBack = LookBack(placed, now: Date()) }

    /// Left out by the filters.
    var filteredOut: [Report] { active.filter { !filter.shows($0) } }
    var expired: [Report] { reports.filter { !$0.isDeclined && lifetimes.isExpired($0, at: now) } }
    func tick() {
        now = Date()
        suggest()
    }

    /// Reports that may be the same incident as each report, by row number.
    private(set) var suggestions: [Int64: [Report]] = [:]
    private func suggest() { suggestions = Grouping.suggestions(active, apart: apart) }
    @ObservationIgnored private var apart: Set<Grouping.Apart> = []

    /// Others the owner grouped with this one.
    func grouped(with report: Report) -> [Report] {
        guard let incident = report.incident else { return [] }
        return reports.filter { $0.incident == incident && $0.id != report.id }
    }

    /// What this report could be grouped with by hand, nearest first.
    func groupable(with report: Report) -> [Report] {
        guard report.canBeGrouped, let place = report.coordinate else { return [] }
        return active.filter { $0.canBeGrouped && $0.id != report.id && ($0.incident == nil || $0.incident != report.incident) }
            .sorted { $0.coordinate!.distance(to: place) < $1.coordinate!.distance(to: place) }
    }

    func group(_ a: Report, _ b: Report) { perform("They couldn't be grouped") { try store?.group(a, b) } }
    func ungroup(_ report: Report) { perform("It couldn't be taken out") { try store?.ungroup(report) } }
    func notSame(_ a: Report, _ b: Report) { perform("That couldn't be saved") { try store?.notSame(a, b) } }
    var archived: [Report] { reports.filter(\.isDeclined) }
    /// Other people's reports still waiting for a location.
    var reviewCount: Int { toReview.filter { !$0.isMine }.count }
    var isConnected: Bool { if case .connected = link { true } else { false } }

    @ObservationIgnored private var outbox: Outbox?
    @ObservationIgnored private var myNode: UInt32?
    @ObservationIgnored private var hopLimit = ToRadio.defaultHopLimit
    /// The packet being handed to the radio. One at a time.
    @ObservationIgnored private var inFlight: UInt32?
    @ObservationIgnored private var wake: Timer?
    /// Set while the radio says its own queue is full. It runs out, in case the radio never says otherwise.
    private(set) var busy = BusyHold()
    var isRadioBusy: Bool { busy.remaining() != nil }

    @ObservationIgnored private var store: Store?
    @ObservationIgnored private var inbox: Inbox?
    @ObservationIgnored private let bluetooth: RadioLink
    @ObservationIgnored private let network: NetworkRadio
    /// The one in use. Only its messages are listened to.
    @ObservationIgnored private var radio: RadioLink
    @ObservationIgnored private var incoming: [RadioChannel] = []
    private static let channelKey = "reportChannel"
    /// The last radio's channels, so messages can be written and queued while it's out of reach.
    private static let channelsKey = "knownChannels"

    init(bluetooth: RadioLink, network: NetworkRadio = NetworkRadio(), database: URL?, streets: URL?) {
        self.bluetooth = bluetooth
        self.network = network
        radio = NetworkRadio.hasSavedRadio ? network : bluetooth
        if NetworkRadio.hasSavedRadio || BluetoothRadio.hasSavedRadio,
           let data = UserDefaults.standard.data(forKey: Self.channelsKey),
           let known = try? JSONDecoder().decode([RadioChannel].self, from: data) {
            channels = known
            channel = Self.preferred(known)
        }
        do {
            let store = try Store(url: database)
            var index: StreetIndex?
            if let streets { index = try StreetIndex(json: Data(contentsOf: streets)) }
            self.store = store
            inbox = Inbox(store: store, streets: index)
            bundledStreets = index
            loadMaps()
            coverage = try store.coverage()
            inbox?.limits = hereLimits
            let outbox = Outbox(store: store)
            try outbox.recover()
            self.outbox = outbox
            loadIdentity()
            try refresh()
        } catch {
            problem = "Reports can't be saved on this phone right now. (\(error))"
        }
        bluetooth.onFound = { [weak self] found in MainActor.assumeIsolated { self?.found = found } }
        network.onFound = { [weak self] found in MainActor.assumeIsolated { self?.foundOnWiFi = found } }
        use(radio)
    }

    func start() { radio.start() }

    func scan() {
        use(bluetooth)
        bluetooth.scan()
    }
    func scanWiFi() { network.scan() }
    func stopScan() {
        bluetooth.stopScan()
        network.stopScan()
        foundOnWiFi = []
    }

    func connect(_ found: FoundRadio) {
        use(bluetooth)
        bluetooth.connect(found.id)
    }
    func connectWiFi(_ found: FoundRadio) {
        use(network)
        network.connect(found.id)
    }
    func connectWiFi(address: String) {
        use(network)
        network.connect(address: address)
    }

    func forgetRadio() {
        myNode = nil
        antennas = Antennas()
        ringedAntenna = nil
        abandonHandover()
        radio.forget()
        channels = []
        channel = nil
        UserDefaults.standard.removeObject(forKey: Self.channelsKey)
        perform("The chat couldn't be loaded") { try refresh() }
    }

    private func use(_ next: RadioLink) {
        for link in [bluetooth, network] as [RadioLink] {
            link.onState = nil
            link.onData = nil
        }
        if radio !== next {
            myNode = nil
            abandonHandover()
        }
        radio = next
        next.onState = { [weak self] state in MainActor.assumeIsolated { self?.linkChanged(state) } }
        next.onData = { [weak self] data in MainActor.assumeIsolated { self?.receive(data) } }
    }

    /// The app is on screen again. Bluetooth keeps itself connected; Wi-Fi doesn't.
    func returned() {
        tick()
        if identityUnreadable {
            loadIdentity()
            perform("Reports couldn't be loaded") { try refresh() }
        }
        if radio === network { network.start() }
        pump()
    }

    /// Channels heard besides the main one, by name.
    private(set) var alsoHearing = Set(UserDefaults.standard.stringArray(forKey: "alsoHearing") ?? []) {
        didSet { UserDefaults.standard.set(Array(alsoHearing), forKey: "alsoHearing") }
    }
    private var listening: Listening { Listening(main: channel, others: alsoHearing) }
    /// The main channel first.
    var heardChannels: [RadioChannel] {
        (channel.map { [$0] } ?? []) + channels.filter { $0 != channel && listening.hears($0, among: channels) }
    }
    func setAlsoHearing(_ on: Bool, _ channel: RadioChannel) {
        if on { alsoHearing.insert(channel.title) } else { alsoHearing.remove(channel.title) }
    }
    /// Reports say which channel they came from once there's more than one.
    var showsChannels: Bool { reportChannels.count > 1 }
    var reportChannels: [String] { Set(reports.map(\.channel)).filter { !$0.isEmpty }.sorted() }

    func listen(to channel: RadioChannel) {
        var listening = listening
        listening.move(to: channel)
        alsoHearing = listening.others
        self.channel = channel
        UserDefaults.standard.set(channel.title, forKey: Self.channelKey)
        perform("The chat couldn't be loaded") { try refresh() }
    }

    // MARK: Review

    func decide(_ report: Report, _ verdict: Verdict?, note: String = "") {
        perform("Your decision couldn't be saved") { try store?.decide(report, verdict, note: note) }
    }

    func keep(_ report: Report, until date: Date?) {
        perform("That couldn't be saved") { try store?.keep(report, until: date) }
    }

    func pin(_ report: Report, at place: Coordinate?) {
        perform("The pin couldn't be saved") { try store?.pin(report, at: place) }
    }

    func save(_ note: MapNote) {
        perform("The note couldn't be saved") { try store?.save(note) }
    }
    func delete(_ note: MapNote) {
        perform("The note couldn't be deleted") { try store?.delete(note) }
    }

    /// How many reports on the map now fall inside an area. Nil when its sides cross, so it has no clear inside.
    func reportsInside(_ points: [Coordinate]) -> String? {
        guard !MapLine.crossesItself(points) else { return nil }
        let count = pins.filter { $0.coordinate.map { MapLine.contains(points, $0) } ?? false }.count
        return count == 1 ? "1 report inside" : "\(count) reports inside"
    }

    func save(_ line: MapLine) {
        perform("The line couldn't be saved") { try store?.save(line) }
    }
    func delete(_ line: MapLine) {
        perform("The line couldn't be deleted") { try store?.delete(line) }
    }

    // MARK: Sync

    private(set) var isPairedForSync = SyncPairing.load() != nil
    private(set) var isSyncing = false
    private(set) var syncOutcome: Sync.Outcome?
    private(set) var syncProblem: String?
    private(set) var lastSynced: Date?

    /// The app can start while the iPhone is locked, when the Keychain can't be read.
    func checkSyncPairing() { isPairedForSync = SyncPairing.load() != nil }

    /// Syncs with the paired desktop, or pairs first when given its code.
    func sync(code: String? = nil, choices: [Sync.Conflict: Sync.Side] = [:]) async {
        guard !isSyncing, let store else { return }
        isSyncing = true
        syncProblem = nil
        defer { isSyncing = false }
        do {
            guard let pairing = try code.map(SyncPairing.init(code:)) ?? SyncPairing.load() else { throw SyncFailure.refused }
            let link = SyncLink(pairing)
            defer { link.close() }
            link.onPaired = { try $0.save() }
            defer { isPairedForSync = SyncPairing.load() != nil }
            try await link.open()
            syncOutcome = try await Sync.run(store: store, peer: link, choices: choices)
            try refresh()
        } catch {
            // The last result isn't this one's.
            syncOutcome = nil
            syncProblem = (error as? SyncFailure)?.errorDescription ?? "Sync couldn't be saved on this iPhone. (\(error))"
        }
    }

    /// Forgets the desktop here, and there too if it's listening. What was last synced is remembered in case it's paired again.
    func unpairSync() async {
        guard !isSyncing, let pairing = SyncPairing.load() else { return }
        isSyncing = true
        defer { isSyncing = false }
        SyncPairing.forget()
        isPairedForSync = false
        (syncOutcome, syncProblem) = (nil, nil)
        let link = SyncLink(pairing, wait: 4)
        defer { link.close() }
        guard (try? await link.open()) != nil else { return }
        try? await link.unpair()
    }

    // MARK: Sending

    /// Queues a report. Throws `Compose.Problem` or `Outbox.NeedsPublicConfirmation`.
    func sendReport(_ tag: String, description: String, at place: Coordinate?, sign: Bool = false,
                    publicConfirmed: Bool = false) throws {
        let limit = sign ? Compose.maxBytes - DIA1.suffixBytes : Compose.maxBytes
        let text = try Compose.checkedReport(tag, description: description, at: place, limit: limit)
        guard sign, let identity else { return try queue(.report, text, publicConfirmed: publicConfirmed) }
        guard let channel, let outbox else { throw NoChannel() }
        try outbox.add(try DIA1.sign(text, key: identity.key), channel: channel, publicConfirmed: publicConfirmed)
        try refresh()
        pump()
    }

    /// Adds news to a report, on the channel it came from. Throws like `sendReport`.
    func sendFollowUp(_ followUp: FollowUp, on report: Report, sign: Bool, publicConfirmed: Bool = false) throws {
        guard let channel = channels.first(where: { $0.title == report.channel }), let outbox else { throw NoChannel() }
        let limit = sign ? Compose.maxBytes - DIA1.suffixBytes : Compose.maxBytes
        let text = try Compose.checkedFollowUp(followUp, limit: limit)
        if sign, let identity {
            try outbox.add(try DIA1.sign(text, key: identity.key), as: .followUp, channel: channel, publicConfirmed: publicConfirmed)
        } else {
            try outbox.add(.followUp, text, channel: channel, publicConfirmed: publicConfirmed)
        }
        try refresh()
        pump()
    }

    /// Tells the group you checked a report, or takes that back. Only when the person asks: a review alone sends nothing.
    func share(_ report: Report, checked: Bool) throws {
        guard let identity, let outbox, let channel = channels.first(where: { $0.title == report.channel }) else { throw NoChannel() }
        try outbox.share(report, checked: checked, key: identity.key, channel: channel)
        try refresh()
        pump()
    }

    // MARK: Group roles

    /// The roles that count, by channel name. A name two channels share has none.
    private(set) var groupRoles: [String: GroupRoles] = [:]
    /// Who the owner chose for the current channel, even if that key has been revoked since.
    private(set) var organizer: Data?
    /// What the owner told the current channel, when they organize it.
    private(set) var givenRoles: [Data: GivenRole] = [:]
    var isOrganizer: Bool { organizer != nil && organizer == identity?.key.publicKey.rawRepresentation }

    func chooseOrganizer(_ key: Data?) {
        guard let tag = channel?.tag else { return }
        perform("The organizer couldn't be saved") { try store?.setOrganizer(key, of: tag) }
    }

    /// Tells the group what a member does. Only when the person asks.
    func give(_ rights: MemberRole.Rights, to member: Data) throws {
        guard let identity, let outbox, let channel else { throw NoChannel() }
        try outbox.give(rights, to: member, key: identity.key, channel: channel)
        try refresh()
        pump()
    }

    func roleLabel(of report: Report) -> String? {
        report.category == .sos ? nil : groupRoles[report.channel]?.label(for: report.signerKey, .reports)
    }
    func roleLabel(of entry: FollowUp.Entry) -> String? { groupRoles[entry.channel]?.label(for: entry.signerKey, .followUps) }
    func chosenCheckers(of report: Report) -> String? { groupRoles[report.channel]?.chosen(among: report.checks.others) }

    private func loadRoles(_ store: Store) throws {
        let tags = Dictionary(grouping: channels.filter(\.isPrivate), by: \.title).compactMapValues { $0.count == 1 ? $0[0].tag : nil }
        groupRoles = try tags.compactMapValues { try store.groupRoles(of: $0) }
        organizer = try channel?.tag.flatMap { try store.organizer(of: $0) }
        givenRoles = if let tag = channel?.tag, let organizer, isOrganizer { try store.givenRoles(by: organizer, channel: tag) } else { [:] }
    }

    func hasChannel(of report: Report) -> Bool { channels.contains { $0.title == report.channel } }

    // MARK: Radio coverage

    private(set) var coverage: [CoverageCell] = []
    var showingCoverage = UserDefaults.standard.bool(forKey: "showCoverage") {
        didSet { UserDefaults.standard.set(showingCoverage, forKey: "showCoverage") }
    }
    /// Off until someone turns it on.
    var recordingCoverage = UserDefaults.standard.bool(forKey: "recordCoverage") {
        didSet {
            UserDefaults.standard.set(recordingCoverage, forKey: "recordCoverage")
            followLocation(onScreen: true)
        }
    }
    private let whereabouts = LocationProvider()
    @ObservationIgnored private var readySince: Date?

    /// Follows the phone's position only while recording and on screen.
    func followLocation(onScreen: Bool) {
        if recordingCoverage, onScreen { whereabouts.start() } else { whereabouts.stop() }
    }

    var coverageProblem: String? {
        if radio === network { return "Your radio is connected by Wi-Fi, so nothing is being recorded." }
        guard case .connected = link else { return "Connect a radio to start." }
        switch whereabouts.authorization {
        case .denied, .restricted: return "Location access is off for this app. Turn it on in Settings."
        default: break
        }
        if whereabouts.isApproximate { return "Precise Location is off for this app. Turn it on in Settings." }
        return whereabouts.last == nil ? "Finding your position…" : nil
    }

    private func noteCoverage(_ packet: MeshPacket) throws {
        guard recordingCoverage, radio !== network, let store else { return }
        let now = Date()
        whereabouts.refreshIfAgeing(at: now)
        guard let place = whereabouts.here(at: now),
              let heard = CoverageCell.Heard(packet, myNode: myNode, connectedFor: readySince.map(now.timeIntervalSince) ?? 0, now: now) else { return }
        let new = CoverageCell(place), known = coverage.firstIndex { $0.row == new.row && $0.column == new.column }
        var cell = known.map { coverage[$0] } ?? new
        cell.add(heard, on: CoverageCell.day(now))
        try store.save(cell)
        if let known { coverage[known] = cell } else { coverage.append(cell) }
    }

    func deleteCoverage() {
        perform("It couldn't be deleted") {
            try store?.deleteCoverage()
            coverage = []
            showingCoverage = false
        }
    }

    #if DEBUG
    /// Something to look at in the simulator, which never hears a radio.
    func addDemoCoverage() {
        for i in 0..<40 {
            var cell = CoverageCell(Coordinate(latitude: 41.5700 + Double(i % 8) * CoverageCell.height, longitude: -93.6500 + Double(i / 8 + i % 3) * CoverageCell.width))
            cell.add(.init(direct: i % 5 != 4, signal: 4 - Double(i % 8) * 3), on: "2026-12-25")
            try? store?.save(cell)
        }
        coverage = (try? store?.coverage()) ?? []
    }
    #endif

    // MARK: Bitcoin

    /// Queues a signed transaction, or only some of its parts, on the current channel.
    func send(_ transaction: BitcoinTransaction, network: BitcoinNetwork, parts: Set<Int>? = nil, channel name: String? = nil) throws {
        guard let outbox, let channel = name == nil ? channel : channels.first(where: { $0.title == name }) else { throw NoChannel() }
        try outbox.add(transaction, network: network, parts: parts, channel: channel)
        try refresh()
        pump()
    }

    /// The parts of one this phone sent, as they stand in the queue.
    func parts(of relay: Relay) -> [Int: Outgoing] {
        guard relay.from == nil else { return [:] }
        return outgoing.reduce(into: [:]) { result, item in
            guard item.kind == .relay, item.channel == relay.channel, let frame = item.data.flatMap(RelayFrame.init),
                  frame.transfer == relay.transfer, frame.network == relay.network else { return }
            result[frame.part] = item
        }
    }

    func delete(_ relay: Relay) {
        perform("It couldn't be removed") { try store?.delete(relay) }
    }

    // MARK: Reports files

    /// A file someone gave this phone, waiting for the person to look at it.
    var openedReports: OpenedReports?

    var channelsWithReports: [String] {
        _ = reports // ask again when the reports change
        return (try? store?.channelsWithReports()) ?? []
    }

    /// Writes what this phone can hand on. Nil when there's nothing.
    func makeReportsFile(channel: String, hours: Int, now: Date = Date()) throws -> (url: URL, count: Int)? {
        let messages = try store?.shareable(channel: channel, since: now.addingTimeInterval(-Double(hours) * 3600)) ?? []
        guard !messages.isEmpty else { return nil }
        let folder = URL.temporaryDirectory.appending(path: "share")
        try? FileManager.default.removeItem(at: folder) // the last one has been handed over, or wasn't wanted
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "Reports \(now.formatted(.iso8601.year().month().day())).\(ReportsFile.fileExtension)")
        try ReportsFile(channel: channel, made: now, messages: messages).encoded().write(to: url, options: .completeFileProtection)
        return (url, messages.count)
    }

    /// Reads a file and shows it. Returns what's wrong, if anything is.
    @discardableResult
    func open(_ url: URL) -> String? {
        if url.pathExtension.lowercased() == "diamap" {
            addMap(url)
            return nil
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            // iOS leaves a copy of an AirDropped file here. It holds locations, so it goes once it's read.
            if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            if url.pathExtension.lowercased() == SharedLayer.fileExtension {
                let signed = try SharedLayer.open(try handle.read(upToCount: SharedLayer.maxBytes + 1) ?? Data())
                openedLayer = OpenedLayer(signed: signed, news: try store?.news(signed) ?? .new)
                return nil
            }
            openedReports = OpenedReports(file: try ReportsFile(try handle.read(upToCount: ReportsFile.maxBytes + 1) ?? Data()))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func add(_ file: ReportsFile, channel: String) throws -> ReportsFile.Outcome {
        guard let inbox else { return .init() }
        let outcome = try inbox.add(file, channel: channel)
        try refresh()
        return outcome
    }

    // MARK: Shared layers

    /// Never a name the file claims: only this phone's own contacts.
    func maker(of publicKey: Data) -> String {
        if isMyKey(publicKey) { return "Signed with your key" }
        guard let contact = contacts.first(where: { $0.publicKey == publicKey }) else {
            return "From someone not in your contacts, key \(DIA1.readable(publicKey.prefix(8)))"
        }
        return contact.revoked ? "Signed with a key you revoked, \(contact.callsign)" : "From \(contact.callsign)"
    }

    /// What the owner could pick from.
    var marks: [Sync.Mark] {
        _ = (notes, lines) // ask again when they change
        return (try? store?.marks()) ?? []
    }

    func add(_ signed: SharedLayer.Signed) throws {
        try store?.add(signed)
        try refresh()
    }
    func hide(_ layer: HeldLayer, _ hidden: Bool) { perform("The layer couldn't be changed") { try store?.hide(layer.id, hidden) } }
    func remove(_ layer: HeldLayer) { perform("The layer couldn't be removed") { try store?.remove(layer.id) } }
    func forget(_ layer: MyLayer) { perform("The layer couldn't be removed") { try store?.forgetMyLayer(layer.id) } }

    /// Writes the file to hand over. Nil without a signing key.
    func makeLayer(_ id: String?, name: String, picks: [String]) throws -> (id: String, url: URL)? {
        guard let identity, let store else { return nil }
        let made = try store.makeLayer(id, name: name, picks: picks, key: identity.key)
        try refresh()
        let folder = URL.temporaryDirectory.appending(path: "layer")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = name.filter { $0.isLetter || $0.isNumber || " _-".contains($0) }.trimmingCharacters(in: .whitespaces)
        let url = folder.appending(path: "\(safe.isEmpty ? "Layer" : safe).\(SharedLayer.fileExtension)")
        try made.file.write(to: url, options: .completeFileProtection)
        return (made.id, url)
    }

    // MARK: Identity and contacts

    private func loadIdentity() {
        do {
            identity = try Identity.load()
            identityUnreadable = false
            if let store { try KeySwitch.finish(now: identity?.key.publicKey.rawRepresentation, store: store) }
            if let identity { try store?.rememberMyKey(identity.key.publicKey.rawRepresentation) }
        } catch {
            identityUnreadable = true
        }
    }

    func isMyKey(_ publicKey: Data) -> Bool { (try? store?.myKeys().contains(publicKey)) == true }

    /// The signature queued to follow a report.
    func signature(of item: Outgoing) -> Outgoing? { outgoing.first { $0.parent == item.id } }
    func signature(of report: Report) -> Outgoing? {
        outgoing.first { ($0.kind == .report || $0.kind == .followUp) && $0.packet == report.packet && $0.from == report.from }.flatMap(signature(of:))
    }

    /// Leaves a sent report unsigned.
    func skipSignature(of item: Outgoing) {
        perform("It couldn't be removed") { try store?.removeCompanions(of: item.id) }
    }

    var contactCode: String? {
        identity.flatMap { try? DIA1.card($0.key, callsign: $0.callsign) }
    }

    /// Makes this phone's key, replacing any old one.
    func createIdentity(callsign: String) throws {
        guard !identityUnreadable else { return }
        try switchIdentity { try Identity.create(callsign: callsign) }
    }

    /// An encrypted copy of this phone's key. It takes a moment on purpose, to slow down guessing.
    func backUpIdentity(passphrase: String) async throws -> Data {
        guard let identity else { throw IdentityBackup.Failure.cannotMake }
        let contents = IdentityBackup.Contents(key: identity.key, callsign: identity.callsign)
        return try await Task.detached { try IdentityBackup.seal(contents, passphrase: passphrase) }.value
    }

    /// Uses the key from a backup, replacing any other. A revoked key can't come back.
    func restoreIdentity(_ contents: IdentityBackup.Contents) throws {
        let publicKey = contents.key.publicKey.rawRepresentation
        guard !identityUnreadable, !isRevoked(publicKey), !isCurrentKey(publicKey) else { return }
        try switchIdentity { try Identity.save(Identity(key: contents.key, callsign: contents.callsign)) }
    }

    func isCurrentKey(_ publicKey: Data) -> Bool { identity?.key.publicKey.rawRepresentation == publicKey }
    func isRevoked(_ publicKey: Data) -> Bool { contacts.contains { $0.publicKey == publicKey && $0.revoked } }

    private func switchIdentity(_ make: () throws -> Identity) throws {
        if let identity { KeySwitch.begin(from: identity.key.publicKey.rawRepresentation, callsign: identity.callsign) }
        identity = try make()
        if let identity, let store {
            let key = identity.key.publicKey.rawRepresentation
            try KeySwitch.finish(now: key, store: store)
            try store.rememberMyKey(key)
        }
        try refresh()
    }

    func add(_ contact: DIA1.Contact) {
        perform("The contact couldn't be saved") { try store?.add(contact) }
    }

    func revoke(_ contact: ContactEntry) {
        perform("The contact couldn't be changed") { try store?.revoke(contact.publicKey) }
    }

    func sendChat(_ message: String, at place: Coordinate? = nil, publicConfirmed: Bool = false) throws {
        try queue(.chat, try Compose.checkedChat(message, at: place), publicConfirmed: publicConfirmed)
    }

    /// Channels where chat messages carry your position until you turn it off.
    private(set) var locatedChannels = Set(UserDefaults.standard.stringArray(forKey: "locatedChannels") ?? [])
    func setAlwaysLocated(_ on: Bool, channel: String) {
        if on { locatedChannels.insert(channel) } else { locatedChannels.remove(channel) }
        UserDefaults.standard.set(Array(locatedChannels), forKey: "locatedChannels")
    }

    struct NoChannel: Error {}

    private func queue(_ kind: OutgoingKind, _ text: String, publicConfirmed: Bool) throws {
        guard let channel, let outbox else { throw NoChannel() }
        try outbox.add(kind, text, channel: channel, publicConfirmed: publicConfirmed)
        try refresh()
        pump()
    }

    func retry(_ item: Outgoing, publicConfirmed: Bool = false) throws {
        try outbox?.retry(item.id, channels: channels, publicConfirmed: publicConfirmed)
        try refresh()
        pump()
    }

    func remove(_ item: Outgoing) {
        perform("It couldn't be removed") { try store?.remove(item) }
    }

    func dismiss(_ item: Outgoing) {
        perform("It couldn't be removed") { try outbox?.dismiss(item.id) }
    }

    func holdReason(_ item: Outgoing) -> String? {
        if item.isStale(at: Date()) { return "More than 15 minutes old" }
        guard isConnected else { return "No radio connected" }
        if isRadioBusy { return "The radio is busy" }
        return Outbox.hold(item, channels: channels, now: Date()) ?? (try? outbox?.pace(now: Date())) ?? nil
    }

    /// Hands the next message to the radio, or sets a timer for when the sending limit allows it.
    private func pump() {
        wake?.invalidate()
        wake = nil
        guard inFlight == nil, isConnected, let myNode, let outbox else { return }
        if let left = busy.remaining() {
            wake = Timer.scheduledTimer(withTimeInterval: left + 0.1, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.pump() }
            }
            return
        }
        perform("A message couldn't be sent") {
            let now = Date()
            guard let next = try outbox.next(channels: channels, now: now) else { return }
            let allowed = try outbox.allowedAt(now: now)
            guard allowed <= now else {
                wake = Timer.scheduledTimer(withTimeInterval: allowed.timeIntervalSince(now) + 0.1, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.pump() }
                }
                return
            }
            try outbox.begin(next.item, from: myNode, now: now)
            let packet = next.item.packet
            inFlight = packet
            let item = next.item
            let message = ToRadio.message(item.data ?? Data(item.text.utf8), port: item.data == nil ? MeshPacket.Port.text : DIA1.port,
                                          channel: next.channel.index, id: packet, hopLimit: hopLimit)
            radio.send(message) { [weak self] result in
                MainActor.assumeIsolated { self?.handedOver(packet, result) }
            }
        }
    }

    private func handedOver(_ packet: UInt32, _ result: SendResult) {
        guard inFlight == packet else { return }
        inFlight = nil
        let state: OutgoingState = switch result {
        case .sent: .sent
        case .notSent: .waiting
        case .uncertain: .uncertain
        case .failed: .failed
        }
        perform("A message's status couldn't be saved") {
            if let item = try outbox?.finish(packet: packet, state) { try keep(item) }
        }
        pump() // the sending limit sets when the next one, or this one again, can go
    }

    private func abandonHandover() {
        if let inFlight { handedOver(inFlight, .uncertain) }
    }

    private func linkChanged(_ state: LinkState) {
        link = state
        if !isConnected { abandonHandover() }
    }

    /// Puts a sent report on this phone's own map. The radio doesn't play our messages back to us.
    private func keep(_ item: Outgoing) throws {
        guard let from = item.from else { return }
        if item.kind == .companion { try inbox?.keepSignature(item, from: from) }
        guard item.kind == .report || item.kind == .followUp, item.state == .sent || item.state == .uncertain else { return }
        try inbox?.keep(item, from: from)
    }

    func receive(_ data: Data) {
        // A message we can't read is skipped: one bad packet must not stop the ones after it.
        guard let message = try? FromRadio(data), let inbox else { return }
        do {
            switch message {
            case .packet(let packet):
                antennas.hear(packet)
                try noteCoverage(packet)
                let changed = try inbox.receive(packet, channel: listening.channel(at: packet.channel, among: channels))
                if changed || packet.text != nil { try refresh() }
            case .node(let node):
                antennas.hear(node)
                try inbox.receive(node)
            case .channel(let channel): if channel.isEnabled { incoming.append(channel) }
            case .configComplete:
                chooseChannel()
                try refresh()
                radio.configured()
                readySince = Date()
                pump()
            case .myNode(let number):
                myNode = number
                antennas.attach(number)
                incoming = []
                hopLimit = ToRadio.defaultHopLimit
                busy.clear()
            case .hopLimit(let limit): hopLimit = limit
            case .queueStatus(let status):
                busy.note(status)
                defer { pump() }
                if let item = try outbox?.answered(status) {
                    try keep(item)
                    try refresh()
                }
            case .rebooted, .other: break
            }
        } catch is ProtoReader.Failure {
            return
        } catch {
            problem = "A message couldn't be saved. (\(error))"
        }
    }

    /// The channel picked last time, else the first private one, else the primary channel.
    private func chooseChannel() {
        channels = incoming
        channel = Self.preferred(channels)
        UserDefaults.standard.set(try? JSONEncoder().encode(channels), forKey: Self.channelsKey)
    }

    private static func preferred(_ channels: [RadioChannel]) -> RadioChannel? {
        let saved = UserDefaults.standard.string(forKey: channelKey)
        return channels.first { $0.title == saved } ?? channels.first { $0.isPrivate } ?? channels.first { $0.isPrimary }
    }

    private func refresh() throws {
        guard let store else { return }
        reports = try store.reports().map { $0.named(by: customCategories) }
        outgoing = try store.outgoing()
        now = Date()
        apart = try store.apart()
        suggest()
        contacts = try store.contacts()
        try loadRoles(store)
        notes = try store.notes()
        relays = try store.relays()
        partialRelays = try store.partialRelays()
        lines = try store.lines()
        layers = try store.layers()
        myLayers = try store.myLayers()
        lastSynced = try store.lastSynced()
        let attached = Set(reports.flatMap(\.followUps).flatMap { [$0.key] + $0.repeats })
        chat = try channel.map { try store.chat(channel: $0.title) }?.filter {
            !attached.contains(ReportKey(from: $0.from, packet: $0.packet))
        } ?? []
        if let id = selected?.id { selected = reports.first { $0.id == id } }
    }

    /// Runs something that writes to the database, shows the result, and says so if it failed.
    private func perform(_ failure: String, _ work: () throws -> Void) {
        do {
            try work()
            try refresh()
        } catch {
            problem = "\(failure). (\(error))"
        }
    }
}
