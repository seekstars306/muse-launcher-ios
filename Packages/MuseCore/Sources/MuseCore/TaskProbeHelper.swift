import Foundation

/// Lightweight idle-zero-polling JS task probe for iOS `WKWebView`.
/// Emits events to `window.webkit.messageHandlers.museTask.postMessage(json)`.
public enum TaskProbeHelper {

    public static let messageHandlerName = "museTask"
    public static let scriptVersion = "1.2-ios"

    public static func buildSyncScript(enabled: Bool) -> String {
        enabled ? buildStartScript() : buildStopScript()
    }

    public static func buildStartScript() -> String {
        coreScript + "\n;(function(){try{if(window.__museTaskProbe)window.__museTaskProbe.start();}catch(e){}})();"
    }

    public static func buildStopScript() -> String {
        ";(function(){try{if(window.__museTaskProbe)window.__museTaskProbe.stop();}catch(e){}})();"
    }

    private static let coreScript = """
    (function () {
      'use strict';
      var VERSION = '1.2-ios';
      if (window.__museTaskProbe && window.__museTaskProbe.version === VERSION) return;
      if (window.__museTaskProbe && typeof window.__museTaskProbe.stop === 'function') {
        try { window.__museTaskProbe.stop(); } catch (e) {}
      }

      var RE_STOP_BTN = /^(stop|stop generating|停止|停止生成|取消生成|abort)$/i;
      var RE_REVIEW_WORD = /^(允许|允许一次|总是允许|始终允许|审核|批准|allow|allow once|always allow|approve|review)$/i;

      var running = false;
      var active = false;
      var pollTimer = null;
      var observer = null;
      var quietSince = 0;

      function emit(type, summary) {
        if (!running) return;
        var payload = JSON.stringify({
          __museTask: true,
          type: type,
          url: window.location ? window.location.href : '',
          title: document.title || 'Muse Chat',
          summary: summary || ''
        });
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.museTask) {
            window.webkit.messageHandlers.museTask.postMessage(payload);
          }
        } catch (e) {}
      }

      function hasStopButton() {
        var btns = document.querySelectorAll('button, [role="button"]');
        for (var i = 0; i < btns.length; i++) {
          var t = (btns[i].innerText || btns[i].getAttribute('aria-label') || '').trim();
          if (t && RE_STOP_BTN.test(t)) return true;
        }
        return false;
      }

      function hasReviewPrompt() {
        var btns = document.querySelectorAll('button, [role="button"]');
        for (var i = 0; i < btns.length; i++) {
          var t = (btns[i].innerText || '').trim();
          if (t && RE_REVIEW_WORD.test(t)) return true;
        }
        return false;
      }

      function tick() {
        if (!running) return;
        if (hasReviewPrompt()) {
          active = true;
          quietSince = 0;
          emit('needs_review', 'Approval required');
          return;
        }
        if (hasStopButton()) {
          if (!active) {
            active = true;
            emit('started', '');
          }
          quietSince = 0;
        } else if (active) {
          if (!quietSince) quietSince = Date.now();
          if (Date.now() - quietSince >= 4000) {
            active = false;
            quietSince = 0;
            emit('completed', '');
            stopPolling();
          }
        }
      }

      function startPolling() {
        if (pollTimer) return;
        pollTimer = setInterval(tick, 1500);
        tick();
      }

      function stopPolling() {
        if (pollTimer) { clearInterval(pollTimer); pollTimer = null; }
      }

      function start() {
        if (running) return;
        running = true;
        try {
          observer = new MutationObserver(function () {
            if (!running) return;
            if (hasStopButton() || hasReviewPrompt()) startPolling();
          });
          if (document.documentElement) {
            observer.observe(document.documentElement, { childList: true, subtree: true });
          }
        } catch (e) {}
      }

      function stop() {
        running = false;
        active = false;
        stopPolling();
        if (observer) { try { observer.disconnect(); } catch (e) {} observer = null; }
      }

      window.__museTaskProbe = { version: VERSION, start: start, stop: stop };
    })();
    """
}
