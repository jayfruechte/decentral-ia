import SwiftUI

extension WeatherAlert {
    var color: Color { isWarning ? Color(red: 0.75, green: 0.15, blue: 0.18) : Color(red: 0.70, green: 0.42, blue: 0) }
    func until(_ now: Date) -> String {
        Calendar.current.isDate(end, inSameDayAs: now) ? end.formatted(date: .omitted, time: .shortened)
            : end.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

/// Weather alerts in effect, over the map.
struct WeatherBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let alerts = model.weatherAlerts
        // Leave room for the map when the text is large.
        let shown = textSize.isAccessibilitySize ? 1 : 2
        VStack(alignment: .leading, spacing: 6) {
            ForEach(alerts.prefix(shown), id: \.alert.key) { alert, report in
                Button { model.selected = report } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(alert.color).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(alert.title) until \(alert.until(model.now))").font(.subheadline.bold())
                            Text([alert.places, "Not verified"].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption)
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(alert.color, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
            if alerts.count > shown {
                Text("\(alerts.count - shown) more in Reports").font(.caption).padding(6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// What a passed-along alert is and isn't.
struct WeatherAlertSection: View {
    @Environment(AppModel.self) private var model
    var alert: WeatherAlert

    var body: some View {
        Section {
            LabeledContent(alert.end > model.now ? "In effect until" : "Ended", value: alert.end.formatted(date: .abbreviated, time: .shortened))
            if !alert.places.isEmpty { LabeledContent("Counties", value: alert.places) }
        } header: {
            Text(alert.isDrill ? "Practice alert" : "Weather alert")
        } footer: {
            Text(alert.isDrill
                ? "This is practice. Nothing is happening."
                : "Passed along over the mesh, not verified by the National Weather Service. Alerts can be missed, late or made up, so keep a weather radio and your phone's emergency alerts on. The map outlines the whole county, not the storm's path.")
        }
    }
}
