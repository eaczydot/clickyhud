import AppKit
import Foundation

struct ClickyCapturedPage {
    var title: String
    var url: URL
    var bodyText: String

    var noteBody: String {
        """
        \(title)
        \(url.absoluteString)

        \(bodyText)
        """
    }
}

@MainActor
final class ClickyCurrentPageCaptureService {
    static let shared = ClickyCurrentPageCaptureService()

    private init() {}

    @discardableResult
    func captureCurrentPage(addToShelf: Bool = false) async -> ClickyNote? {
        guard let page = await capture() else { return nil }
        let note = ClickyNoteCaptureService.shared.captureExplicit(
            body: page.noteBody,
            title: page.title,
            source: .webPage,
            sourceURL: page.url
        )
        if addToShelf {
            ClickyShelfStore.shared.addLink(page.url)
            ClickyShelfStore.shared.addText(page.bodyText)
        }
        return note
    }

    func capture() async -> ClickyCapturedPage? {
        for browser in Browser.allCases {
            if let page = runAppleScriptCapture(for: browser) {
                return page
            }
        }
        return nil
    }

    private enum Browser: CaseIterable {
        case safari
        case chrome
        case arc
        case edge

        var appName: String {
            switch self {
            case .safari: return "Safari"
            case .chrome: return "Google Chrome"
            case .arc: return "Arc"
            case .edge: return "Microsoft Edge"
            }
        }
    }

    private func runAppleScriptCapture(for browser: Browser) -> ClickyCapturedPage? {
        guard NSWorkspace.shared.runningApplications.contains(where: { $0.localizedName == browser.appName }) else {
            return nil
        }

        let script: String
        switch browser {
        case .safari:
            script = """
            tell application "Safari"
                if not (exists front document) then return ""
                set pageTitle to name of front document
                set pageURL to URL of front document
                set pageBody to do JavaScript "document.body ? document.body.innerText : ''" in front document
                return pageTitle & linefeed & pageURL & linefeed & pageBody
            end tell
            """
        case .chrome, .arc, .edge:
            script = """
            tell application "\(browser.appName)"
                if not (exists front window) then return ""
                set activeTab to active tab of front window
                set pageTitle to title of activeTab
                set pageURL to URL of activeTab
                set pageBody to execute activeTab javascript "document.body ? document.body.innerText : ''"
                return pageTitle & linefeed & pageURL & linefeed & pageBody
            end tell
            """
        }

        var errorInfo: NSDictionary?
        guard let result = NSAppleScript(source: script)?.executeAndReturnError(&errorInfo).stringValue,
              !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        var lines = result.components(separatedBy: .newlines)
        guard lines.count >= 2 else { return nil }
        let title = lines.removeFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = lines.removeFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlString) else { return nil }
        let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return ClickyCapturedPage(
            title: title.isEmpty ? (url.host(percentEncoded: false) ?? "Current Page") : title,
            url: url,
            bodyText: body.isEmpty ? fallbackFetchText(from: url) : body
        )
    }

    private func fallbackFetchText(from url: URL) -> String {
        guard let html = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        let withoutScripts = html.replacingOccurrences(
            of: #"<(script|style)[\s\S]*?</\1>"#,
            with: " ",
            options: .regularExpression
        )
        let withoutTags = withoutScripts.replacingOccurrences(
            of: #"<[^>]+>"#,
            with: " ",
            options: .regularExpression
        )
        return withoutTags
            .replacingOccurrences(of: #"&nbsp;"#, with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
