import Foundation

/// Synchronizes light/dark theme between the native shell and `muse.ai` web pages.
/// Mirrors Android `ThemeCookieHelper`.
public enum ThemeCookieHelper {

    public static let themeCookieName = "theme"

    /// Builds an updated URL-encoded JSON value for the `.muse.ai` `theme` cookie,
    /// preserving all existing fields (accent, style, locale, etc.) and updating `mode`.
    public static func buildThemeCookieValue(existingRawValue: String?, dark: Bool) -> String {
        let mode = dark ? "dark" : "light"
        var dict = parseThemeJson(existingRawValue)
        dict["mode"] = mode

        let jsonStr: String
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            jsonStr = str
        } else {
            jsonStr = "{\"mode\":\"\(mode)\"}"
        }
        return jsonStr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? jsonStr
    }

    /// Live JS snippet that updates `<html>` class & `.muse.ai` `theme` cookie without reloading the page.
    public static func buildDomThemeSyncScript(dark: Bool) -> String {
        let mode = dark ? "dark" : "light"
        return """
        (function(mode){try{
          var r=document.documentElement;
          if(r){r.classList.remove('light','dark');r.classList.add(mode);r.style.colorScheme=mode;}
          var host=(location.hostname||'').toLowerCase();
          if(host==='muse.ai'||host.endsWith('.muse.ai')){
            var obj={};
            var parts=(document.cookie||'').split(';');
            for(var i=0;i<parts.length;i++){
              var p=parts[i].trim();
              if(p.indexOf('theme=')===0){
                try{
                  var raw=decodeURIComponent(p.substring(6));
                  if(raw&&raw.charAt(0)==='{'){
                    var parsed=JSON.parse(raw);
                    if(parsed&&typeof parsed==='object'&&!Array.isArray(parsed)){
                      var ks=Object.keys(parsed);
                      for(var k=0;k<ks.length;k++) obj[ks[k]]=parsed[ks[k]];
                    }
                  }
                }catch(e){}
              }
            }
            obj.mode=mode;
            document.cookie='theme=; Path=/; Max-Age=0; SameSite=Lax; Secure';
            document.cookie='theme='+encodeURIComponent(JSON.stringify(obj))+'; Domain=.muse.ai; Path=/; Max-Age=31536000; SameSite=Lax; Secure';
          }
        }catch(e){}})('\(mode)');
        """
    }

    public static func parseThemeJson(_ rawValue: String?) -> [String: Any] {
        guard let rawValue, !rawValue.isEmpty else { return [:] }
        let decoded = rawValue.removingPercentEncoding ?? rawValue
        guard decoded.hasPrefix("{"),
              let data = decoded.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: []),
              let dict = obj as? [String: Any] else {
            return [:]
        }
        return dict
    }
}
