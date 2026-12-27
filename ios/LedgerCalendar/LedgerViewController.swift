import UIKit
import UniformTypeIdentifiers
import WebKit

/// 底部的四个标签。图标用系统的 SF Symbols
private enum LedgerSection: String, CaseIterable {
    case calendar, holdings, records, insight

    var title: String {
        switch self {
        case .calendar: return "日历"
        case .holdings: return "持仓"
        case .records: return "流水"
        case .insight: return "解读"
        }
    }

    var symbol: String {
        switch self {
        case .calendar: return "calendar"
        case .holdings: return "chart.pie"
        case .records: return "list.bullet"
        case .insight: return "chart.line.uptrend.xyaxis"
        }
    }
}

/// 配色由网页里的设置决定，这里存着按钮、标签栏和页面底色，下次打开直接用
@MainActor
private enum Theme {
    private static let key = "themeColors"
    /// 依次为：强调色浅、强调色深、页面底色浅、页面底色深
    private(set) static var colors = UserDefaults.standard.stringArray(forKey: key) ?? ["#a3645e", "#ad6e67", "#f6f3f1", "#000000"]

    static var accent: UIColor { pair(0) }
    static var page: UIColor { pair(2) }

    /// 有变化才返回 true
    static func set(_ new: [String]) -> Bool {
        guard new.count == 4, new != colors else { return false }
        colors = new
        UserDefaults.standard.set(new, forKey: key)
        return true
    }

    private static func pair(_ index: Int) -> UIColor {
        guard colors.count == 4 else { return .systemGray }
        let light = color(colors[index]), dark = color(colors[index + 1])
        return UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }

    private static func color(_ hex: String) -> UIColor {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x808080
        return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

/// 放网页的空页面。整个 App 只有一个网页，显示到哪一页就放进哪一页
private class WebPage: UIViewController {
    /// 网页去了下一页时，这一页上盖着的定格画面
    private(set) var cover: UIView?

    init() { super.init(nibName: nil, bundle: nil) }

    required init?(coder: NSCoder) { fatalError("不使用 storyboard") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.page
        navigationItem.backButtonDisplayMode = .minimal
    }

    /// 网页铺满整页，从导航栏和标签栏的玻璃底下滑过；上下留白由系统按栏的高度自动加
    func mount(_ web: WKWebView) {
        guard web.superview !== view else { return }
        view.insertSubview(web, at: 0)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.topAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        setContentScrollView(web.scrollView)
    }

    /// 把现在的样子定格盖在网页上，这样网页换内容时看不出来，返回时也能看到原来的页面。
    /// 原生按钮直接挪到定格画面上，避免玻璃效果截不全
    func freeze(_ web: WKWebView, _ controls: NativeControls) async {
        thaw(animated: false)
        web.scrollView.setContentOffset(web.scrollView.contentOffset, animated: false)
        let holder = UIView(frame: view.bounds)
        holder.isUserInteractionEnabled = false
        holder.clipsToBounds = true
        view.addSubview(holder)
        cover = holder
        controls.move(to: holder, from: web.scrollView)
        // 等两帧，让屏幕上的网页层里不再有原生按钮
        try? await Task.sleep(nanoseconds: 35_000_000)
        guard cover === holder, let picture = web.snapshotView(afterScreenUpdates: false) else { return }
        picture.frame = web.frame
        holder.backgroundColor = Theme.page
        holder.insertSubview(picture, at: 0)
    }

    func thaw(animated: Bool, duration: TimeInterval = 0.15) {
        guard let old = cover else { return }
        cover = nil
        guard animated else { return old.removeFromSuperview() }
        UIView.animate(withDuration: duration, animations: { old.alpha = 0 }, completion: { _ in old.removeFromSuperview() })
    }
}

/// 一个标签的首页
private final class TabPage: WebPage {
    let section: LedgerSection

    init(section: LedgerSection) {
        self.section = section
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("不使用 storyboard") }
}

/// 产品详情、表单这类子页面，由系统导航推入和滑回
private final class SubPage: WebPage {
    private var incoming: WKWebView?

    init(web: WKWebView) {
        incoming = web
        super.init()
        hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder) { fatalError("不使用 storyboard") }

    /// 等页面进了窗口、滑入动画即将开始时，再把网页接过来，网页才不会闪白。只接一次
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if let web = incoming { mount(web) }
        incoming = nil
    }
}

/// 网页里一个控件的位置和内容
private struct ControlSpec: Equatable {
    enum Kind: String { case button, menu, seg }
    let key: String
    let kind: Kind
    let frame: CGRect
    let title: String
    let label: String
    let items: [String]
    let selected: Int
    let isPrimary: Bool
    let isDanger: Bool
    let isEnabled: Bool

