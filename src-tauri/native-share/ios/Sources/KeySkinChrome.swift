import Tauri
import UIKit
import WebKit

private class ChromeOverlay: UIView {
    weak var bar: UITabBar?
    weak var navigation: UINavigationBar?
    weak var navigationContainer: UIView?
    let actions = UIView()

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, bounds.contains(point) else { return nil }
        if let bar = bar, !bar.isHidden,
           let hit = bar.hitTest(convert(point, to: bar), with: event) { return hit }
        if let navigation, navigationContainer?.isHidden == false, navigation.window != nil,
           navigation.bounds.contains(navigation.convert(point, from: self)),
           let hit = navigation.hitTest(convert(point, to: navigation), with: event) { return hit }
        let hit = actions.hitTest(convert(point, to: actions), with: event)
        return hit === actions ? nil : hit
    }
}

@available(iOS 26.0, *)
@MainActor
private func configureGlass(_ button: UIButton, _ item: ChromeItem, image: UIImage?, shared: Bool = false) {
    var configuration: UIButton.Configuration
    if shared { configuration = .plain() }
    else { configuration = item.primary ? .prominentGlass() : .glass() }
    configuration.cornerStyle = .capsule
    configuration.title = item.title.isEmpty ? nil : item.title
    configuration.image = image
    configuration.imagePadding = item.title.isEmpty ? 0 : 5
    configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
    configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
        var outgoing = incoming
        outgoing.font = UIFont.preferredFont(forTextStyle: .body)
        return outgoing
    }
    configuration.titleLineBreakMode = .byTruncatingTail
    if item.id == "skin-state-control" {
        configuration.imagePlacement = .trailing
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
    }
    if item.primary {
        configuration.baseBackgroundColor = .systemBlue
    } else if item.selected {
        configuration.baseForegroundColor = .systemBlue
    } else if shared { configuration.baseForegroundColor = .label }
    configuration.showsActivityIndicator = item.busy
    button.configuration = configuration
    button.titleLabel?.numberOfLines = 1
    button.titleLabel?.adjustsFontSizeToFitWidth = true
    button.titleLabel?.minimumScaleFactor = 0.8
    button.isEnabled = item.enabled && !item.busy
    button.isSelected = item.selected
    button.accessibilityLabel = item.label
    button.accessibilityTraits = item.selected ? [.button, .selected] : .button
    if !button.isEnabled { button.accessibilityTraits.insert(.notEnabled) }
}

@available(iOS 26.0, *)
private final class ActionSlot: UIView {
    let button = UIButton(type: .system)
    var item: ChromeItem?
    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@available(iOS 26.0, *)
private final class GlassActionGroup: UIView {
    let glass: UIVisualEffectView

    override init(frame: CGRect) {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        glass = UIVisualEffectView(effect: effect)
        super.init(frame: frame)
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func position(in frame: CGRect) {
        self.frame = frame
        glass.frame = bounds.insetBy(dx: min(2, bounds.width / 8), dy: min(6, bounds.height / 6))
        glass.layoutIfNeeded()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, bounds.contains(point) else { return nil }
        for slot in glass.contentView.subviews.reversed() {
            if let hit = slot.hitTest(convert(point, to: slot), with: event) { return hit }
        }
        return nil
    }
}

@available(iOS 26.0, *)
private final class ChromeController: NSObject, UITabBarControllerDelegate, UIAdaptivePresentationControllerDelegate {
    private let overlay = ChromeOverlay()
    private let tabController = UITabBarController()
    private let navigation = EditorNavigationController()
    private let project = ProjectPanel()
    private var controllers: [String: UIViewController] = [:]
    private var slots: [String: ActionSlot] = [:]
    private var groups: [String: GlassActionGroup] = [:]
    private var icons: [String: UIImage] = [:]
    private var events: Channel?
    private weak var webview: WKWebView?
    private weak var presenter: UIViewController?
    private var scale: CGFloat = 1
    private var origin: CGPoint = .zero
    private var projectState: ProjectSnapshot?
    private var projectController: UINavigationController?
    private var projectRequested = false
    private var projectDismissed = false
    private var pendingProjectEvent: ChromeEvent?
    private var animatePanel = true
    private var latestActions: [ChromeAction] = []
    private var navigationHeight: CGFloat?

