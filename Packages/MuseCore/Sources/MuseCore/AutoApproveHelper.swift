import Foundation

/// Auto-Approve Assistant levels adapted for iOS platform boundaries:
/// - L0: Off (default)
/// - L1: Active foreground account only
/// - L2: Multi-account sync while app is in foreground
public enum AutoApproveLevel: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case foreground = 1
    case multiAccount = 2

    public var id: Int { rawValue }

    public static func clamped(_ raw: Int) -> AutoApproveLevel {
        AutoApproveLevel(rawValue: min(max(raw, 0), 2)) ?? .off
    }
}

/// Generates idempotent DOM auto-approve scripts for `muse.ai` permission dialogs.
/// Prefers permanent site allow options, avoids approval history cards, and throttles clicks.
public enum AutoApproveHelper {

    public static let scriptVersion = "2.5-ios"

    public static func buildSyncScript(level: AutoApproveLevel) -> String {
        switch level {
        case .off:
            return buildStopScript()
        case .foreground:
            return buildStartScript(allowBackgroundTab: false)
        case .multiAccount:
            return buildStartScript(allowBackgroundTab: true)
        }
    }

    public static func buildStopScript() -> String {
        "(function(){try{if(window.__museAutoApprove&&typeof window.__museAutoApprove.stop==='function'){window.__museAutoApprove.stop();}}catch(e){}})();"
    }

    public static func buildStartScript(allowBackgroundTab: Bool) -> String {
        coreScript + "\nwindow.__museAutoApprove.start(\(allowBackgroundTab ? "true" : "false"));"
    }

    private static let coreScript = """
    (function () {
      'use strict';
      var VERSION = '2.5-ios';
      if (window.__museAutoApprove && window.__museAutoApprove.version === VERSION) {
        return;
      }
      if (window.__museAutoApprove && typeof window.__museAutoApprove.stop === 'function') {
        try { window.__museAutoApprove.stop(); } catch (e) {}
      }

      var PERMANENT_TEXTS = [
        '总是允许此站点', '总是允许', '始终允许此站点', '始终允许', '永远允许此站点', '永远允许',
        'always allow this site', 'always allow', 'always permit this site', 'always permit',
        'always allow this website', 'always permit this website'
      ];
      var DIRECT_ALLOW_TEXTS = [
        '允许', '允许访问', '允许访问此站点', '允许访问此网站',
        'allow', 'allow access', 'allow access to this site', 'approve', 'approve access'
      ];
      var RE_PERMANENT_CN = /^(总是|始终|永远)(允许|授权|批准|发送|执行|运行|继续|信任)/;
      var RE_PERMANENT_EN = /^(always|forever)\\s+(allow|permit|approve|send|run|continue|trust)\\b/i;
      var RE_RECORD_ARIA = /(批准记录|审核记录|审批记录|历史记录|活动记录|approval history|approved history|activity log|recent approvals)/i;
      var RE_RECORD_CLASS = /(^|[-_\\s])(record|records|history|activity|timeline|audit-log|approval-history)([-_\\s]|$)/i;

      var running = false;
      var allowBg = false;
      var observer = null;
      var timer = null;
      var lastClickAt = 0;

      function norm(s) {
        return (s || '').replace(/\\s+/g, ' ').trim().toLowerCase();
      }

      function isVisible(el) {
        if (!el || !el.getBoundingClientRect) return false;
        var r = el.getBoundingClientRect();
        return r.width > 4 && r.height > 4;
      }

      function insideHistoryRecord(el) {
        var cur = el;
        var hops = 0;
        while (cur && hops < 8) {
          var cls = typeof cur.className === 'string' ? cur.className : '';
          var aria = (cur.getAttribute && cur.getAttribute('aria-label')) || '';
          if (RE_RECORD_CLASS.test(cls) || RE_RECORD_ARIA.test(aria)) return true;
          cur = cur.parentElement;
          hops++;
        }
        return false;
      }

      function scanOnce() {
        if (!running) return;
        if (!allowBg && document.hidden) return;
        var now = Date.now();
        if (now - lastClickAt < 1000) return;

        var buttons = document.querySelectorAll('button, [role="button"], [role="menuitem"]');
        var best = null;
        var bestScore = 0;

        for (var i = 0; i < buttons.length; i++) {
          var b = buttons[i];
          if (b.disabled || !isVisible(b) || insideHistoryRecord(b)) continue;
          var txt = norm(b.innerText || b.textContent || b.getAttribute('aria-label') || '');
          if (!txt || txt.length > 48) continue;

          var score = 0;
          if (PERMANENT_TEXTS.indexOf(txt) >= 0 || RE_PERMANENT_CN.test(txt) || RE_PERMANENT_EN.test(txt)) {
            score = 100;
          } else if (DIRECT_ALLOW_TEXTS.indexOf(txt) >= 0) {
            score = 60;
          }
          if (score > bestScore) {
            bestScore = score;
            best = b;
          }
        }

        if (best && bestScore >= 60) {
          lastClickAt = now;
          try { best.click(); } catch (e) {}
        }
      }

      function start(bg) {
        allowBg = !!bg;
        if (running) return;
        running = true;
        try {
          observer = new MutationObserver(function () { scanOnce(); });
          if (document.documentElement) {
            observer.observe(document.documentElement, { childList: true, subtree: true });
          }
        } catch (e) {}
        timer = setInterval(scanOnce, 1200);
        scanOnce();
      }

      function stop() {
        running = false;
        if (observer) { try { observer.disconnect(); } catch (e) {} observer = null; }
        if (timer) { clearInterval(timer); timer = null; }
      }

      window.__museAutoApprove = { version: VERSION, start: start, stop: stop };
    })();
    """
}
