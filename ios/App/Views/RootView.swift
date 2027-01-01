import SwiftUI

struct RootView: View {
    enum Tab { case map, reports, chat, radio }
    @Environment(AppModel.self) private var model
    @State private var tab = Tab.map
    @State private var openProblem: String?

    var body: some View {
        @Bindable var model = model
        TabView(selection: $tab) {
            MapScreen(openRadio: { tab = .radio })
                .tabItem { Label("Map", systemImage: "map") }.tag(Tab.map)
            ReportsScreen(showOnMap: { model.selected = $0; tab = .map })
                .tabItem { Label("Reports", systemImage: "list.bullet") }.tag(Tab.reports)
                .badge(model.reviewCount)
            ChatScreen()
                .tabItem { Label("Chat", systemImage: "bubble.left.and.bubble.right") }.tag(Tab.chat)
            RadioScreen(showMap: { tab = .map })
                .tabItem { Label("Radio", systemImage: "antenna.radiowaves.left.and.right") }.tag(Tab.radio)
        }
        // Someone AirDropped a reports file, or it was opened from Files.
        .onOpenURL { url in openProblem = model.open(url) }
        .alert(model.replacedMap == nil ? "Map added" : "Map replaced", isPresented: Binding(get: { model.addedMap != nil }, set: { if !$0 { model.addedMap = nil } }), presenting: model.addedMap) { map in
            Button("Show it") {
                model.mapFocus = MapFocus(place: map.middle, zoom: 11.5)
                tab = .map
            }
            if model.homeMap != map.id {
                Button("Make it home") {
                    model.homeMap = map.id
                    model.mapFocus = MapFocus(place: map.middle, zoom: 11.5)
                    tab = .map
                }
            }
            Button("OK", role: .cancel) {}
        } message: { map in
            if let old = model.replacedMap {
                Text(old.date == map.date ? "You already had \(map.name), from the same date."
                     : "\(map.name) now uses map data from \(map.day ?? "an unknown date"). Your earlier copy was from \(old.day ?? "an unknown date").")
            } else {
                Text("\(map.name) is on your map. Home is still \(model.homeName). If you live here, make this home, so street corners mean this town.")
            }
        }
        // Opened from outside the Maps screen, a problem would otherwise go unseen.
        .alert("That map couldn't be added", isPresented: Binding(get: { model.mapProblem != nil }, set: { if !$0 { model.mapProblem = nil } })) {
        } message: {
            Text(model.mapProblem ?? "")
        }
        .sheet(item: $model.openedReports) { ImportScreen(opened: $0) }
        .sheet(item: $model.openedLayer) { opened in
            OpenedLayerScreen(opened: opened) { focus in
                model.mapFocus = focus
                tab = .map
            }
        }
        .alert("That file couldn't be opened", isPresented: Binding(get: { openProblem != nil }, set: { if !$0 { openProblem = nil } })) {
        } message: {
            Text(openProblem ?? "")
        }
        // Old reports leave the map while the app is open, too. This survives the view being redrawn.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                model.tick()
            }
        }
        .onAppear {
            model.tick()
            #if DEBUG
            switch UserDefaults.standard.string(forKey: "tab") {
            case "reports": tab = .reports
            case "chat": tab = .chat
            case "radio": tab = .radio
            default: break
            }
            #endif
        }
    }
}