    init?(_ d: [String: Any]) {
        func number(_ k: String) -> CGFloat { CGFloat((d[k] as? NSNumber)?.doubleValue ?? 0) }
        guard let key = d["key"] as? String, let kind = Kind(rawValue: d["kind"] as? String ?? "") else { return nil }
        self.key = key
        self.kind = kind
        frame = CGRect(x: number("x"), y: number("y"), width: number("w"), height: number("h"))
        title = d["title"] as? String ?? ""
        label = d["label"] as? String ?? ""
        items = d["items"] as? [String] ?? []
        selected = (d["selected"] as? NSNumber)?.intValue ?? -1
        isPrimary = d["primary"] as? Bool ?? false
        isDanger = d["danger"] as? Bool ?? false
        isEnabled = d["enabled"] as? Bool ?? true
    }
}

/// 把系统的按钮、菜单和分段控件盖在网页预留的位置上，跟着页面一起滚动。iOS 26 起为 Liquid Glass
@MainActor
private final class NativeControls {
    private var shown: [String: (spec: ControlSpec, view: UIControl)] = [:]
    private let onTap: (String, Int) -> Void

    init(onTap: @escaping (String, Int) -> Void) { self.onTap = onTap }

    func removeAll() {
        for item in shown.values { item.view.removeFromSuperview() }
        shown = [:]
    }

    /// 换配色后重新上色
    func retint() {
        for item in shown.values { update(item.view, item.spec) }
    }

    /// 把现在的控件原位挪到另一个视图上，不再管它们
    func move(to holder: UIView, from scrollView: UIScrollView) {
        for item in shown.values {
            let frame = holder.convert(item.view.frame, from: scrollView)
            holder.addSubview(item.view)
            item.view.frame = frame
        }
        shown = [:]
    }

    func apply(_ specs: [ControlSpec], in scrollView: UIScrollView) {
        let keys = Set(specs.map { $0.key })
        for (key, item) in shown where !keys.contains(key) {
            item.view.removeFromSuperview()
            shown[key] = nil
        }
        for spec in specs {
            if let old = shown[spec.key], old.spec.kind == spec.kind, spec.kind != .seg || old.spec.items == spec.items {
                if old.view.frame != spec.frame { old.view.frame = spec.frame }
                if old.spec != spec { update(old.view, spec) }
                shown[spec.key] = (spec, old.view)
            } else {
                shown[spec.key]?.view.removeFromSuperview()
                let view = make(spec)
                view.frame = spec.frame
                view.maximumContentSizeCategory = .large
                update(view, spec)
                scrollView.addSubview(view)
                shown[spec.key] = (spec, view)
            }
        }
    }

    private func make(_ spec: ControlSpec) -> UIControl {
        let key = spec.key
        switch spec.kind {
        case .seg:
            let seg = UISegmentedControl(items: spec.items)
            seg.addAction(UIAction { [weak self, weak seg] _ in
                if let seg { self?.onTap(key, seg.selectedSegmentIndex) }
            }, for: .valueChanged)
            return seg
        case .button:
            let button = UIButton(type: .system)
            button.addAction(UIAction { [weak self] _ in self?.onTap(key, 0) }, for: .touchUpInside)
            return button
        case .menu:
            let button = UIButton(type: .system)
            button.showsMenuAsPrimaryAction = true
            return button
        }
    }

    private func update(_ view: UIControl, _ spec: ControlSpec) {
        view.isEnabled = spec.isEnabled
        view.accessibilityLabel = spec.label.isEmpty ? nil : spec.label
        if let seg = view as? UISegmentedControl {
            if seg.selectedSegmentIndex != spec.selected { seg.selectedSegmentIndex = spec.selected }
            return
        }
        guard let button = view as? UIButton else { return }
        var config: UIButton.Configuration
        if #available(iOS 26.0, *) {
            config = spec.isPrimary ? .prominentGlass() : .glass()
        } else {
            config = spec.isPrimary ? .borderedProminent() : .gray()
        }
        config.buttonSize = spec.isPrimary ? .large : .small
        config.cornerStyle = .capsule
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        config.baseForegroundColor = spec.isPrimary ? .white : spec.isDanger ? .systemRed : .label
        button.tintColor = Theme.accent

