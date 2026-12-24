import Foundation

/// The offline map that ships inside the app.
enum MapPackage {
    static func url(_ file: String) -> URL? {
        Bundle.main.url(forResource: file, withExtension: nil, subdirectory: "Map")
    }

    /// The style file with this install's folder filled in. The folder can change with every app update.
    static func style() throws -> URL {
        guard let source = url("style.json"), let tiles = url("desmoines.mbtiles"), let fonts = url("fonts") else {
            throw CocoaError(.fileNoSuchFile)
        }
        var fontPath = fonts.absoluteString
        if fontPath.hasSuffix("/") { fontPath.removeLast() }
        let text = try String(contentsOf: source, encoding: .utf8)
            .replacingOccurrences(of: "{tiles}", with: "mbtiles://" + tiles.path(percentEncoded: false))
            .replacingOccurrences(of: "{fonts}", with: fontPath)
        let result = URL.cachesDirectory.appending(path: "style.json")
        try Data(text.utf8).write(to: result, options: .atomic)
        return result
    }
}