struct MapScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    var openRadio: () -> Void
    @State private var composing = false
    @State private var filtering = false
    @State private var finding = false
    /// What to do once an unfinished drawing is discarded; nil when not asking.
    @State private var afterDiscarding: (() -> Void)?

    var body: some View {
        @Bindable var model = model
        OfflineMap(reports: model.pins, selected: $model.selected, notes: model.notes, openNote: { model.editingNote = $0 },
                   openStack: { model.stack = $0 }, moved: { model.mapMoved(to: $0, zoom: $1) },
                   lines: model.lines, layers: model.layers.filter { !$0.isHidden }, openLayer: { model.shownLayer = $0 },
                   measuring: model.liveDrawing ?? model.measuring, shape: model.drawingShape,
                   preview: { model.liveDrawing = $0 }, measured: { model.measuring = $0 },
                   places: model.places.places.filter { model.shownPlaces.contains($0.kind) },
                   openPlace: { model.openPlace = $0 },
                   // Where they are now says nothing about an earlier moment.
                   antennas: model.showingAntennas && model.measuring == nil && model.lookingBack == nil ? model.antennas.all : [],
                   myAntenna: model.antennas.mine, ringed: model.antennas.all.first { $0.id == model.ringedAntenna },
                   openAntennas: { model.openAntennas = $0.map(\.id); model.ringedAntenna = $0.count == 1 ? $0[0].id : nil }, 
                   known: model.showingKnownAntennas && model.measuring == nil && model.lookingBack == nil ? model.knownAntennas : [],
                   openKnown: { model.openKnown = $0 }, focus: model.mapFocus,
                   coverage: model.showingCoverage ? model.coverage : [], maps: model.maps,
                   alerts: model.lookingBack == nil ? AlertOutline.outlines(model.weatherAlerts.map(\.alert)) : [])
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    Button(action: openRadio) { LinkLabel(state: model.link).font(.subheadline.weight(.medium)) }
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2) // leave room for the map
                        .buttonStyle(.plain)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                    if model.lookingBack == nil, !model.weatherAlerts.isEmpty {
                        // Beside the buttons on the right.
                        WeatherBanner().frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12).padding(.trailing, 70)
                    }
                }
                .padding(.top, 8)
            }
            .overlay(alignment: .topTrailing) {
                // In one stack, so they can't overlap when the text is large.
                VStack(spacing: 10) {
                    mapButton(model.filter.isOn ? "Filters are on" : "Filters",
                              model.filter.isOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") { filtering = true }
                    mapButton("Places and antennas", model.shownPlaces.isEmpty ? "building.2" : "building.2.fill") { finding = true }
                    mapButton(model.measuring == nil ? "Measure" : "Stop measuring", model.measuring == nil ? "ruler" : "ruler.fill") {
                        model.lookingBack = nil
                        if model.measuring == nil { model.measuring = Drawing() } else { stopMeasuring() }
                    }
                    mapButton(model.lookingBack == nil ? "Look back" : "Stop looking back",
                              model.lookingBack == nil ? "clock.arrow.circlepath" : "clock.fill") {
                        if model.lookingBack == nil { stopMeasuring { model.lookBack() } } else { model.lookingBack = nil }
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.top, 58).padding(.trailing, 12)
            }
            .overlay(alignment: .bottom) {
                if model.noDetailedMap, model.measuring == nil, model.lookingBack == nil {
                    VStack(spacing: 2) {
                        Text("No detailed map here yet").font(.subheadline.weight(.medium))
                        Link("Make one in your browser", destination: MapsScreen.maker).font(.subheadline).frame(minHeight: 36)
                    }
                    .padding(.horizontal, 16).padding(.top, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 90)
                }
            }
            .overlay(alignment: .bottom) { if model.measuring != nil { MeasureBar(done: { stopMeasuring() }) } }
            .alert("Discard this drawing?", isPresented: Binding(get: { afterDiscarding != nil }, set: { if !$0 { afterDiscarding = nil } }),
                   presenting: afterDiscarding) { next in
                Button("Discard", role: .destructive) { model.measuring = nil; next() }
                Button("Keep drawing", role: .cancel) {}
            } message: { _ in
                Text("It hasn't been saved.")
            }
            .overlay(alignment: .bottom) { if model.lookingBack != nil { LookBackBar() } }
            // Coming back to an old map without noticing would be worse than starting over.
            .onDisappear { model.lookingBack = nil }
            .onChange(of: phase) { if phase == .background { model.lookingBack = nil } }
            .sheet(isPresented: $filtering) { FilterScreen() }
            .sheet(isPresented: $finding) { UsefulPlacesScreen() }
            .sheet(item: $model.openPlace) { place in
                NavigationStack {
                    UsefulPlaceDetail(place: place) { model.openPlace = nil }
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.openPlace = nil } } }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: Binding(get: { !model.openAntennas.isEmpty }, set: { if !$0 { model.openAntennas = [] } })) {
                AntennasHereScreen(ids: model.openAntennas).presentationDetents([.medium, .large])
            }
            .sheet(isPresented: Binding(get: { !model.openKnown.isEmpty }, set: { if !$0 { model.openKnown = [] } })) {
                KnownHereScreen(here: model.openKnown).presentationDetents([.medium, .large])
            }
            .sheet(isPresented: Binding(get: { model.shownLayer != nil }, set: { if !$0 { model.shownLayer = nil } })) {
                NavigationStack {
                    if let id = model.shownLayer {
                        LayerDetail(id: id) { model.shownLayer = nil }
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.shownLayer = nil } } }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $model.editingNote) { NoteEditor(note: $0).presentationDetents([.medium]) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    if model.showingCoverage, !model.coverage.isEmpty, model.measuring == nil, model.lookingBack == nil {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("My radio heard others here").bold()
                            CoverageLegend()
                            Button("Hide") { model.showingCoverage = false }.frame(minHeight: 30)
                        }
                        .font(.caption).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .padding(8).frame(maxWidth: 190, alignment: .leading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(.leading, 6)
                    }
                    MapCredit()
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.measuring == nil, model.lookingBack == nil {
                Button("Report", systemImage: "plus") { composing = true }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.trailing, 12).padding(.bottom, 28)
                }
            }
            .sheet(isPresented: $composing) { ComposeReport() }
            .sheet(isPresented: Binding(get: { !model.stack.isEmpty }, set: { if !$0 { model.stack = [] } })) {
                StackScreen(reports: model.stack).presentationDetents([.medium, .large])
            }
            .sheet(item: $model.selected) { ReportDetail(report: $0).presentationDetents([.medium, .large]) }
    }

    /// Asks first if there's a drawing to lose. One line between two points is quick to redo.
    private func stopMeasuring(then next: @escaping () -> Void = {}) {
        if let drawing = model.measuring, drawing.points.count > 2 { afterDiscarding = next } else { model.measuring = nil; next() }
    }

    private func mapButton(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3).frame(minWidth: 30, minHeight: 30).padding(4).background(.regularMaterial, in: Circle())
        }
        .accessibilityLabel(label)
    }
}

