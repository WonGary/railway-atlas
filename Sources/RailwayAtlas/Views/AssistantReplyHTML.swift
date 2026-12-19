import Foundation
import JavaScriptCore

/// Runs the bundled Markdown parser, never the contents of a reply.
@MainActor
final class AssistantReplyHTML {
    static let bundled = Bundle.main.resourceURL.flatMap {
        AssistantReplyHTML(directory: $0.appendingPathComponent("assistant-reader", isDirectory: true))
    }
    private let context: JSContext
    private let render: JSValue
    let css: String

    init?(directory: URL) {
        guard let engine = JSContext(),
              let library = try? String(contentsOf: directory.appendingPathComponent("markdown-it.min.js"), encoding: .utf8),
              let glue = try? String(contentsOf: directory.appendingPathComponent("render.js"), encoding: .utf8),
              let css = try? String(contentsOf: directory.appendingPathComponent("reader.css"), encoding: .utf8)
        else { return nil }
        engine.evaluateScript(library)
        guard engine.exception == nil else { return nil }
        engine.evaluateScript(glue)
        guard engine.exception == nil, let fn = engine.evaluateScript("AtlasReply.html"), !fn.isUndefined else { return nil }
        self.context = engine
        self.render = fn
        self.css = css
    }

    func fragment(_ source: String) -> String? {
        context.exception = nil
        let value = render.call(withArguments: [source])
        guard context.exception == nil, let value, value.isString else { return nil }
        return value.toString()
    }
}
