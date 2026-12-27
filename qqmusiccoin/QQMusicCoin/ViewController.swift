//
//  ViewController.swift — QQMusicCoin 宿主
//  本地面板 WKWebView + 金币中心 H5 加载 + 桥 + 背景图/皮肤持久化 + 陀螺仪视差
//
import UIKit
import WebKit
import CoreMotion
import UniformTypeIdentifiers

class ViewController: UIViewController, WKUIDelegate, WKNavigationDelegate, UIDocumentPickerDelegate {

    var web: WKWebView!
    private var bridge: Bridge!
    private let motion = CMMotionManager()
    private var lastTilt: TimeInterval = 0
    private var importMode = "har"
    private let svc = QMService()

    override func loadView() {
        let config = WKWebViewConfiguration()
        let cc = WKUserContentController()
        bridge = Bridge(vc: self)
        cc.add(bridge, name: "qm")
        cc.addUserScript(WKUserScript(source: QMShim.source,
                                      injectionTime: .atDocumentStart,
                                      forMainFrameOnly: true))
        // 金币中心页面里的悬浮控制条（进入官方页后仍可启动/停止引擎、看状态、返回面板）
        cc.addUserScript(WKUserScript(source: QMShim.dockSource,
                                      injectionTime: .atDocumentEnd,
                                      forMainFrameOnly: true))
        config.userContentController = cc
        config.preferences.javaScriptEnabled = true
        web = WKWebView(frame: .zero, configuration: config)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.scrollView.isScrollEnabled = true
        web.scrollView.bounces = true
        web.backgroundColor = UIColor(hex: "#0B0A1F")
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if #available(iOS 15.0, *) { web.scrollView.contentInsetAdjustmentBehavior = .never }
        loadLocalPanel()
        startTilt()
    }