        if spec.kind == .menu {
            config.title = spec.items.indices.contains(spec.selected) ? spec.items[spec.selected] : ""
            config.image = UIImage(systemName: "chevron.up.chevron.down")
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(scale: .small)
            config.imagePlacement = .trailing
            config.imagePadding = 8
            config.contentInsets.leading = 16
            config.contentInsets.trailing = 14
            button.contentHorizontalAlignment = .fill
            let key = spec.key
            button.menu = UIMenu(title: "", options: .singleSelection, children: spec.items.enumerated().map { index, title in
                UIAction(title: title, state: index == spec.selected ? .on : .off) { [weak self] _ in self?.onTap(key, index) }
            })
            button.accessibilityValue = config.title
        } else {
            config.title = spec.title
        }
        button.configuration = config
    }
}

/// 主界面：标签栏和导航栏是系统原生控件（iOS 26 起为 Liquid Glass），网页负责内容和计算，
/// 这里还负责存账本、联网查净值、导入导出
final class LedgerViewController: UITabBarController {
    private var webView: WKWebView?
    private var store: LedgerStore?
    private let bank = BankClient()
    private var pages: [TabPage] = []
    private lazy var controls = NativeControls { [weak self] key, index in
        guard let data = try? JSONSerialization.data(withJSONObject: [key, index] as [Any]),
              let args = String(data: data, encoding: .utf8) else { return }
        self?.run("ios.ctl(...\(args))")
    }
    private var isHiddenAmount = false
    /// 刚换过配色：返回时下面那页的定格画面还是旧颜色，淡出放慢一点
    private var themeChanged = false

    override func viewDidLoad() {
        super.viewDidLoad()
        store = try? LedgerStore.standard()
        view.backgroundColor = Theme.page
        delegate = self
        tabBar.tintColor = Theme.accent

        pages = LedgerSection.allCases.map { TabPage(section: $0) }
        viewControllers = pages.map { page in
            let nav = UINavigationController(rootViewController: page)
            nav.navigationBar.tintColor = .label
            nav.delegate = self
            // 只从屏幕左边缘右滑返回；整页都能滑的话，会和在曲线上左右拖动看数冲突
            if #available(iOS 26.0, *) { nav.interactiveContentPopGestureRecognizer?.isEnabled = false }
            nav.tabBarItem = UITabBarItem(title: page.section.title, image: UIImage(systemName: page.section.symbol), selectedImage: nil)
            return nav
        }

        let web = makeWebView()
        webView = web
        pages[0].mount(web)
        updateBars()
        web.load(URLRequest(url: PageHandler.page))
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(PageHandler(), forURLScheme: PageHandler.scheme)
        config.userContentController.addScriptMessageHandler(BridgeProxy(self), contentWorld: .page, name: "ledger")

        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.allowsLinkPreview = false
        web.isOpaque = false
        web.backgroundColor = Theme.page
        web.underPageBackgroundColor = Theme.page
        web.scrollView.keyboardDismissMode = .interactive
        web.translatesAutoresizingMaskIntoConstraints = false
        #if DEBUG
        web.isInspectable = true
        #endif
        return web
    }

    private func run(_ script: String) {
        webView?.evaluateJavaScript("window.ios&&" + script, completionHandler: nil)
    }

    // MARK: 导航栏

    private var currentPage: TabPage? { pages.indices.contains(selectedIndex) ? pages[selectedIndex] : pages.first }

    private func updateBars() {
        guard let page = currentPage else { return }
        let item = page.navigationItem
        item.title = page.section.title
        item.setLeftBarButtonItems([
            button(isHiddenAmount ? "eye.slash" : "eye", isHiddenAmount ? "显示金额" : "隐藏金额") { $0.run("ios.eye()") }
        ], animated: false)
        if item.rightBarButtonItems?.isEmpty ?? true {
            item.setRightBarButtonItems([addButton(), button("gearshape", "设置") { $0.run("ios.open('set')") }], animated: false)
        }
    }

    private func button(_ symbol: String, _ label: String, _ tap: @escaping (LedgerViewController) -> Void) -> UIBarButtonItem {
        let action = UIAction { [weak self] _ in
            if let self { tap(self) }
        }
        let item = UIBarButtonItem(title: nil, image: UIImage(systemName: symbol), primaryAction: action, menu: nil)
        item.accessibilityLabel = label
        return item
    }

