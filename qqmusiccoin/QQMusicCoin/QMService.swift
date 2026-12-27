//
//  QMService.swift — QQ 音乐金币中心：抓包导入 / Cookie 注入 / CGI 直连(备用) / 任务状态模型
//
import Foundation

final class QMService {
    static let shared = QMService()

    /// 金币中心 H5（官方，自带签名/广告 SDK）
    static let coinCenterURL = "https://i2.y.qq.com/n3/coin_center/pages/client_v1/index.html?_hidehd=1&_hdct=2&_miniplayer=1&ADTAG=mytab1"
    static let cgiBase = "https://u6.y.qq.com/cgi-bin/musics.fcg"

    /// 从导入的抓包文本里提取 QQ 音乐 Cookie。
    /// 支持：HAR(log.entries[].request.headers[].{name,value}) / 双重转义 HAR / Cookie 头 / 裸 k=v;k=v。
    /// 策略：结构化 JSON 递归收集 + k=v;k=v 链兜底，按"含登录关键字段数 + 长度"打分取最优。
    func extractCookie(from text: String) -> String {
        var candidates: [String] = []
        // 1) 结构化 JSON 解析（真 HAR）
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            collectCookieStrings(from: obj, into: &candidates)
        }
        // 2) 兜底：从任意文本（含 \" 双重转义）里抓 k=v;k=v 链
        let chainPat = #"([A-Za-z0-9_]+=[^;"\s\\]{2,}(?:;[A-Za-z0-9_]+=[^;"\s\\]{2,}){1,})"#
        addMatches(chainPat, in: text, to: &candidates)
        // 3) key:value / "Cookie": "..." 形态
        let kvPat = #"(?i)(?:"?cookie"?|set-cookie)\s*[:=]\s*"?([^"\r\n]{20,2000})"?"#
        addMatches(kvPat, in: text, to: &candidates)
        // 4) 打分选最优
        var best = ""
        var bestScore = 0
        for raw in candidates {
            let c = cleanCookie(raw)
            guard cookieLooksValid(c) else { continue }
            let s = cookieScore(c)
            if s > bestScore { bestScore = s; best = c }
        }
        return best
    }

    private func addMatches(_ pattern: String, in text: String, to out: inout [String]) {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return }
        let ns = text as NSString
        for m in re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges >= 2 else { continue }
            let r = m.range(at: 1)
            if r.location != NSNotFound { out.append(ns.substring(with: r)) }
        }
    }

    /// 递归遍历 JSON 树，收集 Cookie 串（headers 的 name/value 对、cookies 数组、直接键值）
    private func collectCookieStrings(from obj: Any, into out: inout [String]) {
        if let d = obj as? [String: Any] {
            for (k, v) in d {
                let lk = k.lowercased()
                if (lk == "cookie" || lk == "set-cookie"), let s = v as? String {
                    out.append(s)
                }
                // {"name":"Cookie","value":"uin=...;..."}
                if lk == "name", let name = v as? String, name.lowercased() == "cookie",
                   let val = d["value"] as? String {
                    out.append(val)
                }
                // HAR cookies[]: [{"name":"uin","value":"o123"}, ...] -> 拼成 k=v;k=v
                if lk == "cookies", let arr = v as? [[String: Any]] {
                    var parts: [String] = []
                    for c in arr {
                        if let n = c["name"] as? String, let val = c["value"] as? String {
                            parts.append(n + "=" + val)
                        }
                    }
                    if !parts.isEmpty { out.append(parts.joined(separator: "; ")) }
                }
                collectCookieStrings(from: v, into: &out)
            }
        } else if let a = obj as? [Any] {
            for v in a { collectCookieStrings(from: v, into: &out) }
        }
    }

    private func cookieLooksValid(_ s: String) -> Bool {
        let l = s.lowercased()
        guard s.contains("=") && s.count >= 20 else { return false }
        let keys = ["uin=", "qm_keystone", "qqmusic", "music_key", "openid", "access_token"]
        return keys.contains { l.contains($0) }
    }

    private func cookieScore(_ s: String) -> Int {
        let l = s.lowercased()
        var score = 0
        for k in ["uin=", "qm_keystone", "qqmusic_key", "qqmusic_uin", "music_key", "openid", "access_token", "uin_cookie"] {
            if l.contains(k) { score += 12 }
        }
        return score + min(s.count / 8, 30)
    }

    /// 提取 uin（脱敏展示用；兼容 o 前缀 QQ 号）
    func extractUIN(from cookie: String) -> String {
        for key in ["uin", "qqmusic_uin", "musicid", "music_id", "uid"] {
            if var v = cookieValue(cookie, key), !v.isEmpty {
                if v.hasPrefix("o") && v.dropFirst().allSatisfy({ $0.isNumber }) { v = String(v.dropFirst()) }
                return v
            }
        }
        return ""
    }

    /// 把 Cookie 串拆成 (name,value)，供 WKHTTPCookieStore 注入
    func cookiePairs(_ cookie: String) -> [(String, String)] {
        var out: [(String, String)] = []
        for part in cookie.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            if kv.count == 2 {
                let n = String(kv[0]).trimmingCharacters(in: .whitespaces)
                let v = String(kv[1]).trimmingCharacters(in: .whitespaces)
                if !n.isEmpty && !v.isEmpty { out.append((n, v)) }
            }
        }
        return out
    }

    func cookieValue(_ cookie: String, _ key: String) -> String? {
        for part in cookie.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces) == key {
                return String(kv[1]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private func cleanCookie(_ s: String) -> String {
        var x = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if x.hasPrefix("\"") && x.hasSuffix("\"") { x = String(x.dropFirst().dropLast()) }
        x = x.replacingOccurrences(of: "\\\"", with: "\"")
        x = x.replacingOccurrences(of: "\\n", with: "")
        return x
    }

    /// CGI 直连（备用通道）：module/method/param -> musics.fcg
    /// 主通道走 H5 自带签名；此通道供签名已就绪时直调。
    func callCGI(module: String = "music.activeCenter.ActTaskNewSvr",
                 method: String,
                 param: [String: Any],
                 cookie: String,
                 sign: String,
                 completion: @escaping (Result<[String: Any], Error>) -> Void) {
        let bodyObj: [[String: Any]] = [["module": module, "method": method, "param": param]]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj, options: []),
              let bodyStr = String(data: bodyData, encoding: .utf8) else {
            completion(.failure(NSError(domain: "QM", code: -1, userInfo: [NSLocalizedDescriptionKey: "body 序列化失败"])))
            return
        }
        var comps = URLComponents(string: Self.cgiBase)!
        comps.queryItems = [
            URLQueryItem(name: "platform", value: "h5"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "inCharset", value: "utf-8"),
            URLQueryItem(name: "outCharset", value: "utf-8"),
            URLQueryItem(name: "notice", value: "0"),
            URLQueryItem(name: "needNewCode", value: "1"),
            URLQueryItem(name: "sign", value: sign),
            URLQueryItem(name: "_webcgikey", value: "\(module)_\(method)")
        ]
        guard let url = comps.url else { completion(.failure(NSError(domain: "QM", code: -2, userInfo: nil))); return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16.0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.httpBody = Data(("data=" + bodyStr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!).utf8)
        URLSession.shared.dataTask(with: req) { data, _, err in
            if let err = err { completion(.failure(err)); return }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(.failure(NSError(domain: "QM", code: -3, userInfo: [NSLocalizedDescriptionKey: "响应解析失败"])))
                return
            }
            completion(.success(json))
        }.resume()
    }
}

/// 任务模型（服务端 Progress 为准）
struct QMTask {
    let id: String
    let actID: String
    var state: Int
    var progress: Int
    let type: Int
    let maxTimes: Int
    let targetNum: Int64
    let awardTime: Int64
    var isAd: Bool { type == 1003 }
    var done: Bool { progress >= max(1, targetNum > 0 ? Int(targetNum) : maxTimes) }
}
