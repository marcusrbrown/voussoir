import Foundation

/// Where uBlock Origin's own signed package comes from. It left the Chrome Web Store with Manifest V2, which this engine
/// still runs. Once installed, Chromium keeps it current from the same address.
public enum UBlockOrigin {
    /// The ID its GitHub packages are signed for.
    public static let extensionID = "fkgkibajhfbepljeaefdnfnegdcjomkh"
    public static let updateManifest = URL(string: "https://raw.githubusercontent.com/gorhill/uBlock/master/dist/chromium/update.xml")!

    /// The package an update manifest names. Nil unless it is for uBlock Origin and among its own GitHub releases.
    public static func package(in updateManifest: Data) -> URL? {
        let reader = Reader()
        let parser = XMLParser(data: updateManifest)
        parser.delegate = reader
        guard parser.parse(), let url = reader.codebase.flatMap(URL.init(string:)), url.scheme == "https", url.host() == "github.com",
              url.pathExtension == "crx", url.query() == nil,
              url.standardized.path.hasPrefix("/gorhill/uBlock/releases/download/") else { return nil }
        return url
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var codebase: String?
        private var isOurs = false

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            if name == "app" { isOurs = attributes["appid"] == extensionID }
            if name == "updatecheck", isOurs { codebase = attributes["codebase"] }
        }
    }
}