    /// 右上角加号：系统菜单，选怎么记
    private func addButton() -> UIBarButtonItem {
        func entry(_ title: String, _ subtitle: String, _ symbol: String, _ form: String) -> UIAction {
            UIAction(title: title, subtitle: subtitle, image: UIImage(systemName: symbol)) { [weak self] _ in self?.run("ios.open('\(form)')") }
        }
        let menu = UIMenu(title: "", children: [
            entry("按持仓反推", "抄金额和收益，自动算成本", "wand.and.stars", "infer"),
            entry("买入", "填代码、日期和金额", "plus.circle", "buy"),
            entry("赎回", "填到账金额", "minus.circle", "sell")
        ])
        let item = UIBarButtonItem(title: nil, image: UIImage(systemName: "plus"), primaryAction: nil, menu: menu)
        item.accessibilityLabel = "记一笔"
        if #available(iOS 26.0, *) {
            item.style = .prominent
            item.tintColor = Theme.accent
        }
        return item
    }

    private func pageChanged(view name: String, hide: Bool, initial: Bool) {
        // 网页重新载入后会回到日历，标签和子页面跟着回去
        if initial, let web = webView {
            if let index = pages.firstIndex(where: { $0.section.rawValue == name }), index != selectedIndex { selectedIndex = index }
            for page in pages {
                page.thaw(animated: false)
                page.navigationController?.popToRootViewController(animated: false)
            }
            currentPage?.mount(web)
        }
        isHiddenAmount = hide
        updateBars()
    }

    private func applyTheme(_ colors: [String]) {
        guard Theme.set(colors) else { return }
        view.backgroundColor = Theme.page
        tabBar.tintColor = Theme.accent
        webView?.backgroundColor = Theme.page
        webView?.underPageBackgroundColor = Theme.page
        for page in pages {
            for shown in page.navigationController?.viewControllers ?? [page] { shown.view.backgroundColor = Theme.page }
            page.navigationItem.rightBarButtonItems = nil
        }
        controls.retint()
        updateBars()
        themeChanged = true
    }

    // MARK: 子页面

    private var currentNav: UINavigationController? { currentPage?.navigationController }

    /// 把网页推到新的一页，等滑入动画结束
    private func pushSubPage() async {
        guard let nav = currentNav, let web = webView else { return }
        nav.pushViewController(SubPage(web: web), animated: true)
        guard let moving = nav.transitionCoordinator else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            if !moving.animate(alongsideTransition: nil, completion: { _ in done.resume() }) { done.resume() }
        }
    }

    // MARK: 网页发来的请求

    fileprivate func handle(_ body: Any) async throws -> Any {
        guard let msg = body as? [String: Any], let action = msg["action"] as? String else { throw LedgerError("请求不对") }
        func arg(_ key: String) -> String { msg[key] as? String ?? "" }
        if action == "ui" {
            applyTheme(msg["colors"] as? [String] ?? [])
            pageChanged(view: arg("view"), hide: msg["hide"] as? Bool ?? false, initial: msg["initial"] as? Bool ?? false)
            return true
        }
        if action == "controls" {
            guard let web = webView else { return false }
            let list = msg["items"] as? [[String: Any]] ?? []
            controls.apply(list.compactMap { ControlSpec($0) }, in: web.scrollView)
            return true
        }
        switch action {
        case "snap":
            if let web = webView, let page = currentNav?.topViewController as? WebPage { await page.freeze(web, controls) }
            return true
        case "unsnap", "shown":
            (currentNav?.topViewController as? WebPage)?.thaw(animated: action == "shown", duration: themeChanged ? 0.35 : 0.15)
            themeChanged = false
            return true
        case "push":
            await pushSubPage()
            return true
        case "pop":
            guard let nav = currentNav, nav.viewControllers.count > 1 else { throw LedgerError("已经在首页") }
            nav.view.endEditing(true)
            nav.popToRootViewController(animated: true)
            return true
        default:
            break
        }
        guard let store else { throw LedgerError("打不开账本，请检查手机剩余空间") }

        switch action {
        case "all":
            return try store.allJSON()
        case "put":
            try store.put(name: arg("name"), json: arg("json"))
            return true
        case "delete":
            try store.delete(name: arg("name"))
            return true
        case "nav":
            return try await text(BankClient.navRequest(code: arg("code"), type: arg("type")), site: "招行")
        case "info":
            return try await text(BankClient.infoRequest(code: arg("code")), site: "招行")
        case "curves":
            // 编码可能是 UTF-8 或 GB18030，原样交给网页判断
            return try await bank.send(BankClient.curvesRequest(from: arg("a"), to: arg("b")), site: "中债网站").base64EncodedString()
        case "share":
            try share(data: Data(arg("text").utf8), name: arg("filename"))
            return true
        case "shareImage":
            guard let image = Data(base64Encoded: arg("base64")), !image.isEmpty else { throw LedgerError("图片没有生成好，请再试一次") }
            try share(data: image, name: arg("filename"))
            return true
        case "backup":
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.dateFormat = "yyyy-MM-dd"
            try share(data: store.backup(), name: "理财账本备份_\(day.string(from: Date())).json")
            return true
        case "import":
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: true)
            picker.allowsMultipleSelection = true
            picker.delegate = self
            present(picker, animated: true)
            return true
        default:
            throw LedgerError("没有这个功能")
        }
    }

    private func text(_ request: URLRequest, site: String) async throws -> String {
        guard let s = String(data: try await bank.send(request, site: site), encoding: .utf8) else { throw LedgerError("\(site)返回的内容看不懂") }
        return s
    }

    // MARK: 导出与导入

    private func share(data: Data, name: String) throws {
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
        try data.write(to: url, options: .atomic)
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
        present(sheet, animated: true)
    }

    private func importFiles(_ urls: [URL]) {
        do {
            var docs: [String: String] = [:]
            for url in urls {
                docs.merge(try LedgerStore.parse(fileName: url.lastPathComponent, data: Data(contentsOf: url))) { $1 }
            }
            let products = docs.keys.filter { $0.hasPrefix("products__") }.count
            let ask = UIAlertController(title: "导入 \(products) 只产品？", message: "代码相同的产品会被文件里的记录覆盖，其他记录不变。", preferredStyle: .alert)
            ask.addAction(UIAlertAction(title: "取消", style: .cancel))
            ask.addAction(UIAlertAction(title: "导入", style: .default) { [weak self] _ in self?.write(docs) })
            present(ask, animated: true)
        } catch {
            tell("没有导入", error.localizedDescription)
        }
    }

    private func write(_ docs: [String: String]) {
        do {
            guard let store else { throw LedgerError("打不开账本") }
            for (name, json) in docs { try store.put(name: name, json: json) }
            webView?.load(URLRequest(url: PageHandler.page))
        } catch {
            tell("没有全部导入", error.localizedDescription)
        }
    }

    private func tell(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}