struct MeasureBar: View {
    @Environment(AppModel.self) private var model
    var done: () -> Void
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        let points = (model.liveDrawing ?? model.measuring)?.points ?? []
        let isArea = MapLine.isArea(points)
        let radius = Drawing.radius(points)
        VStack(spacing: 8) {
            VStack(spacing: 2) {
                Text(points.count < 2 ? hint(points) : radius.map { MapLine.length(meters: $0) + " radius" } ?? (isArea ? MapLine.area(points) : MapLine.length(points)))
                    .font(.headline).multilineTextAlignment(.center)
                if isArea {
                    Text([radius == nil ? "\(MapLine.length(points)) around" : MapLine.area(points), model.reportsInside(points)].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            if model.measuring?.isArea == false {
                @Bindable var model = model
                Picker("Draw with", selection: $model.drawingShape) {
                    // A circle is a drawing of its own.
                    ForEach(Drawing.Shape.allCases.filter { $0 != .circle || model.measuring?.steps.isEmpty != false || model.measuring?.points.count == 1 }) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            ViewThatFits(in: .horizontal) {
                HStack { drawing(points); keeping(points) }
                VStack {
                    HStack { drawing(points) }
                    HStack { keeping(points) }
                }
            }
            .buttonStyle(.bordered)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.bottom, 30)
        .alert(isArea ? "Name this area" : "Name this line", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                model.save(MapLine(name: trimmed.isEmpty ? (isArea ? "Area" : "Line") : trimmed, points: points))
                model.measuring = nil
                name = ""
            }
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            Text("It's private. It's never sent by radio, and only goes to your own desktop if you sync.")
        }
    }

    private func hint(_ points: [Coordinate]) -> String {
        switch model.drawingShape {
        case .points: "Tap the map to measure"
        case .freehand: "Draw with one finger. Two move the map."
        case .circle: points.isEmpty ? "Drag from the center out" : "Tap its edge"
        }
    }

    @ViewBuilder private func drawing(_ points: [Coordinate]) -> some View {
        Button("Undo") { model.measuring?.undo() }.disabled(points.isEmpty).fixedSize()
        Button("Close shape") { model.measuring?.close() }
            .disabled(points.count < 3 || MapLine.isArea(points)).fixedSize()
    }

    @ViewBuilder private func keeping(_ points: [Coordinate]) -> some View {
        Button("Save") { naming = true }.disabled(points.count < 2).fixedSize()
        Button("Done", action: done).fixedSize()
    }
}

/// Moves the map to an earlier moment, or plays it forward.
struct LookBackBar: View {
    @Environment(AppModel.self) private var model
    @State private var playing = false
    /// How long it takes to play the whole span.
    private static let seconds = 15.0

    var body: some View {
        if let back = model.lookingBack {
            VStack(spacing: 8) {
                VStack(spacing: 2) {
                    Text(back.moment, format: .dateTime.weekday().month().day().hour().minute()).font(.headline).monospacedDigit()
                    Text(model.laterCount == 0 ? "Everything heard so far"
                         : model.laterCount == 1 ? "1 later report isn't shown" : "\(model.laterCount) later reports aren't shown")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Slider(value: Binding(get: { back.moment.timeIntervalSince(back.start) },
                                      set: { playing = false; model.lookingBack?.moment = back.start.addingTimeInterval($0) }),
                       in: 0...back.end.timeIntervalSince(back.start))
                    .accessibilityLabel("Moment on the map")
                    .accessibilityValue(back.moment.formatted(date: .abbreviated, time: .shortened))
                // Large text gets two rows, so no label is squeezed.
                ViewThatFits(in: .horizontal) {
                    HStack { playButton(back); spanPicker(back); doneButton }
                    VStack {
                        HStack { playButton(back); doneButton }
                        spanPicker(back)
                    }
                }
                .buttonStyle(.bordered)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 12).padding(.bottom, 30)
            .task(id: playing) {
                while playing, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, let now = model.lookingBack else { return }
                    model.lookingBack?.step(0.1 / Self.seconds)
                    if now.moment >= now.end { playing = false }
                }
            }
        }
    }

    private func playButton(_ back: LookBack) -> some View {
        Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
            if !playing, back.moment >= back.end { model.lookingBack?.moment = back.start }
            playing.toggle()
        }
        .fixedSize()
    }

    private func spanPicker(_ back: LookBack) -> some View {
        Picker("How far back", selection: Binding(get: { back.hours }, set: { model.lookingBack?.hours = $0 })) {
            ForEach(LookBack.choices, id: \.self) { Text(Lifetimes.label($0)).tag($0) }
        }
        .fixedSize()
    }

    private var doneButton: some View { Button("Done") { model.lookingBack = nil }.fixedSize() }
}

struct MapCredit: View {
    var body: some View {
        Text("© OpenStreetMap contributors").font(.caption2).dynamicTypeSize(...DynamicTypeSize.accessibility1).foregroundStyle(.black.opacity(0.75))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
            .padding(6)
    }
}

struct LinkLabel: View {
    var state: LinkState

    var body: some View {
        switch state {
        case .off: Label("Radio not connected", systemImage: "exclamationmark.circle.fill")
        case .idle: Label("Connect a radio", systemImage: "antenna.radiowaves.left.and.right.slash")
        case .connecting(let name): Label("Connecting to \(name)", systemImage: "ellipsis.circle")
        case .reconnecting(let name): Label("Looking for \(name)", systemImage: "arrow.clockwise.circle")
        case .loading(let name): Label("Loading from \(name)", systemImage: "arrow.down.circle")
        case .connected(let name): Label(name, systemImage: "checkmark.circle.fill")
        }
    }
}

struct ReportsScreen: View {
    @Environment(AppModel.self) private var model
    var showOnMap: (Report) -> Void
    @State private var opened: Report?
    @State private var composing = false
    @State private var filtering = false
    @State private var editing: MapNote?
    @State private var query = ""

    /// Ours that aren't on the list below yet, or need something from the person.
    private var unsent: [Outgoing] {
        model.outgoing.filter { item in
            guard item.kind == .report || item.kind == .followUp, item.state != .dismissed else { return false }
            return item.state != .sent || model.signature(of: item).map { $0.state != .sent } == true
        }
    }

    /// The newest report of each group, and every report without one.
    private var leads: [Report] {
        var seen: Set<Int64> = []
        return onMap.filter { report in report.incident.map { seen.insert($0).inserted } ?? true }
    }

    private func grouped(under lead: Report) -> [Report] {
        guard let incident = lead.incident else { return [] }
        return onMap.filter { $0.incident == incident && $0.id != lead.id }
    }

    private func mapRow(_ report: Report) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Button { showOnMap(report) } label: { ReportRow(report: report) }
                if model.suggestions[report.id] != nil {
                    Button("May be the same as another report", systemImage: "square.stack") { opened = report }
                        .font(.caption).foregroundStyle(.tint)
                }
            }
            Button("Details", systemImage: "info.circle") { opened = report }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }

