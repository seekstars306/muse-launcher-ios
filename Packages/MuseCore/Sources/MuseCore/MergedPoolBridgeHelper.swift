import Foundation

/// Early read-only WebSocket quota-signal spy for Merged Pool accounts on iOS `WKWebView`.
/// Injected at `.atDocumentStart` so it wraps `window.WebSocket` before `muse.ai` opens its VM socket.
public enum MergedPoolBridgeHelper {

    public static let messageHandlerName = "musePool"

    public static func buildEarlyNetworkSpyScript() -> String {
        """
        (function(){try{
          if(window.__museEarlySpyInstalled) return;
          window.__museEarlySpyInstalled = true;
          var RE_WS_OOC = /"(?:out_of_credits|quota_exceeded|insufficient_credits|rate_limit_exceeded)"/i;
          var OrigWS = window.WebSocket;
          if(typeof OrigWS === 'function' && !OrigWS.__musePoolWrapped){
            var WrappedWS = function(url, protocols){
              var ws = (arguments.length > 1) ? new OrigWS(url, protocols) : new OrigWS(url);
              try{
                ws.addEventListener('message', function(ev){
                  try{
                    var d = ev && ev.data;
                    if(typeof d === 'string' && d.length < 16000 && RE_WS_OOC.test(d)){
                      var m = d.match(RE_WS_OOC);
                      var sig = 'ws:' + (m ? m[0].replace(/"/g, '') : 'out_of_credits');
                      if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.musePool){
                        window.webkit.messageHandlers.musePool.postMessage(JSON.stringify({
                          type: 'quota_signal',
                          detail: sig,
                          url: location.href
                        }));
                      }
                    }
                  }catch(x){}
                });
              }catch(x){}
              return ws;
            };
            WrappedWS.prototype = OrigWS.prototype;
            WrappedWS.CONNECTING = OrigWS.CONNECTING;
            WrappedWS.OPEN = OrigWS.OPEN;
            WrappedWS.CLOSING = OrigWS.CLOSING;
            WrappedWS.CLOSED = OrigWS.CLOSED;
            WrappedWS.__musePoolWrapped = true;
            window.WebSocket = WrappedWS;
          }
        }catch(e){}})();
        """
    }
}