    init(parent: UIViewController, webview: WKWebView) {
        self.webview = webview
        presenter = parent
        super.init()
        overlay.frame = parent.view.bounds
        overlay.isHidden = true
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tabController.traitOverrides.horizontalSizeClass = .compact
        tabController.delegate = self
        configureTabAppearance()
        for child in [tabController, navigation] as [UIViewController] {
            parent.addChild(child)
            child.view.frame = overlay.bounds
            child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            child.view.backgroundColor = .clear
            overlay.addSubview(child.view)
            child.didMove(toParent: parent)
        }
        overlay.bar = tabController.tabBar
        overlay.navigation = navigation.navigationBar
        overlay.navigationContainer = navigation.view
        overlay.actions.frame = overlay.bounds
        overlay.actions.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.insertSubview(overlay.actions, belowSubview: navigation.view)
        navigation.send = { [weak self] event in self?.send(event) }
        navigation.layoutChanged = { [weak self] in self?.reportNavigationLayout() }
        project.send = { [weak self] event in
            guard let self else { return }
            let staysOpen = event.kind == "segment" || event.kind == "search" || event.id == "source-file-search-toggle"
                || self.projectState?.rows.contains(where: { $0.item.id == event.id && $0.heading }) == true
            if staysOpen { self.send(event) }
            else {
                // Dismiss exactly one UIKit presentation before handing control back to the editor.
                self.pendingProjectEvent = event
                self.projectDismissed = true
                self.reconcileProject()
            }
        }
        parent.view.addSubview(overlay)
    }

    private func configureTabAppearance() {
        let bar = tabController.tabBar
        // Retain UIKit's glass/background. Configure the actual item states, not just inherited tint.
        let appearance = (bar.standardAppearance.copy() as? UITabBarAppearance) ?? UITabBarAppearance()
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.iconColor = .secondaryLabel
            layout.normal.titleTextAttributes = [.foregroundColor: UIColor.secondaryLabel]
            layout.selected.iconColor = .systemBlue
            layout.selected.titleTextAttributes = [.foregroundColor: UIColor.systemBlue]
            layout.disabled.iconColor = .tertiaryLabel
            layout.disabled.titleTextAttributes = [.foregroundColor: UIColor.tertiaryLabel]
        }
        bar.standardAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.tintColor = .systemBlue
        bar.unselectedItemTintColor = .secondaryLabel
    }

    private func send(_ event: ChromeEvent) { try? events?.send(event) }

    private func reportNavigationLayout() {
        guard !overlay.isHidden, !navigation.view.isHidden, let webview, scale > 0 else { return }
        let height = webview.convert(navigation.navigationBar.bounds, from: navigation.navigationBar).maxY / scale
        guard height > 0, navigationHeight != height else { return }
        navigationHeight = height
        send(ChromeEvent(kind: "layout", id: "editor", y: height))
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        guard projectController == nil, let id = controllers.first(where: { $0.value === viewController })?.key,
              viewController.tabBarItem.isEnabled else { return false }
        send(ChromeEvent(kind: "tab", id: id))
        return false
    }

    func dismiss() {
        overlay.isHidden = true
        projectRequested = false
        pendingProjectEvent = nil
        animatePanel = false
        navigationHeight = nil
        reconcileProject()
    }