    private var history: [Report] { model.expired + model.filteredOut }
    private var toReview: [Report] { model.toReview.filter { $0.matches(query) } }
    private var onMap: [Report] { model.onMap.filter { $0.matches(query) } }
    private var alerts: [Report] { model.alertReports.filter { $0.matches(query) } }

    var body: some View {
        NavigationStack {
            List {
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if !unsent.isEmpty {
                    Section {
                        ForEach(unsent) { OutgoingRow(item: $0) }
                    } header: {
                        Text("Sending")
                    }
                }
                if !alerts.isEmpty {
                    Section("Weather alerts") {
                        ForEach(alerts) { report in
                            Button { opened = report } label: { ReportRow(report: report) }
                        }
                    }
                }
                if !toReview.isEmpty {
                    Section("Needs a location") {
                        ForEach(toReview) { report in
                            Button { opened = report } label: { ReportRow(report: report) }
                        }
                    }
                }
                if !query.isEmpty, toReview.isEmpty, onMap.isEmpty, alerts.isEmpty {
                    Text("Nothing on the map or waiting matches. History and Archive aren't searched.").foregroundStyle(.secondary)
                }
                if !onMap.isEmpty {
                    Section("On the map") {
                        // Searching shows every match, so a group can't hide one.
                        ForEach(query.isEmpty ? leads : onMap) { report in
                            mapRow(report)
                            let others = query.isEmpty ? grouped(under: report) : []
                            if !others.isEmpty {
                                DisclosureGroup {
                                    ForEach(others) { mapRow($0) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(others.count) more grouped with this")
                                        Text(SourceCount([report] + others).label).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                    .font(.subheadline)
                            }
                        }
                    }
                }
                if !model.lines.isEmpty {
                    Section {
                        ForEach(model.lines) { line in
                            Label {
                                Text("\(line.name) · \(line.size)")
                                if line.isArea, let inside = model.reportsInside(line.points) {
                                    Text(inside).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: line.isArea ? "skew" : "point.topleft.down.to.point.bottomright.curvepath")
                            }
                        }
                        .onDelete { offsets in offsets.map { model.lines[$0] }.forEach(model.delete) }
                    } header: {
                        Text("Your lines and areas")
                    } footer: {
                        Text("Swipe to delete.")
                    }
                }
                if !model.notes.isEmpty {
                    Section("Your notes") {
                        ForEach(model.notes) { note in
                            Button { editing = note } label: { Label(note.text, systemImage: "note.text") }
                        }
                    }
                }
                if !history.isEmpty || !model.archived.isEmpty {
                    Section {
                        if !history.isEmpty {
                            NavigationLink("History (\(history.count) not on the map)") { HistoryScreen() }
                        }
                        if !model.archived.isEmpty {
                            NavigationLink("Archive (\(model.archived.count) declined)") { ArchiveScreen() }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .overlay {
                if model.reports.isEmpty, unsent.isEmpty, model.notes.isEmpty, model.lines.isEmpty, model.problem == nil {
                    ContentUnavailableView("No reports yet", systemImage: "tray",
                                           description: Text("Reports appear here when your radio hears one, such as “#FIRE 6th & University”."))
                }
            }
            .searchable(text: $query, prompt: "Search reports")
            .navigationTitle("Reports")
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button("New report", systemImage: "plus") { composing = true } }
                ToolbarItem(placement: .topBarLeading) {
                    Button(model.filter.isOn ? "Filters on" : "Filters",
                           systemImage: model.filter.isOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                        filtering = true
                    }
                }
            }
            .sheet(isPresented: $composing) { ComposeReport() }
            .sheet(isPresented: $filtering) { FilterScreen() }
            .sheet(item: $editing) { NoteEditor(note: $0).presentationDetents([.medium]) }
            .sheet(item: $opened) { ReportDetail(report: $0).presentationDetents([.medium, .large]) }
        }
    }
}

struct StackScreen: View {
    @Environment(\.dismiss) private var dismiss
    var reports: [Report]
    @State private var opened: Report?

    var body: some View {
        NavigationStack {
            List(reports) { report in
                Button { opened = report } label: { ReportRow(report: report) }
            }
            .buttonStyle(.plain)
            .navigationTitle("\(reports.count) reports here")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $opened) { ReportDetail(report: $0).presentationDetents([.medium, .large]) }
        }
    }
}

struct HistoryScreen: View {
    @Environment(AppModel.self) private var model
    @State private var opened: Report?

    var body: some View {
        List {
            if !model.expired.isEmpty { Section("Off the map") { rows(model.expired) } }
            if !model.filteredOut.isEmpty { Section("Left out by your filters") { rows(model.filteredOut) } }
        }
        .overlay {
            if model.expired.isEmpty, model.filteredOut.isEmpty { ContentUnavailableView("Nothing here", systemImage: "clock") }
        }
        .buttonStyle(.plain)
        .navigationTitle("History")
        .sheet(item: $opened) { ReportDetail(report: $0).presentationDetents([.medium, .large]) }
    }
}

extension HistoryScreen {
    private func rows(_ reports: [Report]) -> some View {
        ForEach(reports) { report in
            Button { opened = report } label: { ReportRow(report: report) }
        }
    }
}

struct ArchiveScreen: View {
    @Environment(AppModel.self) private var model
    @State private var opened: Report?

    var body: some View {
        List(model.archived) { report in
            Button { opened = report } label: { ReportRow(report: report) }
                .swipeActions { Button("Restore") { model.decide(report, nil) } }
        }
        .buttonStyle(.plain)
        .overlay {
            if model.archived.isEmpty { ContentUnavailableView("Nothing declined", systemImage: "archivebox") }
        }
        .navigationTitle("Archive")
        .sheet(item: $opened) { ReportDetail(report: $0).presentationDetents([.medium, .large]) }
    }
}

struct ReportRow: View {
    var report: Report
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let large = textSize.isAccessibilitySize
        let outer = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        let heading = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        outer {
            Image(systemName: report.symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(report.color, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                heading {
                    Text(report.title).font(.headline).fixedSize(horizontal: false, vertical: large)
                    if !large { Spacer() }
                    Text(report.observedAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                }
                Text(report.displayText).font(.subheadline)
                if let source = report.signerLabel {
                    Label(source, systemImage: "signature").font(.caption).foregroundStyle(.secondary)
                }
                if let signed = report.signedAt, report.observedAt.timeIntervalSince(signed) > Outbox.staleAfter {
                    Label("Signed \(signed.formatted(date: .abbreviated, time: .shortened)), well before it was heard",
                          systemImage: "clock.arrow.circlepath")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let latest = report.followUps.last {
                    Label("\(latest.followUp.word == .ended ? "Reported over" : "Update"): \(latest.followUp.details)",
                          systemImage: latest.followUp.word == .ended ? "flag.checkered" : "arrow.turn.down.right")
                        .font(.caption)
                }
                if model.showsChannels, !report.channel.isEmpty {
                    Label(report.channel, systemImage: "number").font(.caption).foregroundStyle(.secondary)
                }
                if let status = report.rowStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if let alert = report.weatherAlert {
                    Text(alert.end > model.now ? "In effect" : "Ended").font(.caption).foregroundStyle(.secondary)
                } else if report.coordinate == nil, case .needsReview(let why) = report.placement {
                    Text(why).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension Report {
    /// What a list row adds about your decision and your own sending.
    var rowStatus: String? {
        // Every row says where it came from and whether you've checked it.
        let from = signer != nil ? (fromFile ? "From a file" : nil) : sourceLabel
        let parts = [isMine ? "Yours · \(delivery?.label ?? "")" : nil, status, from].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct RadioScreen: View {
    var showMap: () -> Void
    @Environment(AppModel.self) private var model
    @State private var searching = false
    /// The search has gone on long enough that it's worth saying what to check.
    @State private var searchedAWhile = false
    @State private var searchingWiFi = false
    @State private var address = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LinkLabel(state: model.link)
                    if case .off(let why) = model.link { Text(why).font(.callout).foregroundStyle(.secondary) }
                }
                if hasRadio {
                    if !model.channels.isEmpty { channelSection }
                    if !model.channels.isEmpty { alsoSection }
                    Section { Button("Forget this radio", role: .destructive) { model.forgetRadio() } }
                } else {
                    Section("Bluetooth") {
                        Button(searching ? "Searching…" : "Search for radios") {
                            searching = true
                            model.scan()
                        }
                        .disabled(searching)
                        ForEach(model.found) { radio in
                            Button {
                                searching = false
                                model.connect(radio)
                            } label: {
                                LabeledContent(radio.name, value: Self.status(radio))
                            }
                        }
                        if searching, searchedAWhile, model.found.isEmpty {
                            Text("No radio found yet. Still looking. Check that it's on, close by and running Meshtastic, with its Bluetooth on. If another phone or computer is connected to it, disconnect it there.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Section {} footer: {
                        if model.found.contains(where: \.inUse) {
                            Text("“In use” means this iPhone is already connected to that radio, usually through the Meshtastic app. Swipe that app closed before you connect here, or both apps can miss messages.")
                        } else {
                            Text("Works with Meshtastic radios. Close the Meshtastic app first: a radio connects to one app at a time.")
                        }
                    }
                    wiFiSection
                }
                Section {
                    NavigationLink("Signing and contacts") { ContactsScreen() }
                    NavigationLink("Group roles") { RolesScreen() }
                    NavigationLink("Your categories") { CategoriesScreen() }
                    NavigationLink("“HERE” reports") { LimitsScreen() }
                    NavigationLink("Share and catch up") { CatchUpScreen() }
                    NavigationLink("Shared map layers") { LayersScreen(showMap: showMap) }
                    NavigationLink("Sync with your desktop") { SyncScreen() }
                    NavigationLink("Bitcoin transactions") { BitcoinScreen() }
                    NavigationLink("Maps") { MapsScreen(show: showMap) }
                    NavigationLink("Radio coverage") { CoverageScreen(show: showMap) }
                }
                Section("About") {
                    Text("Decentral IA is not an emergency service and does not contact 911 or anyone else. In an emergency, call 911 or your local emergency number.")
                    Text("Free software under the GNU GPL, version 3. Map data © OpenStreetMap contributors, under the Open Database License.")
                    Text("Meshtastic® is a registered trademark of Meshtastic LLC. This app is not affiliated with or endorsed by the Meshtastic project.")
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Radio")
            .task(id: searching) {
                searchedAWhile = false
                guard searching, (try? await Task.sleep(for: .seconds(15))) != nil else { return }
                searchedAWhile = true
            }
            .onDisappear {
                searching = false
                searchingWiFi = false
                model.stopScan()
            }
            .onChange(of: model.link) { _, state in if case .off = state { searching = false } }
        }
    }

    private static func status(_ radio: FoundRadio) -> String {
        if radio.inUse { return "In use" }
        guard let strength = radio.strength else { return "" }
        return strength > -70 ? "Strong" : "Weak"
    }

    private var wiFiSection: some View {
        Section {
            Button(searchingWiFi ? "Searching…" : "Search this Wi-Fi") {
                searchingWiFi = true
                model.scanWiFi()
            }
            .disabled(searchingWiFi)
            ForEach(model.foundOnWiFi) { radio in
                Button(radio.name) {
                    searchingWiFi = false
                    model.connectWiFi(radio)
                }
            }
            HStack {
                TextField("Or type an address", text: $address)
                    .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit(connectToAddress)
                Button("Connect", action: connectToAddress).disabled(!addressIsValid).buttonStyle(.borderless)
            }
        } header: {
            Text("Wi-Fi")
        } footer: {
            Text("For a radio on your network, or the test mesh on your computer. Wi-Fi only works while this app is open.")
        }
    }

    private var addressIsValid: Bool { NetworkRadio.endpoint("host:" + address) != nil }

    private func connectToAddress() {
        guard addressIsValid else { return }
        searchingWiFi = false
        model.connectWiFi(address: address.trimmingCharacters(in: .whitespaces))
    }

    private var hasRadio: Bool {
        switch model.link {
        case .off, .idle: false
        default: true
        }
    }

    private var channelSection: some View {
        Section {
            ForEach(model.channels) { channel in
                Button { model.listen(to: channel) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(channel.title)
                            Text(channel.isPrivate ? "Private key" : "Public: anyone can read and post")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if channel == model.channel { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(channel == model.channel ? .isSelected : [])
            }
        } header: {
            Text("Reports and chat channel")
        } footer: {
            Text("Everyone with a channel's key can read everything sent on it.")
        }
    }

    /// Other channels, when each has a name of its own.
    @ViewBuilder private var alsoSection: some View {
        let others = model.channels.filter { one in one != model.channel && model.channels.filter { $0.title == one.title }.count == 1 }
        if model.channel != nil, !others.isEmpty {
            Section {
                ForEach(others) { channel in
                    Toggle(isOn: Binding(get: { model.alsoHearing.contains(channel.title) }, set: { model.setAlsoHearing($0, channel) })) {
                        VStack(alignment: .leading) {
                            Text(channel.title)
                            Text(channel.isPrivate ? "Private key" : "Public: anyone can read and post")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Also listen to")
            } footer: {
                Text("Their reports go on your map too. New reports and chat still go out on \(model.channel?.title ?? "your channel"). Follow-ups go to the channel the report came from.")
            }
        }
    }
}
