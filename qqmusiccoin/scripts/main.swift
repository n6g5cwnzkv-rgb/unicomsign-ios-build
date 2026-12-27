// 逻辑测试入口（CI: swiftc QMCrypto.swift QMService.swift QMShim.swift main.swift）
// 仅覆盖纯 Foundation 逻辑：签名/参数排序/任务判定/cookie 解析/脱敏。
import Foundation

var pass = 0, fail = 0
func ck(_ name: String, _ cond: Bool) {
    if cond { pass += 1; print("PASS \(name)") }
    else { fail += 1; print("FAIL \(name)") }
}

// MD5 向量
ck("md5abc", QMCrypto.md5("abc") == "900150983cd24fb0d6963f7d28e17f72")
ck("md5empty", QMCrypto.md5("") == "d41d8cd98f00b204e9800998ecf8427e")
// 参数排序（跳过 sign 与空值）
ck("join sort", QMCrypto.joinParams(["b":"2","a":"1","sign":"x","e":""]) == "a=1&b=2")
// 脱敏
ck("mask uid", QMCrypto.maskUID("12345678901") == "123****8901")
ck("mask bad", QMCrypto.maskUID("abc") == "***")

// cookie 解析
let svc = QMService()
let cookie = "uin=o123456789;qm_keystone=abc123; qqmusic_key=xyz"
ck("cookie uin", svc.cookieValue(cookie, "uin") == "o123456789")
ck("cookie missing", svc.cookieValue(cookie, "nope") == nil)
ck("extract uin", svc.extractUIN(from: cookie) == "123456789")   // o 前缀已剥离

// 任务完成判定（服务端 Progress 为准）
func done(_ p: Int, _ target: Int, _ maxT: Int) -> Bool { p >= max(1, target > 0 ? target : maxT) }
ck("task done", done(3,3,1))
ck("task undone", !done(2,3,1))
ck("task maxtimes", done(2,0,2))

// 真实 HAR 形态解析：headers 的 {name,value}
let harReal = #"{"log":{"entries":[{"request":{"headers":[{"name":"Cookie","value":"uin=o1234567890;qm_keystone=abc123def456;qqmusic_key=xyz"}]}}]}}"#
let extracted = svc.extractCookie(from: harReal)
ck("har name/value cookie", extracted.contains("uin=o1234567890") && extracted.contains("qm_keystone"))
// 双重转义形态
let harEsc = #"{\"headers\":[{\"name\":\"Cookie\",\"value\":\"uin=o9876543210;qm_keystone=zzz111\"}]}"#
ck("har escaped cookie", svc.extractCookie(from: harEsc).contains("uin=o9876543210"))
// cookie 拆分 + uin o 前缀还原
ck("cookie pairs", svc.cookiePairs("uin=o123; qm_keystone=abc").count == 2)
ck("uin strip o", svc.extractUIN(from: "uin=o12345678901;qm_keystone=a") == "12345678901")
ck("no cookie", svc.extractCookie(from: "nothing here").isEmpty)

// 注入脚本存在
ck("shim has qm", QMShim.source.contains("window.__qm"))
ck("shim has labels", QMShim.source.contains("看视频领金币"))
ck("shim has fallback", QMShim.source.contains("fallbackTextAd"))
// 悬浮控制台存在
ck("dock has start", QMShim.dockSource.contains("启动自动任务"))
ck("dock has back", QMShim.dockSource.contains("loadLocal"))
ck("dock has coin page guard", QMShim.dockSource.contains("coin_center"))

print("TOTAL pass=\(pass) fail=\(fail)")
exit(fail == 0 ? 0 : 1)