    func detach() {
        dismiss()
        for child in [tabController, navigation] as [UIViewController] {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        overlay.removeFromSuperview()
    }

    func apply(_ snapshot: ChromeSnapshot, events: Channel?) -> Bool {
        if let events { self.events = events; navigationHeight = nil }
        guard self.events != nil, let webview, let window = webview.window, overlay.window === window,
              snapshot.width > 0, snapshot.height > 0 else { dismiss(); return false }
        let viewport = overlay.convert(webview.bounds, from: webview)
        guard viewport.width > 0, viewport.height > 0 else { dismiss(); return false }
        scale = viewport.width / snapshot.width
        origin = viewport.origin
        overlay.overrideUserInterfaceStyle = snapshot.dark ? .dark : .light
        tabController.overrideUserInterfaceStyle = overlay.overrideUserInterfaceStyle
        navigation.overrideUserInterfaceStyle = overlay.overrideUserInterfaceStyle
        for (key, value) in snapshot.icons where icons[key] == nil {
            if let data = Data(base64Encoded: value), let image = UIImage(data: data) {
                let size = CGSize(width: 16, height: 16)
                icons[key] = UIGraphicsImageRenderer(size: size).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }.withRenderingMode(.alwaysTemplate)
            }
        }
        guard snapshot.actions.allSatisfy({ action in
            !action.item.title.isEmpty || action.item.busy || action.item.icon.flatMap { icons[$0] } != nil
        }) else { dismiss(); return false }
        let next = snapshot.tabs.enumerated().map { index, item -> UIViewController in
            let controller = controllers[item.id] ?? UIViewController()
            if controllers[item.id] == nil {
                controller.view.backgroundColor = .clear
                let symbol = ["home": "house", "edit": "slider.horizontal.3", "resources": "square.3.layers.3d",
                              "ai": "sparkles", "settings": "gearshape"][item.id]
                let image = symbol.flatMap { UIImage(systemName: $0) }?.withRenderingMode(.alwaysTemplate)
                controller.tabBarItem = UITabBarItem(title: item.title, image: image, selectedImage: image)
                controller.tabBarItem.accessibilityIdentifier = "keyskin-tab-\(item.id)"
                controllers[item.id] = controller
            }
            controller.tabBarItem.tag = index
            controller.tabBarItem.isEnabled = item.selected || item.enabled
            return controller
        }
        let existing = tabController.viewControllers ?? []
        if existing.count != next.count || !zip(existing, next).allSatisfy({ $0.0 === $0.1 }) {
            tabController.setViewControllers(next, animated: false)
        }
        if let index = snapshot.tabs.firstIndex(where: { $0.selected }), tabController.selectedViewController !== next[index] {
            tabController.selectedViewController = next[index]
        }
        // Web modal transitions can dim the host tint. Once no modal owns focus, restore active tab tint.
        tabController.tabBar.tintAdjustmentMode = snapshot.otherModal || snapshot.project != nil ? .automatic : .normal
        tabController.tabBar.isHidden = !snapshot.showTabs
        tabController.tabBar.accessibilityIdentifier = "keyskin-native-tab-bar"
        navigation.view.isHidden = snapshot.editor == nil || snapshot.otherModal
        if let editor = snapshot.editor { navigation.apply(editor) }
        animatePanel = !snapshot.reduceMotion && !UIAccessibility.isReduceMotionEnabled && !snapshot.otherModal
        if snapshot.project == nil { projectDismissed = false }
        projectRequested = snapshot.project != nil && !snapshot.otherModal
        if let state = snapshot.project, state != projectState { project.apply(state) }
        projectState = snapshot.project
        projectController?.overrideUserInterfaceStyle = overlay.overrideUserInterfaceStyle
        latestActions = snapshot.actions
        overlay.actions.isHidden = snapshot.otherModal
        // Background controls stay mounted throughout the system sheet transition.
        if projectController == nil && !projectRequested { applyActions(snapshot.actions) }
        overlay.isHidden = false
        navigation.view.layoutIfNeeded()
        reportNavigationLayout()
        reconcileProject()
        return true
    }

    private func reconcileProject() {
        if let current = projectController {
            if projectRequested && !projectDismissed { return }
            guard !current.isBeingPresented, !current.isBeingDismissed else { return }
            current.dismiss(animated: animatePanel) { [weak self, weak current] in
                if let current { self?.finishProject(current) }
            }
            return
        }
        if var event = pendingProjectEvent {
            pendingProjectEvent = nil
            event.dismissed = true
            send(event)
        }
        guard projectRequested, !projectDismissed, let presenter, presenter.presentedViewController == nil else { return }
        let content = UIViewController()
        content.view = project
        content.navigationItem.title = "项目"
        content.navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "xmark"), primaryAction: UIAction { [weak self] _ in
            self?.project.send?(ChromeEvent(kind: "project", id: "close"))
        })
        content.navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "plus"), primaryAction: UIAction { [weak self] _ in
            self?.project.send?(ChromeEvent(kind: "project", id: "new"))
        })
        content.navigationItem.leftBarButtonItem?.accessibilityLabel = "关闭项目"
        content.navigationItem.rightBarButtonItem?.accessibilityLabel = "新建皮肤"
        let controller = UINavigationController(rootViewController: content)
        controller.modalPresentationStyle = .pageSheet
        controller.overrideUserInterfaceStyle = overlay.overrideUserInterfaceStyle
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        controller.presentationController?.delegate = self
        projectController = controller
        presenter.present(controller, animated: animatePanel) { [weak self] in self?.reconcileProject() }
    }

    private func finishProject(_ controller: UIViewController) {
        guard projectController === controller else { return }
        projectController?.topViewController?.view = nil
        projectController = nil
        if !projectRequested { applyActions(latestActions) }
        reconcileProject()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === projectController else { return }
        projectDismissed = true
        if pendingProjectEvent == nil { pendingProjectEvent = ChromeEvent(kind: "project", id: "close") }
        finishProject(presentationController.presentedViewController)
    }
    private func applyActions(_ visible: [ChromeAction]) {
        let ids = Set(visible.map { $0.item.id })
        for id in Array(slots.keys) where !ids.contains(id) { slots.removeValue(forKey: id)?.removeFromSuperview() }
        var groupFrames: [String: CGRect] = [:]
        for action in visible {
            guard let group = action.group else { continue }
            let frame = action.clip.frame(origin: origin, scale: scale)
            groupFrames[group] = groupFrames[group]?.union(frame) ?? frame
        }
        for id in Array(groups.keys) where groupFrames[id] == nil { groups.removeValue(forKey: id)?.removeFromSuperview() }
        for (id, frame) in groupFrames {
            let group = groups[id] ?? GlassActionGroup(frame: .zero)
            if group.superview == nil {
                groups[id] = group
                overlay.actions.insertSubview(group, at: 0)
            }
            UIView.performWithoutAnimation { group.position(in: frame) }
        }
        for action in visible {
            let item = action.item
            let slot = slots[item.id] ?? ActionSlot(frame: .zero)
            let button = slot.button
            let group = action.group.flatMap { groups[$0] }
            let parent = group?.glass.contentView ?? overlay.actions
            if slot.superview == nil {
                button.accessibilityIdentifier = "keyskin-native-\(item.id)"
                button.addTarget(self, action: #selector(activate(_:event:)), for: .primaryActionTriggered)
                button.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
                slots[item.id] = slot
                parent.addSubview(slot)
            }
            let frame = action.box.frame(origin: origin, scale: scale)
            let clip = action.clip.frame(origin: origin, scale: scale)
            UIView.performWithoutAnimation {
                slot.frame = parent.convert(clip, from: overlay.actions)
                slot.clipsToBounds = clip != frame
                let buttonFrame = frame.offsetBy(dx: -clip.minX, dy: -clip.minY)
                button.frame = buttonFrame
            }
            slot.isUserInteractionEnabled = action.webInput != true
            slot.accessibilityElementsHidden = action.webInput == true
            if slot.item != item {
                configureGlass(button, item, image: item.icon.flatMap { icons[$0] }, shared: group != nil)
                slot.item = item
            }
        }
    }

    @objc private func activate(_ sender: UIButton, event: UIEvent?) {
        guard let slot = sender.superview as? ActionSlot, let id = slot.item?.id else { return }
        let touch = event?.allTouches?.first
        let point = touch?.location(in: overlay) ?? slot.convert(CGPoint(x: slot.bounds.midX, y: slot.bounds.midY), to: overlay)
        send(ChromeEvent(kind: "action", id: id, x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale, taps: touch?.tapCount))
    }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .changed, let view = gesture.view,
              let slot = view.superview as? ActionSlot, let id = slot.item?.id else { return }
        let delta = gesture.translation(in: overlay)
        gesture.setTranslation(.zero, in: overlay)
        send(ChromeEvent(kind: "pan", id: id, x: delta.x / scale, y: delta.y / scale))
    }
}

