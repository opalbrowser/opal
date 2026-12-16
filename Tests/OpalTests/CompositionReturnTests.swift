import AppKit
import Testing
import WebKit
@testable import Opal

@MainActor @Suite(.serialized)
struct CompositionReturnTests {
    private final class Loaded: NSObject, WKNavigationDelegate {
        var result: CheckedContinuation<Void, Error>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { result?.resume(); result = nil }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { result?.resume(throwing: error); result = nil }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { result?.resume(throwing: error); result = nil }
    }

    private func withPage(_ body: (WKWebView) async throws -> Void) async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: CompositionReturn.script,
            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 250), configuration: config)
        let loaded = Loaded()
        web.navigationDelegate = loaded
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            loaded.result = done
            web.loadHTMLString("""
            <textarea id="edit"></textarea><textarea id="second"></textarea><iframe srcdoc="<textarea></textarea>"></iframe>
            <script>
            window.heard=[];
            for (const type of ['keydown','keyup']) addEventListener(type,e=>heard.push(e.type),true);
            window.send=(type,extra)=>document.querySelector('textarea').dispatchEvent(new KeyboardEvent(type,
              Object.assign({bubbles:true,cancelable:true,key:'Enter',code:'Enter',keyCode:13},extra)));
            </script>
            """, baseURL: nil)
        }
        try await body(web)
        withExtendedLifetime(loaded) {}
    }

    @Test func composingAndPostCommitReturnDoNotSubmitButNextReturnDoes() async throws {
        try await withPage { web in
            let values = try await web.evaluateJavaScript("""
            (()=>{
              send('keydown',{keyCode:229,isComposing:false});send('keyup',{});
              const committed=heard.length;heard=[];
              send('keydown',{isComposing:true});send('keyup',{});
              const composing=heard.length;heard=[];
              const allowed=send('keydown',{});send('keyup',{});
              return [committed,composing,heard.length,allowed];
            })()
            """) as? [Any]
            #expect(values?[0] as? Int == 0)
            #expect(values?[1] as? Int == 0)
            #expect(values?[2] as? Int == 2)
            #expect(values?[3] as? Bool == true)
        }
    }

    @Test func unidentifiedPhysicalCodeStillSuppressesTheCommitRelease() async throws {
        try await withPage { web in
            let count = try await web.evaluateJavaScript("""
            send('keydown',{keyCode:229,code:'Unidentified'});send('keyup',{});heard.length;
            """) as? Int
            #expect(count == 0)
        }
    }

    @Test func modifierKeysBetweenCommitAndReleaseDoNotExposeTheRelease() async throws {
        try await withPage { web in
            let count = try await web.evaluateJavaScript("""
            send('keydown',{keyCode:229});
            send('keydown',{key:'Shift',code:'ShiftLeft',keyCode:16});
            send('keyup',{key:'Shift',code:'ShiftLeft',keyCode:16});
            send('keyup',{shiftKey:true});heard.length;
            """) as? Int
            #expect(count == 2)
        }
    }

    @Test func aLongHeldCommitReturnStillOwnsItsRelease() async throws {
        try await withPage { web in
            _ = try await web.evaluateJavaScript("send('keydown',{keyCode:229});")
            try await Task.sleep(for: .milliseconds(2100))
            let count = try await web.evaluateJavaScript("send('keyup',{});heard.length;") as? Int
            #expect(count == 0)
        }
    }

    @Test func bothPhysicalEnterKeysKeepTheirOwnCommitRelease() async throws {
        try await withPage { web in
            let count = try await web.evaluateJavaScript("""
            send('keydown',{keyCode:229});send('keydown',{keyCode:229,code:'NumpadEnter',location:3});
            send('keyup',{});send('keyup',{code:'NumpadEnter',location:3});heard.length;
            """) as? Int
            #expect(count == 0)
        }
    }

    @Test func repeatsAfterCommitStayWithTheOriginalPhysicalPress() async throws {
        try await withPage { web in
            let count = try await web.evaluateJavaScript("""
            send('keydown',{keyCode:229});send('keydown',{repeat:true});
            send('keydown',{repeat:true,metaKey:true});send('keyup',{});heard.length;
            """) as? Int
            #expect(count == 0)
        }
    }

    @Test func anotherEnterKeyDoesNotForgetTheConsumedOne() async throws {
        try await withPage { web in
            let count = try await web.evaluateJavaScript("""
            send('keydown',{keyCode:229});send('keydown',{code:'NumpadEnter',location:3});
            send('keyup',{code:'NumpadEnter',location:3});send('keyup',{});heard.length;
            """) as? Int
            #expect(count == 2)
        }
    }

    @Test func blurAndNewNonrepeatPressDiscardAnOldConsumedPress() async throws {
        try await withPage { web in
            let values = try await web.evaluateJavaScript("""
            (()=>{
              const first=document.getElementById('edit'), second=document.getElementById('second');
              first.focus();send('keydown',{keyCode:229});second.focus();
              if(document.activeElement!==second) throw new Error('second field did not receive focus');
              second.dispatchEvent(new KeyboardEvent('keyup',{bubbles:true,key:'Enter',code:'Enter',keyCode:13}));
              const afterFieldBlur=heard.length;heard=[];
              send('keydown',{keyCode:229});dispatchEvent(new Event('blur'));send('keyup',{});
              const afterWindowBlur=heard.length;heard=[];
              send('keydown',{keyCode:229});send('keydown',{});send('keyup',{});
              return [afterFieldBlur,afterWindowBlur,heard.length];
            })()
            """) as? [Int]
            #expect(values == [0, 1, 2])
        }
    }

    @Test func intentionalShortcutsAndOtherKeysStillReachThePage() async throws {
        try await withPage { web in
            let values = try await web.evaluateJavaScript("""
            (()=>{
              const counts=[];
              for(const flags of [{metaKey:true},{ctrlKey:true},{altKey:true}]){
                heard=[];send('keydown',Object.assign({keyCode:229,isComposing:true},flags));send('keyup',flags);counts.push(heard.length);
              }
              heard=[];send('keydown',{key:'ArrowDown',code:'ArrowDown',keyCode:229,isComposing:true});
              counts.push(heard.length);
              return counts;
            })()
            """) as? [Int]
            #expect(values == [2, 2, 2, 1])
        }
    }

    @Test func guardAlsoProtectsAnEmbeddedFrameAndDoesNotPreventDefaults() async throws {
        try await withPage { web in
            let values = try await web.evaluateJavaScript("""
            (()=>{
              const frame=document.querySelector('iframe').contentWindow, edit=frame.document.querySelector('textarea');
              let count=0;frame.addEventListener('keydown',()=>count++,true);
              const committed=edit.dispatchEvent(new frame.KeyboardEvent('keydown',{bubbles:true,cancelable:true,key:'Enter',code:'NumpadEnter',keyCode:229}));
              const suppressed=count;
              edit.dispatchEvent(new frame.KeyboardEvent('keyup',{bubbles:true,key:'Enter',code:'NumpadEnter',keyCode:13}));
              edit.dispatchEvent(new frame.KeyboardEvent('keydown',{bubbles:true,key:'Enter',code:'NumpadEnter',keyCode:13}));
              return [suppressed,count,committed];
            })()
            """) as? [Any]
            #expect(values?[0] as? Int == 0)
            #expect(values?[1] as? Int == 1)
            #expect(values?[2] as? Bool == true)
        }
    }
}