extension LedgerViewController: UITabBarControllerDelegate {
    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        guard let page = currentPage, let web = webView else { return }
        // 换页时先收起上一页的控件，新页面会马上报上自己的
        if web.superview !== page.view { controls.removeAll() }
        page.mount(web)
        updateBars()
        run("ios.tab('\(page.section.rawValue)')")
    }
}

extension LedgerViewController: UINavigationControllerDelegate {
    /// 返回动画走完（点返回、左边缘右滑、保存后自动返回都会到这里）：把网页接回这一页，再让它恢复这一页的内容。
    /// 右滑到一半又松手取消时不会调用
    func navigationController(_ nav: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        guard let page = viewController as? WebPage, let cover = page.cover, let web = webView, web.superview !== page.view else { return }
        controls.removeAll()
        page.mount(web)
        run("ios.popped(\(nav.viewControllers.count - 1))")
        // 网页画好会来通知撤掉定格画面；万一没来，也不能一直盖着
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak page] in
            if let page, page.cover === cover { page.thaw(animated: true) }
        }
    }
}

extension LedgerViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        // 等文件选择器收起来，再弹确认框
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.importFiles(urls) }
    }
}

extension LedgerViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.request.url?.scheme == PageHandler.scheme ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        controls.removeAll()
        webView.load(URLRequest(url: PageHandler.page))
    }
}

/// 转发网页消息；弱引用，避免循环持有
private final class BridgeProxy: NSObject, WKScriptMessageHandlerWithReply {
    private weak var owner: LedgerViewController?
    init(_ owner: LedgerViewController) { self.owner = owner }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.protocol == PageHandler.scheme, let owner else { return (nil, "拒绝访问") }
        do {
            return (try await owner.handle(message.body), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }
}

/// 把打包在 App 里的网页交给 WebView。用固定地址，网页记住的显示设置才不会丢。
private final class PageHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "ledger"
    static let page = URL(string: "ledger://app/")!

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, url.path == "/" || url.path.isEmpty,
              let file = Bundle.main.url(forResource: "index", withExtension: "html"),
              let data = try? Data(contentsOf: file),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": "text/html; charset=utf-8", "Content-Length": String(data.count), "Cache-Control": "no-store"
              ]) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
