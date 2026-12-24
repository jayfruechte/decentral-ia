import Foundation

enum Category: String, CaseIterable {
    case fire, road, power, flood, weather, medical, hazard, water, shelter, supplies, comms, info
    /// Typed by hand in another app. This app can't send an SOS or summon help.
    case sos
    /// A report whose tag we don't know. It keeps its original tag and gets a generic marker.
    case other

    init(tag: String) {
        switch tag.lowercased() {
        case "fire": self = .fire
        case "road", "roads", "roadblock": self = .road
        case "power", "outage": self = .power
        case "flood", "flooding": self = .flood
        case "weather", "wx": self = .weather
        case "medical", "med": self = .medical
        case "hazard": self = .hazard
        case "water": self = .water
        case "shelter": self = .shelter
        case "supplies", "supply": self = .supplies
        case "comms": self = .comms
        case "info": self = .info
        case "sos": self = .sos
        default: self = .other
        }
    }

    var title: String {
        switch self {
        case .fire: "Fire"
        case .road: "Road conditions"
        case .power: "Power"
        case .flood: "Flooding"
        case .weather: "Weather"
        case .medical: "Medical need"
        case .hazard: "Hazard"
        case .water: "Water"
        case .shelter: "Shelter"
        case .supplies: "Supplies"
        case .comms: "Communications"
        case .info: "Information"
        case .sos: "Distress message"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .fire: "flame.fill"
        case .road: "car.fill"
        case .power: "bolt.fill"
        case .flood: "water.waves"
        case .weather: "cloud.bolt.rain.fill"
        case .medical: "cross.fill"
        case .hazard: "exclamationmark.triangle.fill"
        case .water: "drop.fill"
        case .shelter: "house.fill"
        case .supplies: "shippingbox.fill"
        case .comms: "antenna.radiowaves.left.and.right"
        case .info: "info"
        case .sos: "sos"
        case .other: "mappin"
        }
    }
}
