// Synthetic regression probe. Compile with SecureInput.swift and
// CompositionReturn.swift and AppKitMainThread.swift; use fresh named OPAL_PROBE and a
// nonpersistent WebKit store. No accounts or owner data are loaded.
import AppKit
import Carbon.HIToolbox
import WebKit

@MainActor private final class ProbePanel: NSPanel { override var canBecomeKey: Bool { true } }

@MainActor final class Probe: NSObject, WKNavigationDelegate {
    var failures = 0
    var web: WKWebView!
    func check(_ okay: Bool, _ label: String) {
        print("\(okay ? "PASS" : "FAIL") \(label)")
        if !okay { failures += 1 }
    }
    func run() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        SecureInput.watchNativeEditing()
        let window = ProbePanel(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 250), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        let plain = NSTextField(frame: NSRect(x: 10, y: 45, width: 200, height: 24))
        window.contentView?.addSubview(secure)
        window.contentView?.addSubview(plain)
        window.makeKeyAndOrderFront(nil)
        check(window.makeFirstResponder(secure), "synthetic password field focuses")
        check(EnableSecureEventInput() == noErr, "first owned secure-input reference")
        check(EnableSecureEventInput() == noErr, "second owned secure-input reference")
        check(window.makeFirstResponder(plain), "leaving synthetic password field")
        DispatchQueue.main.async {
            var left = 0
            while DisableSecureEventInput() == noErr && left < 64 { left += 1 }
            self.check(left == 0, "native focus transition releases leaked own references (remaining=\(left))")
            window.makeFirstResponder(nil)
            window.close()
            self.checkPage()
        }
    }
    func checkPage() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: CompositionReturn.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .world(name: "Opal")))
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 250), configuration: config)
        web.navigationDelegate = self
        web.loadHTMLString("<textarea id='edit'></textarea><script>window.heard=[];for(const type of ['keydown','keyup'])addEventListener(type,e=>heard.push([e.type,e.key,e.keyCode,e.defaultPrevented]),true);</script>", baseURL: nil)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let script = """
        (()=>{
          const edit=document.getElementById('edit'); edit.focus();
          const send=(type,extra)=>edit.dispatchEvent(new KeyboardEvent(type,Object.assign({bubbles:true,cancelable:true,key:'Enter',code:'Enter',keyCode:13},extra)));
          send('keydown',{keyCode:229,isComposing:false});send('keyup',{});
          const committed=heard.length;heard=[];
          send('keydown',{});send('keyup',{});
          const normal=heard.length;heard=[];
          send('keydown',{keyCode:229,isComposing:true,metaKey:true});send('keyup',{metaKey:true});
          return [committed,normal,heard.length];
        })()
        """
        webView.evaluateJavaScript(script) { result, error in
            if let error { print("ERROR \(error)"); exit(2) }
            let values = result as? [Int] ?? []
            self.check(values.first == 0, "composition-commit Return does not reach page listeners (events=\(values.first ?? -1))")
            self.check(values.count > 1 && values[1] == 2, "next ordinary Return reaches page keydown and keyup")
            self.check(values.count > 2 && values[2] == 2, "Command-Return shortcut reaches page while marked")
            print("RESULT failures=\(self.failures)")
            exit(self.failures == 0 ? 0 : 1)
        }
    }
}
@main @MainActor struct Runner {
    static func main() {
        let probe = Probe()
        probe.run()
        DispatchQueue.main.asyncAfter(deadline: .now()+20) { print("ERROR WebKit fixture timed out"); exit(2) }
        withExtendedLifetime(probe) { RunLoop.main.run() }
    }
}
