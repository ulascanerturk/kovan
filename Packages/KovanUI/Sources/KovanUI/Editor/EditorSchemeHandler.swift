import Foundation
import WebKit

/// Serves the editor page from KovanUI's bundle under `kovan-editor://` (ADR-0021). Nothing outside the
/// bundle's `EditorWeb` folder and its fonts is ever served, and the page has no other source.
final class EditorSchemeHandler: NSObject, WKURLSchemeHandler {
    /// The URL scheme.
    nonisolated static let scheme = "kovan-editor"
    /// The page's address.
    nonisolated static let pageURL = URL(string: "\(scheme)://app/index.html")!
    /// The content security policy of every response; the page's own meta tag repeats it. Fonts may
    /// come from `data:` as well: the editor's style sheet carries its icon font that way, and without
    /// it the buttons of the find box and the folding arrows are empty squares.
    nonisolated static let contentSecurityPolicy =
        "default-src 'none'; script-src kovan-editor:; style-src kovan-editor: 'unsafe-inline'; "
        + "font-src kovan-editor: data:; img-src kovan-editor: data:; worker-src kovan-editor: blob:; "
        + "connect-src 'none'; base-uri 'none'; form-action 'none'"

    /// The folder the page is served from; nil when the bundle lacks it.
    private let root: URL?
    /// The folders whose images the Markdown preview may show: those of the open Markdown files.
    var imageRoots: @MainActor () -> Set<String> = { [] }
    /// File extensions the preview may load as images.
    nonisolated static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "svg", "webp"]

    /// The `EditorWeb` folder of KovanUI's bundle.
    nonisolated static var bundledRoot: URL? {
        Bundle.module.url(forResource: "EditorWeb", withExtension: nil)?.standardizedFileURL
    }

    override init() {
        root = Self.bundledRoot
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
            let file = Self.file(for: url, root: root) ?? Self.image(for: url, roots: imageRoots()),
            let data = try? Data(contentsOf: file)
        else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let headers = [
            "Content-Type": Self.mimeType(of: file.pathExtension),
            "Content-Length": String(data.count),
            "Content-Security-Policy": Self.contentSecurityPolicy,
            "Cache-Control": "no-store",
        ]
        guard
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)
        else {
            urlSchemeTask.didFailWithError(URLError(.badServerResponse))
            return
        }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}

    /// The bundle file a request names, or nil when it names anything else: another host, a path that
    /// leaves the folder, a missing file. `fonts/<name>.ttf` names one of the bundled fonts.
    nonisolated static func file(for url: URL, root: URL?) -> URL? {
        guard url.scheme == scheme, url.host == "app" else { return nil }
        let path = url.path
        if path.hasPrefix("/fonts/") {
            let name = String(path.dropFirst("/fonts/".count))
            guard name.hasSuffix(".ttf"), name.allSatisfy({ $0.isLetter || $0.isNumber || "-_.".contains($0) }),
                !name.contains("..")
            else { return nil }
            return Bundle.module.url(forResource: String(name.dropLast(4)), withExtension: "ttf")
        }
        guard let root, !path.isEmpty, !path.contains("..") else { return nil }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/") else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return nil }
        return file
    }

    /// The local image a preview request names (`kovan-editor://local/<absolute path>`), or nil unless
    /// it is an image file inside one of `roots` — after following symbolic links.
    nonisolated static func image(for url: URL, roots: Set<String>) -> URL? {
        guard url.scheme == scheme, url.host == "local" else { return nil }
        let path = url.path
        guard path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
            imageExtensions.contains((path as NSString).pathExtension.lowercased())
        else { return nil }
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        let resolvedRoots = roots.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path }
        guard resolvedRoots.contains(where: { file.path.hasPrefix($0 == "/" ? "/" : $0 + "/") }),
            imageExtensions.contains(file.pathExtension.lowercased())
        else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return nil }
        return file
    }

    /// The content type of a served file.
    nonisolated static func mimeType(of pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "html": "text/html; charset=utf-8"
        case "js": "text/javascript; charset=utf-8"
        case "css": "text/css; charset=utf-8"
        case "ttf": "font/ttf"
        case "json": "application/json"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        default: "application/octet-stream"
        }
    }
}
