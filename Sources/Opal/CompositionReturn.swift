// Adapted from Search, https://github.com/driceroland/Search.
/*
MIT License

Copyright (c) 2026 Office Commun

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

// Return used to commit an IME candidate can reach WebKit's page after
// composition ended, with isComposing false but keyCode 229. The candidate
// confirmation must not also trigger a page's send handler. Stop listener
// propagation only; the input method and default editing behavior keep it.
enum CompositionReturn {
    static let script = """
    (function () {
      var consumed = Object.create(null);
      function isReturn(e) {
        return e.key === 'Enter' || e.code === 'Enter' || e.code === 'NumpadEnter' || e.keyCode === 13;
      }
      function physicalKey(e) {
        if (e.code === 'Enter' || e.code === 'NumpadEnter') return e.code;
        return e.location === 3 ? 'NumpadEnter' : 'Enter';
      }
      function shortcut(e) { return e.metaKey || e.ctrlKey || e.altKey; }
      addEventListener('keydown', function (e) {
        if (!isReturn(e)) return;
        var key = physicalKey(e);
        // A fresh press replaces one whose release was lost. Repeats
        // still belong to the original physical press after IME commit.
        if (!e.repeat) delete consumed[key];
        if (consumed[key]) { e.stopImmediatePropagation(); return; }
        if (shortcut(e)) return;
        if (e.isComposing || e.keyCode === 229) {
          consumed[key] = true;
          e.stopImmediatePropagation();
        }
      }, true);
      addEventListener('keyup', function (e) {
        if (!isReturn(e)) return;
        var key = physicalKey(e);
        if (!consumed[key]) return;
        delete consumed[key];
        e.stopImmediatePropagation();
      }, true);
      addEventListener('blur', function (e) {
        if (e.target === window) consumed = Object.create(null);
      }, true);
    })();
    """
}