    // MARK: - 面板 / 金币中心
    func loadLocalPanel() {
        let skin = savedSkin()   // original | custom
        let name = (skin == "custom") ? "index_custom" : "index"
        if let u = Bundle.main.url(forResource: name, withExtension: "html", subdirectory: "assets") {
            web.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent())
        }
    }

    func loadCoinCenter(cookie: String) {
        let ck = cookie.isEmpty ? (savedCookie() ?? "") : cookie
        guard let url = URL(string: QMService.coinCenterURL) else { return }
        if ck.isEmpty {
            bridge.log("[错误] 尚未导入 Cookie，请先点【导入抓包】选择含登录态的 HAR 文件")
            return
        }
        // 关键修复：WKWebView 会忽略 URLRequest 里手写的 Cookie 头，必须经 WKHTTPCookieStore 注入。
        // 先清旧 cookie 再写入，避免账号串号；写完后加载。
        let store = WKWebsiteDataStore.default().httpCookieStore
        let group = DispatchGroup()
        group.enter()
        store.getAllCookies { old in
            for c in old where c.domain.contains("qq.com") {
                group.enter()
                store.delete(c) { group.leave() }
            }
            group.leave()
        }
        for (name, value) in svc.cookiePairs(ck) {
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: name, .value: value,
                .domain: ".y.qq.com", .path: "/"
            ]
            if let c = HTTPCookie(properties: props) {
                group.enter()
                store.setCookie(c) { group.leave() }
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            var req = URLRequest(url: url)
            req.setValue(self.qqMusicUA, forHTTPHeaderField: "User-Agent")
            self.web.load(req)
            let uin = self.svc.extractUIN(from: ck)
            self.bridge.log("[系统] 已注入登录态" + (uin.isEmpty ? "" : " uin=" + QMCrypto.maskUID(uin)) + "，正在打开官方金币中心")
        }
    }

    private let qqMusicUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 QQMusic/13.0.0 QQMusicVersion/13.0.0"

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 恢复背景图与皮肤参数
        if let bg = loadBGData() {
            let b64 = bg.base64EncodedString()
            web.evaluateJavaScript("window.__setBackground&&window.__setBackground('data:image/jpeg;base64,\(b64)')", completionHandler: nil)
        }
        if let cfg = loadSkinConfig() {
            web.evaluateJavaScript("window.__applySkin&&window.__applySkin(" + cfg + ")", completionHandler: nil)
        }
        web.evaluateJavaScript("window.__onLog&&window.__onLog('[系统] 引擎就绪')", completionHandler: nil)
    }

    // MARK: - Cookie 持久化
    private func cookieURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("qm_cookie.txt")
    }
    func savedCookie() -> String? { guard let u = cookieURL() else { return nil }; return try? String(contentsOf: u) }
    func saveCookie(_ s: String) { if let u = cookieURL() { try? s.write(to: u, atomically: true, encoding: .utf8) } }

    // MARK: - 皮肤配置
    private func skinURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("qm_skin.txt")
    }
    func savedSkin() -> String {
        guard let u = skinURL(), let s = try? String(contentsOf: u) else { return "original" }
        return (s == "custom") ? "custom" : "original"
    }
    func setSkin(_ v: String) {
        if let u = skinURL() { try? v.write(to: u, atomically: true, encoding: .utf8) }
        loadLocalPanel()
    }
    func loadSkinConfig() -> String? {
        guard let u = skinURL(), let s = try? String(contentsOf: u), s.hasPrefix("{") else { return nil }
        return s
    }
    func saveSkinConfig(_ json: String) { if let u = skinURL() { try? json.write(to: u, atomically: true, encoding: .utf8) } }

    // MARK: - 背景图
    private func bgURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("qm_bg.jpg")
    }
    func saveBGData(_ d: Data) { if let u = bgURL() { try? d.write(to: u) } }
    func loadBGData() -> Data? { guard let u = bgURL() else { return nil }; return try? Data(contentsOf: u) }

    // MARK: - 文件导入
    func presentFilePicker(mode: String = "har") {
        importMode = mode
        var types: [UTType] = [.json, .plainText, .text, .png, .jpeg]
        for ext in ["har", "log", "txt", "webp"] { if let t = UTType(filenameExtension: ext) { types.append(t) } }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.modalPresentationStyle = .formSheet
        present(picker, animated: true)
    }

    func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) {
        bridge.log("[导入] 已取消")
    }

    func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let data = (try? Data(contentsOf: url)) ?? Data()
        if importMode == "bg" {
            saveBGData(data)
            let b64 = data.base64EncodedString()
            web.evaluateJavaScript("window.__setBackground&&window.__setBackground('data:image/jpeg;base64,\(b64)')", completionHandler: nil)
            bridge.log("[背景] 已更换自定义背景")
            return
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let cookie = svc.extractCookie(from: text)
        if cookie.isEmpty {
            bridge.log("[抓包] 未识别到 Cookie，请确认 HAR/文本文件包含登录态")
        } else {
            saveCookie(cookie)
            let uin = svc.extractUIN(from: cookie)
            bridge.log("[抓包] 已导入 Cookie" + (uin.isEmpty ? "" : " uin=" + QMCrypto.maskUID(uin)))
        }
    }

    // MARK: - 陀螺仪视差（仅自定义版 H5 使用）
    private func startTilt() {
        guard motion.isAccelerometerAvailable else { return }
        motion.accelerometerUpdateInterval = 1.0 / 25.0
        motion.startAccelerometerUpdates(to: .main) { [weak self] d, _ in
            guard let data = d, let self = self else { return }
            let now = Date().timeIntervalSince1970
            if now - self.lastTilt < 0.04 { return }
            self.lastTilt = now
            let x = min(max(data.acceleration.x, -1), 1)
            let y = min(max(data.acceleration.y, -1), 1)
            self.web.evaluateJavaScript("window.__onTilt&&window.__onTilt(\(x),\(y))", completionHandler: nil)
        }
    }
    override func viewWillDisappear(_ a: Bool) { super.viewWillDisappear(a); motion.stopAccelerometerUpdates() }
}

extension UIColor {
    convenience init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var rgb: UInt64 = 0
        Scanner(string: h).scanHexInt64(&rgb)
        self.init(red: CGFloat((rgb >> 16) & 0xFF)/255,
                  green: CGFloat((rgb >> 8) & 0xFF)/255,
                  blue: CGFloat(rgb & 0xFF)/255, alpha: 1)
    }
}