private final class KeySkinChromePlugin: Plugin {
    private weak var webview: WKWebView?
    private var chrome: AnyObject?
    private var dismissedThrough: [String: Int] = [:]
    private var lastApplied: (session: String, sequence: Int)?

    @objc override func load(webview: WKWebView) {
        DispatchQueue.main.async {
            if #available(iOS 26.0, *) {
                self.webview?.configuration.userContentController.removeScriptMessageHandler(forName: "keyskinDismissChrome")
                (self.chrome as? ChromeController)?.detach()
                self.chrome = nil
                self.dismissedThrough.removeAll()
                self.lastApplied = nil
                webview.configuration.userContentController.add(self, name: "keyskinDismissChrome")
            }
            self.webview = webview
        }
    }

    @objc func syncChrome(_ invoke: Invoke) throws {
        guard #available(iOS 26.0, *) else { invoke.resolve(false); return }
        let args = try invoke.parseArgs(ChromeArgs.self)
        DispatchQueue.main.async {
            guard args.snapshot.sequence > (self.dismissedThrough[args.snapshot.session] ?? 0) else {
                invoke.reject("WebView released this snapshot")
                return
            }
            if let applied = self.lastApplied, applied.session == args.snapshot.session, applied.sequence >= args.snapshot.sequence {
                invoke.reject("A newer snapshot is already active")
                return
            }
            guard let parent = self.manager.viewController, let webview = self.webview else {
                (self.chrome as? ChromeController)?.dismiss()
                invoke.reject("WebView is unavailable")
                return
            }
            let controller = self.chrome as? ChromeController ?? ChromeController(parent: parent, webview: webview)
            self.chrome = controller
            if controller.apply(args.snapshot, events: args.events) {
                self.lastApplied = (args.snapshot.session, args.snapshot.sequence)
                invoke.resolve(true)
            } else {
                invoke.reject("Native chrome could not present this snapshot")
            }
        }
    }
}

extension KeySkinChromePlugin: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard #available(iOS 26.0, *), message.frameInfo.isMainFrame, message.webView === webview,
              let data = message.body as? [String: Any], let session = data["session"] as? String,
              let sequence = data["sequence"] as? Int else { return }
        dismissedThrough[session] = max(sequence, dismissedThrough[session] ?? 0)
        guard let applied = lastApplied, applied.session == session, applied.sequence <= sequence else { return }
        (chrome as? ChromeController)?.dismiss()
    }
}

@_cdecl("init_keyskin_chrome")
func initKeySkinChrome() -> Plugin { KeySkinChromePlugin() }
