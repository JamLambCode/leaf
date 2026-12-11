import Cocoa
import UniformTypeIdentifiers
import WebKit

let bundleID = "local.leaf"
let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "txt"]

// Serves the editor from the app bundle (leaf://app/...) and files next to a document
// (leaf://doc/<absolute path>). Loading from file:// URLs instead depends on WebKit granting
// the web process sandbox access to those paths, which left windows blank.
final class LeafSchemeHandler: NSObject, WKURLSchemeHandler {
    private let webRoot = Bundle.main.resourceURL!.appendingPathComponent("web")

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let file = localFile(for: url, webRoot: webRoot),
              let data = try? Data(contentsOf: file)
        else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime, "Content-Length": String(data.count)])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

func localFile(for url: URL, webRoot: URL? = nil) -> URL? {
    if url.isFileURL { return url }
    guard url.scheme == "leaf" else { return nil }
    switch url.host {
    case "app": return webRoot?.appendingPathComponent(url.path)
    case "doc": return URL(fileURLWithPath: url.path)
    default: return nil
    }
}

func docURL(forDirectory dir: URL) -> String {
    var c = URLComponents()
    c.scheme = "leaf"
    c.host = "doc"
    c.path = dir.path.hasSuffix("/") ? dir.path : dir.path + "/"
    return c.url?.absoluteString ?? ""
}

let indexURL = URL(string: "leaf://app/index.html")!

@objc(LeafDocument)
final class LeafDocument: NSDocument, WKScriptMessageHandler, WKNavigationDelegate {
    private var text = ""
    private var webView: WKWebView?
    private var ready = false

    override init() {
        super.init()
        // WebKit and ProseMirror keep their own undo stacks; a document undo manager would
        // mark the file edited on its own and fight the editor's dirty tracking.
        hasUndoManager = false
    }

    override class var autosavesInPlace: Bool { false }

    override func read(from data: Data, ofType typeName: String) throws {
        guard let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        text = s
        if ready { push(keepScroll: true) }
    }

    override func data(ofType typeName: String) throws -> Data {
        Data(text.utf8)
    }

    override func makeWindowControllers() {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "leaf")
        config.setURLSchemeHandler(LeafSchemeHandler(), forURLScheme: "leaf")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        if #available(macOS 13.3, *) { web.isInspectable = true }
        webView = web

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.contentView = web
        window.minSize = NSSize(width: 420, height: 300)
        window.center()

        let controller = NSWindowController(window: window)
        controller.shouldCascadeWindows = true
        controller.windowFrameAutosaveName = "LeafDocument"
        addWindowController(controller)
        window.makeFirstResponder(web)

        web.load(URLRequest(url: indexURL))
    }

    private func showError(_ message: String) {
        NSLog("Leaf: \(message)")
        let alert = NSAlert()
        alert.messageText = "Leaf couldn't show this file"
        alert.informativeText = message
        if let window = windowControllers.first?.window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showError("Editor page failed to load: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showError("Editor page failed: \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        webView.load(URLRequest(url: indexURL))
    }

    override func close() {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "leaf")
        super.close()
    }

    // MARK: JS bridge

    private func call(_ body: String, _ args: [String: Any] = [:], failed: ((Error) -> Void)? = nil,
                      done: ((Any?) -> Void)? = nil) {
        guard let web = webView else { done?(nil); return }
        web.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
            switch result {
            case .success(let value): done?(value)
            case .failure(let error):
                NSLog("Leaf JS error: \(error)")
                failed?(error)
                done?(nil)
            }
        }
    }

    private func push(keepScroll: Bool = false) {
        let dir: Any = fileURL.map { docURL(forDirectory: $0.deletingLastPathComponent()) } ?? NSNull()
        call("await leaf.load(md, dir, keep)", ["md": text, "dir": dir, "keep": keepScroll],
             failed: { self.showError("The editor failed to load the text: \($0.localizedDescription)") })
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            push()
        case "dirty":
            updateChangeCount((body["value"] as? Bool ?? false) ? .changeDone : .changeCleared)
        case "open":
            if let s = body["url"] as? String, let url = URL(string: s) { open(url) }
        case "error":
            NSLog("Leaf page error: \(body["message"] as? String ?? "?")")
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url == indexURL || action.targetFrame?.isMainFrame == false {
            decisionHandler(.allow)
            return
        }
        // Anything else (a dropped file, a clicked link) opens outside this editor page.
        if let url = action.request.url { open(url) }
        decisionHandler(.cancel)
    }

    private func open(_ url: URL) {
        if let file = localFile(for: url) {
            let plain = URL(fileURLWithPath: file.path)
            if markdownExtensions.contains(plain.pathExtension.lowercased()) {
                NSDocumentController.shared.openDocument(withContentsOf: plain, display: true) { _, _, _ in }
            } else {
                NSWorkspace.shared.open(plain)
            }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Saving

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        call("return leaf.getMarkdown()", done: { value in
            if let s = value as? String { self.text = s }
            self.saveSnapshot(to: url, ofType: typeName, for: saveOperation) { error in
                if error == nil { self.call("leaf.markSaved(md)", ["md": self.text]) }
                completionHandler(error)
            }
        })
    }

    private func saveSnapshot(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                              completionHandler: @escaping (Error?) -> Void) {
        super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: completionHandler)
    }

    // Live reload when another program (an agent, git) rewrites the file and nothing here is unsaved.
    override func presentedItemDidChange() {
        super.presentedItemDidChange()
        DispatchQueue.main.async {
            guard !self.isDocumentEdited, let url = self.fileURL, let type = self.fileType,
                  let data = try? Data(contentsOf: url), String(data: data, encoding: .utf8) != self.text
            else { return }
            try? self.revert(toContentsOf: url, ofType: type)
        }
    }

    // MARK: Menu actions

    @objc func leafToggleSource(_ sender: Any?) { call("await leaf.toggleSource()") }
    @objc func leafFind(_ sender: Any?) { call("leaf.find()") }
    @objc func leafFindNext(_ sender: Any?) { call("leaf.findNext()") }
    @objc func leafFindPrevious(_ sender: Any?) { call("leaf.findPrevious()") }
    @objc func leafNextChange(_ sender: Any?) { call("leaf.nextChange()") }
    @objc func leafPreviousChange(_ sender: Any?) { call("leaf.previousChange()") }
    @objc func leafClearChanges(_ sender: Any?) { call("leaf.clearChanges()") }
    @objc func leafZoomIn(_ sender: Any?) { webView?.pageZoom += 0.1 }
    @objc func leafZoomOut(_ sender: Any?) {
        if let web = webView { web.pageZoom = max(0.5, web.pageZoom - 0.1) }
    }
    @objc func leafZoomReset(_ sender: Any?) { webView?.pageZoom = 1 }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = buildMenu()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

