import Foundation

// A video or a sound the page's server sends with no length and no byte
// ranges. WebKit asks for the first two bytes before it plays anything, and
// gives the file up when the whole of it comes back unsized: the page is told
// MEDIA_ERR_SRC_NOT_SUPPORTED, and says the format isn't supported. A
// Chromium browser plays the same answer, so sites ship it.
//
// The script fetches such a file whole and plays it from memory. It holds
// the element's error back from the page while it looks, and hands it on
// unchanged when the file is not one of these.
enum MediaRepair {
    /// The most of one file held in memory to play it; three times this
    /// for a document's files together.
    static let limit = 100 << 20

    static func source(limit: Int = MediaRepair.limit) -> String {
        #"""
        (() => {
          const limit = \#(limit), room = limit * 3;
          // Each address once a document: a second player of the same file
          // waits on the first one's answer, and a file that can't be mended
          // isn't fetched again.
          const whole = new Map(), earlier = new WeakMap();
          let held = 0, passing = false;
          const byEnding = { mp4: 'video/mp4', m4v: 'video/mp4', mov: 'video/quicktime', webm: 'video/webm',
            mp3: 'audio/mpeg', m4a: 'audio/mp4', aac: 'audio/aac', wav: 'audio/wav', ogg: 'audio/ogg' };
          function kind(response, url) {
            const said = (response.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
            if (/^(video|audio)\//.test(said) || said === 'application/mp4') return said;
            if (said && said !== 'application/octet-stream' && said !== 'binary/octet-stream') return null;
            const ending = (new URL(url).pathname.match(/\.([a-z0-9]+)$/i) || [])[1] || '';
            return byEnding[ending.toLowerCase()] || null;
          }
          async function fetched(url, media) {
            const stop = new AbortController();
            try {
              // A range only where it needs no leave asked of another site:
              // a server that answers it with a part can do ranges, and the
              // file failed for a reason of its own.
              const same = new URL(url).origin === location.origin;
              const response = await fetch(url, {
                signal: stop.signal, headers: same ? { Range: 'bytes=0-1' } : {},
                credentials: media.crossOrigin === 'use-credentials' ? 'include' : 'same-origin',
              });
              const type = response.status === 200 && !response.headers.has('content-length') ? kind(response, url) : null;
              if (!type || !response.body) { stop.abort(); return null; }
              const reader = response.body.getReader(), parts = [];
              let size = 0;
              for (;;) {
                const { done, value } = await reader.read();
                if (done) break;
                size += value.byteLength;
                if (size > limit || held + size > room) { stop.abort(); return null; }
                parts.push(value);
              }
              if (!size) return null;
              held += size;
              return URL.createObjectURL(new Blob(parts, { type }));
            } catch (error) { stop.abort(); return null; }
          }
          function mended(url, media) {
            if (!whole.has(url)) whole.set(url, fetched(url, media));
            return whole.get(url);
          }
          function tell(target) {
            passing = true;
            try { target.dispatchEvent(new Event('error')); } finally { passing = false; }
          }
          function play(media, change) {
            const playing = !media.paused;
            change();
            if (playing) media.play().catch(() => {});
          }
          const http = url => /^https?:/i.test(url || '');
          // On the window, as it is caught: before any listener of the page's.
          addEventListener('error', event => {
            if (passing) return;
            const at = event.target;
            if (at instanceof HTMLMediaElement) {
              const url = at.currentSrc || at.src;
              if (!at.error || at.error.code !== 4 || !http(url)) return;
              event.stopImmediatePropagation();
              mended(url, at).then(blob => {
                // The page gave the player another file meanwhile: this error is of the past.
                if ((at.currentSrc || at.src) !== url) return;
                if (blob) play(at, () => { at.src = blob; }); else tell(at);
              });
              return;
            }
            const media = at instanceof HTMLSourceElement ? at.parentElement : null;
            if (!(media instanceof HTMLMediaElement) || !http(at.src)) return;
            // Another <source> is still to be tried: this one is only remembered.
            if (media.networkState !== HTMLMediaElement.NETWORK_NO_SOURCE) {
              earlier.set(media, (earlier.get(media) || []).concat(at));
              return;
            }
            event.stopImmediatePropagation();
            const failed = (earlier.get(media) || []).concat(at);
            earlier.delete(media);
            (async () => {
              for (const one of failed) {
                const url = one.src;
                const blob = http(url) ? await mended(url, media) : null;
                if (!blob || one.parentElement !== media || one.src !== url) continue;
                play(media, () => { one.src = blob; media.load(); });
                return;
              }
              tell(at);
            })();
          }, true);
        })();
        """#
    }
}
