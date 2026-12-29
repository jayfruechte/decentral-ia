import CryptoKit
import Foundation

/// The offline map that ships inside the app.
enum MapPackage {
    static func url(_ file: String) -> URL? {
        Bundle.main.url(forResource: file, withExtension: nil, subdirectory: "Map")
    }

    /// The style file with this install's folder filled in. The folder can change with every app update.
    static func style(_ library: MapLibrary = MapLibrary()) throws -> URL {
        guard let source = url("style.json"), let tiles = url("desmoines.mbtiles"), let fonts = url("fonts"), let world = url("world.json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        var fontPath = fonts.absoluteString
        if fontPath.hasSuffix("/") { fontPath.removeLast() }
        let text = try String(contentsOf: source, encoding: .utf8)
            .replacingOccurrences(of: "{tiles}", with: "mbtiles://" + tiles.path(percentEncoded: false))
            .replacingOccurrences(of: "{fonts}", with: fontPath)
            .replacingOccurrences(of: "{world}", with: world.absoluteString)
        let data = try combine(Data(text.utf8), library.all().map { ($0.id, library.tiles($0)) })
        // A new name for a new style, or the map library would keep showing the old one.
        let result = URL.cachesDirectory.appending(path: "style-\(SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()).json")
        for old in (try? FileManager.default.contentsOfDirectory(at: .cachesDirectory, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("style") && old.lastPathComponent != result.lastPathComponent { try? FileManager.default.removeItem(at: old) }
        try data.write(to: result, options: .atomic)
        return result
    }

    /// Draws added maps with the same layers, each kept beside the original so roads never end up under another map's water.
    static func combine(_ style: Data, _ added: [(id: String, tiles: URL)]) throws -> Data {
        guard !added.isEmpty else { return style }
        guard var all = try JSONSerialization.jsonObject(with: style) as? [String: Any], var sources = all["sources"] as? [String: Any],
              let layers = all["layers"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
        for map in added {
            sources["map-" + map.id] = ["type": "vector", "url": "mbtiles://" + map.tiles.path(percentEncoded: false)]
        }
        all["sources"] = sources
        all["layers"] = layers.flatMap { layer -> [[String: Any]] in
            guard layer["source"] as? String == "map", let id = layer["id"] as? String else { return [layer] }
            return [layer] + added.map { map in
                layer.merging(["id": id + "-" + map.id, "source": "map-" + map.id]) { $1 }
            }
        }
        return try JSONSerialization.data(withJSONObject: all, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
