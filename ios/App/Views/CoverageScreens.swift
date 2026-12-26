import SwiftUI

extension CoverageCell.Strength {
    /// One color from dark to light, so it reads without telling hues apart, and gray for relayed.
    var color: UIColor {
        switch self {
        case .strong: UIColor(red: 0.03, green: 0.27, blue: 0.42, alpha: 1)
        case .fair: UIColor(red: 0.16, green: 0.53, blue: 0.70, alpha: 1)
        case .weak: UIColor(red: 0.45, green: 0.78, blue: 0.88, alpha: 1)
        case .relayed: UIColor(white: 0.45, alpha: 1)
        }
    }
}

struct CoverageScreen: View {
    @Environment(AppModel.self) private var model
    var show: () -> Void
    @State private var deleting = false

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Toggle("Record where my radio hears others", isOn: $model.recordingCoverage)
                if model.recordingCoverage, let problem = model.coverageProblem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Uses your location while the app is open, which uses more battery. Keep the radio with you. It only works over Bluetooth, because a radio on Wi-Fi may be somewhere else.")
            }
            Section {
                Toggle("Show on the map", isOn: $model.showingCoverage).disabled(model.coverage.isEmpty)
                CoverageLegend()
                LabeledContent("Squares so far", value: "\(model.coverage.count)")
                if !model.coverage.isEmpty {
                    Button("See the map", systemImage: "map") {
                        model.showingCoverage = true
                        show()
                    }
                }
            } footer: {
                Text("Blank means no information, not a dead spot. Maybe nobody was sending, or you haven't been there. Signal is for hearing others. It doesn't show that they hear you.")
            }
            Section {
                Button("Delete it all", role: .destructive) { deleting = true }.disabled(model.coverage.isEmpty)
            } footer: {
                Text("Kept only on this phone, as squares about 900 feet across with the last day something was heard. No exact places, times or names. It still shows the areas you've been in, so delete it if that matters.")
            }
        }
        .navigationTitle("Radio coverage")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete the whole coverage map?", isPresented: $deleting) {
            Button("Delete it all", role: .destructive) { model.deleteCoverage() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
    }
}

struct CoverageLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(CoverageCell.Strength.allCases, id: \.self) { strength in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(uiColor: strength.color).opacity(0.75)).frame(width: 18, height: 14)
                    Text(strength.title)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