private func sel(_ name: String) -> Selector { NSSelectorFromString(name) }

private func item(_ title: String, _ action: Selector?, _ key: String = "",
                  _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
    let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
    i.keyEquivalentModifierMask = mods
    return i
}

private func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
    let m = NSMenu(title: title)
    items.forEach(m.addItem)
    let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    top.submenu = m
    return top
}

private func buildMenu() -> NSMenu {
    let main = NSMenu()

    main.addItem(menu("Leaf", [
        item("About Leaf", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
        .separator(),
        item("Hide Leaf", #selector(NSApplication.hide(_:)), "h"),
        item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
        item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
        .separator(),
        item("Quit Leaf", #selector(NSApplication.terminate(_:)), "q"),
    ]))

    let recent = NSMenu(title: "Open Recent")
    recent.addItem(item("Clear Menu", #selector(NSDocumentController.clearRecentDocuments(_:))))
    let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
    recentItem.submenu = recent

    main.addItem(menu("File", [
        item("New", sel("newDocument:"), "n"),
        item("Open…", sel("openDocument:"), "o"),
        recentItem,
        .separator(),
        item("Close", #selector(NSWindow.performClose(_:)), "w"),
        item("Save", sel("saveDocument:"), "s"),
        item("Save As…", sel("saveDocumentAs:"), "s", [.command, .shift]),
        item("Revert to Saved", sel("revertDocumentToSaved:")),
    ]))

    main.addItem(menu("Edit", [
        item("Undo", sel("undo:"), "z"),
        item("Redo", sel("redo:"), "z", [.command, .shift]),
        .separator(),
        item("Cut", sel("cut:"), "x"),
        item("Copy", sel("copy:"), "c"),
        item("Paste", sel("paste:"), "v"),
        item("Paste and Match Style", sel("pasteAsPlainText:"), "v", [.command, .option, .shift]),
        item("Select All", sel("selectAll:"), "a"),
        .separator(),
        item("Find…", #selector(LeafDocument.leafFind(_:)), "f"),
        item("Find Next", #selector(LeafDocument.leafFindNext(_:)), "g"),
        item("Find Previous", #selector(LeafDocument.leafFindPrevious(_:)), "g", [.command, .shift]),
    ]))

    main.addItem(menu("View", [
        item("Toggle Source", #selector(LeafDocument.leafToggleSource(_:)), "/"),
        .separator(),
        item("Next Change", #selector(LeafDocument.leafNextChange(_:)), "j"),
        item("Previous Change", #selector(LeafDocument.leafPreviousChange(_:)), "j", [.command, .shift]),
        item("Clear Change Marks", #selector(LeafDocument.leafClearChanges(_:)), "j", [.command, .option]),
        .separator(),
        item("Zoom In", #selector(LeafDocument.leafZoomIn(_:)), "="),
        item("Zoom Out", #selector(LeafDocument.leafZoomOut(_:)), "-"),
        item("Actual Size", #selector(LeafDocument.leafZoomReset(_:)), "0"),
        .separator(),
        item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
    ]))

    let window = menu("Window", [
        item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        item("Zoom", #selector(NSWindow.performZoom(_:))),
        .separator(),
        item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
    ])
    main.addItem(window)
    NSApp.windowsMenu = window.submenu
    return main
}

if CommandLine.arguments.contains("--make-default") {
    var types: Set<String> = ["net.daringfireball.markdown"]
    if let t = UTType(filenameExtension: "md") { types.insert(t.identifier) }
    for t in types {
        let rc = LSSetDefaultRoleHandlerForContentType(t as CFString, .all, bundleID as CFString)
        print("default for \(t): \(rc == 0 ? "ok" : "error \(rc)")")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
