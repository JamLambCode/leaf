import Cocoa
import UniformTypeIdentifiers
import WebKit

let bundleID = "local.leaf"
let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "txt"]

@objc(LeafDocument)
final class LeafDocument: NSDocument, WKScriptMessageHandler, WKNavigationDelegate {
    private var text = ""
    private var webView: WKWebView?
    private var ready = false
    private let indexURL = Bundle.main.resourceURL!.appendingPathComponent("web/index.html")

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
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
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

        // Read access to "/" so relative images next to the document resolve.
        web.loadFileURL(indexURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
    }

    override func close() {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "leaf")
        super.close()
    }

    // MARK: JS bridge

    private func call(_ body: String, _ args: [String: Any] = [:], done: ((Any?) -> Void)? = nil) {
        guard let web = webView else { done?(nil); return }
        web.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
            switch result {
            case .success(let value): done?(value)
            case .failure(let error):
                NSLog("Leaf JS error: \(error)")
                done?(nil)
            }
        }
    }

    private func push(keepScroll: Bool = false) {
        let dir: Any = fileURL?.deletingLastPathComponent().absoluteString ?? NSNull()
        call("await leaf.load(md, dir, keep)", ["md": text, "dir": dir, "keep": keepScroll])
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
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url == indexURL {
            decisionHandler(.allow)
            return
        }
        // Anything else (a dropped file, a clicked link) opens outside this editor page.
        if let url = action.request.url { open(url) }
        decisionHandler(.cancel)
    }

    private func open(_ url: URL) {
        if url.isFileURL, markdownExtensions.contains(url.pathExtension.lowercased()) {
            var plain = URLComponents(url: url, resolvingAgainstBaseURL: false)
            plain?.fragment = nil
            NSDocumentController.shared.openDocument(withContentsOf: plain?.url ?? url, display: true) { _, _, _ in }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Saving

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        call("return leaf.getMarkdown()") { value in
            if let s = value as? String { self.text = s }
            self.saveSnapshot(to: url, ofType: typeName, for: saveOperation) { error in
                if error == nil { self.call("leaf.markSaved(md)", ["md": self.text]) }
                completionHandler(error)
            }
        }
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
        item("New", Selector(("newDocument:")), "n"),
        item("Open…", Selector(("openDocument:")), "o"),
        recentItem,
        .separator(),
        item("Close", #selector(NSWindow.performClose(_:)), "w"),
        item("Save", Selector(("saveDocument:")), "s"),
        item("Save As…", Selector(("saveDocumentAs:")), "s", [.command, .shift]),
        item("Revert to Saved", Selector(("revertDocumentToSaved:"))),
    ]))

    main.addItem(menu("Edit", [
        item("Undo", Selector(("undo:")), "z"),
        item("Redo", Selector(("redo:")), "z", [.command, .shift]),
        .separator(),
        item("Cut", Selector(("cut:")), "x"),
        item("Copy", Selector(("copy:")), "c"),
        item("Paste", Selector(("paste:")), "v"),
        item("Paste and Match Style", Selector(("pasteAsPlainText:")), "v", [.command, .option, .shift]),
        item("Select All", Selector(("selectAll:")), "a"),
        .separator(),
        item("Find…", #selector(LeafDocument.leafFind(_:)), "f"),
        item("Find Next", #selector(LeafDocument.leafFindNext(_:)), "g"),
        item("Find Previous", #selector(LeafDocument.leafFindPrevious(_:)), "g", [.command, .shift]),
    ]))

    main.addItem(menu("View", [
        item("Toggle Source", #selector(LeafDocument.leafToggleSource(_:)), "/"),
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
