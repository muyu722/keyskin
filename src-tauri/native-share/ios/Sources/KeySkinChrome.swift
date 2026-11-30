import Tauri
import UIKit
import WebKit

private struct ChromeItem: Decodable, Equatable {
    let id: String
    let title: String
    let label: String
    let icon: String?
    let enabled: Bool
    let selected: Bool
    let primary: Bool
    let busy: Bool
}

private struct ChromeRect: Decodable, Equatable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat

    func frame(origin: CGPoint, scale: CGFloat) -> CGRect {
        CGRect(x: origin.x + x * scale, y: origin.y + y * scale, width: width * scale, height: height * scale)
    }
}

private struct ChromeAction: Decodable {
    let item: ChromeItem
    let box: ChromeRect
    let clip: ChromeRect
    let group: String?
    let webInput: Bool?
}

private struct ProjectRow: Decodable, Equatable {
    let item: ChromeItem
    let depth: Int
    let heading: Bool
}

private struct ProjectSnapshot: Decodable, Equatable {
    let anchor: ChromeRect?
    let source: String?
    let segment: Int
    let rows: [ProjectRow]
    let tools: [ChromeItem]
    let search: String?
}

private struct MoreRow: Decodable, Equatable {
    let item: ChromeItem
    let heading: Bool
    let detail: String?
    let trailingIcon: String?
    let height: CGFloat
    let separator: Bool
}

private struct MoreLayout: Decodable, Equatable {
    let rowGap: CGFloat
    let inset: CGFloat
    let padding: CGFloat
    let smallPadding: CGFloat
    let titleSize: CGFloat
    let detailSize: CGFloat
    let iconSize: CGFloat
    let minimumRowHeight: CGFloat
    let headerHeight: CGFloat
    let closeSize: CGFloat
    let primary: [UInt8]?
    let secondary: [UInt8]?
    let separator: [UInt8]?
    let disabledOpacity: CGFloat

    func color(_ rgba: [UInt8]?, fallback: UIColor) -> UIColor {
        guard let rgba, rgba.count == 4 else { return fallback }
        return UIColor(red: CGFloat(rgba[0]) / 255, green: CGFloat(rgba[1]) / 255,
                       blue: CGFloat(rgba[2]) / 255, alpha: CGFloat(rgba[3]) / 255)
    }
}

private struct MoreSnapshot: Decodable, Equatable {
    let anchor: ChromeRect
    let source: String?
    let box: ChromeRect
    let layout: MoreLayout
    let rows: [MoreRow]
}

private struct ChromeSnapshot: Decodable {
    let session: String
    let sequence: Int
    let tabs: [ChromeItem]
    let showTabs: Bool
    let dark: Bool
    let width: CGFloat
    let height: CGFloat
    let actions: [ChromeAction]
    let icons: [String: String]
    let project: ProjectSnapshot?
    let more: MoreSnapshot?
    let otherModal: Bool
    let reduceMotion: Bool
}

private struct ChromeArgs: Decodable {
    let snapshot: ChromeSnapshot
    let events: Channel?
}

private struct ChromeEvent: Encodable {
    let kind: String
    let id: String
    var x: CGFloat? = nil
    var y: CGFloat? = nil
    var taps: Int? = nil
}

private class ChromeOverlay: UIView {
    weak var bar: UITabBar?
    let actions = UIView()

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, bounds.contains(point) else { return nil }
        if let bar = bar, !bar.isHidden,
           let hit = bar.hitTest(convert(point, to: bar), with: event) { return hit }
        let hit = actions.hitTest(convert(point, to: actions), with: event)
        return hit === actions ? nil : hit
    }
}

private enum ChromePanel: String {
    case project, more
}

private struct PanelRequest {
    let kind: ChromePanel
    let source: String?
    let anchor: CGRect
    let size: CGSize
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
        outgoing.font = UIFont.systemFont(ofSize: shared ? 13 : 15, weight: .medium)
        return outgoing
    }
    configuration.titleLineBreakMode = .byTruncatingTail
    if item.id == "skin-state-control" {
        configuration.imagePlacement = .trailing
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
    }
    if item.primary {
        configuration.baseBackgroundColor = .systemPurple
    } else if item.selected {
        configuration.baseForegroundColor = .systemPurple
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
    var projectToolbar: UIToolbar?
    var projectBarItem: UIBarButtonItem?
    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@available(iOS 26.0, *)
private final class GlassActionGroup: UIView {
    let glass: UIVisualEffectView
    var historyToolbar: UIToolbar?

    override init(frame: CGRect) {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        glass = UIVisualEffectView(effect: effect)
        super.init(frame: frame)
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func position(in frame: CGRect, compact: Bool) {
        self.frame = frame
        glass.frame = bounds.insetBy(dx: min(compact ? 6 : 2, bounds.width / 8), dy: min(6, bounds.height / 6))
        glass.layoutIfNeeded()
    }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, bounds.contains(point) else { return nil }
        if let toolbar = historyToolbar {
            return toolbar.hitTest(convert(point, to: toolbar), with: event)
        }
        for slot in glass.contentView.subviews.reversed() {
            if let hit = slot.hitTest(convert(point, to: slot), with: event) { return hit }
        }
        return nil
    }
}

@available(iOS 26.0, *)
private final class ChromeController: NSObject, UITabBarControllerDelegate, UIPopoverPresentationControllerDelegate {
    private let overlay = ChromeOverlay()
    private let tabController = UITabBarController()
    private let project = ProjectPanel()
    private let more = MorePanel()
    private var controllers: [String: UIViewController] = [:]
    private var slots: [String: ActionSlot] = [:]
    private var groups: [String: GlassActionGroup] = [:]
    private var icons: [String: UIImage] = [:]
    private var events: Channel?
    private weak var webview: WKWebView?
    private var lastProject: ProjectSnapshot?
    private var lastMoreRows: [MoreRow]?
    private var lastMoreLayout: MoreLayout?
    private var moreHasCloseIcon = false
    private var tabIconKeys: [String: String] = [:]
    private var scale: CGFloat = 1
    private var origin: CGPoint = .zero
    private weak var presenter: UIViewController?
    private var panelRequest: PanelRequest?
    private var presentedPanel: UIViewController?
    private var presentedRequest: PanelRequest?
    private var dismissedPanel: ChromePanel?
    private var pendingPanelEvent: ChromeEvent?
    private var animatePanel = true
    private var lastActions: [ChromeAction] = []

    init(parent: UIViewController, webview: WKWebView) {
        self.webview = webview
        presenter = parent
        super.init()
        overlay.frame = parent.view.bounds
        overlay.isHidden = true
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tabController.traitOverrides.horizontalSizeClass = .compact
        tabController.delegate = self
        parent.addChild(tabController)
        tabController.view.frame = overlay.bounds
        tabController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tabController.view.backgroundColor = .clear
        overlay.addSubview(tabController.view)
        overlay.bar = tabController.tabBar
        tabController.tabBar.tintColor = .systemPurple
        tabController.tabBar.unselectedItemTintColor = .secondaryLabel
        let appearance = tabController.tabBar.standardAppearance
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            for (state, color) in [(layout.selected, UIColor.systemPurple), (layout.normal, .secondaryLabel), (layout.disabled, .tertiaryLabel)] {
                state.iconColor = color
                state.titleTextAttributes[.foregroundColor] = color
            }
        }
        tabController.tabBar.standardAppearance = appearance
        tabController.tabBar.scrollEdgeAppearance = appearance
        tabController.didMove(toParent: parent)
        overlay.actions.frame = overlay.bounds
        overlay.actions.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.addSubview(overlay.actions)
        more.send = { [weak self] event in self?.closePanel(.more, event: event) }
        project.send = { [weak self] event in
            if event.kind == "project" && (event.id == "close" || event.id == "new") {
                self?.closePanel(.project, event: event)
            } else {
                self?.send(event)
            }
        }
        parent.view.addSubview(overlay)
    }

    private func send(_ event: ChromeEvent) { try? events?.send(event) }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        guard let id = controllers.first(where: { $0.value === viewController })?.key,
              viewController.tabBarItem.isEnabled else { return false }
        send(ChromeEvent(kind: "tab", id: id))
        return false
    }

    func dismiss() {
        overlay.isHidden = true
        panelRequest = nil
        pendingPanelEvent = nil
        animatePanel = false
        reconcilePopover()
    }

    func detach() {
        dismiss()
        tabController.willMove(toParent: nil)
        tabController.view.removeFromSuperview()
        tabController.removeFromParent()
        overlay.removeFromSuperview()
    }

    func apply(_ snapshot: ChromeSnapshot, events: Channel?) -> Bool {
        if let events { self.events = events }
        guard self.events != nil, let webview, let window = webview.window, overlay.window === window,
              snapshot.width > 0, snapshot.height > 0 else { dismiss(); return false }
        let viewport = overlay.convert(webview.bounds, from: webview)
        guard viewport.width > 0, viewport.height > 0 else { dismiss(); return false }
        scale = viewport.width / snapshot.width
        origin = viewport.origin
        overlay.overrideUserInterfaceStyle = snapshot.dark ? .dark : .light
        tabController.overrideUserInterfaceStyle = overlay.overrideUserInterfaceStyle
        let needsProjectIcons = ["x", "plus"].contains { icons[$0] == nil && snapshot.icons[$0] != nil }
        for (key, value) in snapshot.icons where icons[key] == nil {
            if let data = Data(base64Encoded: value), let image = UIImage(data: data) {
                let size = key.hasPrefix("tab:") ? CGFloat(23) : CGFloat(16)
                icons[key] = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                    image.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
                }.withRenderingMode(.alwaysTemplate)
            }
        }
        guard snapshot.actions.allSatisfy({ action in
            !action.item.title.isEmpty || action.item.busy || action.item.icon.flatMap { icons[$0] } != nil
        }) else { dismiss(); return false }
        let next = snapshot.tabs.map { item -> UIViewController in
            let controller = controllers[item.id] ?? UIViewController()
            if controllers[item.id] == nil {
                controller.view.backgroundColor = .clear
                controller.tabBarItem = UITabBarItem(title: item.title, image: nil, tag: 0)
                controller.tabBarItem.accessibilityIdentifier = "keyskin-tab-\(item.id)"
                controller.tabBarItem.setTitleTextAttributes([.foregroundColor: UIColor.systemPurple], for: .selected)
                controllers[item.id] = controller
            }
            if let key = item.icon, tabIconKeys[item.id] != key, let image = icons[key] {
                controller.tabBarItem.image = image
                controller.tabBarItem.selectedImage = image.withTintColor(.systemPurple, renderingMode: .alwaysOriginal)
                tabIconKeys[item.id] = key
            }
            // UIKit gives disabled appearance precedence over selected. The web route guards actual activation.
            controller.tabBarItem.isEnabled = item.selected || item.enabled
            return controller
        }
        let existing = tabController.viewControllers ?? []
        if existing.count != next.count || !zip(existing, next).allSatisfy({ $0.0 === $0.1 }) {
            tabController.setViewControllers(next, animated: false)
        }
        if let index = snapshot.tabs.firstIndex(where: { $0.selected }), tabController.selectedIndex != index {
            tabController.selectedIndex = index
        }
        tabController.tabBar.isHidden = !snapshot.showTabs
        tabController.tabBar.accessibilityIdentifier = "keyskin-native-tab-bar"

        animatePanel = !snapshot.reduceMotion && !UIAccessibility.isReduceMotionEnabled && !snapshot.otherModal
        var requested: PanelRequest?
        if let projectSnapshot = snapshot.project {
            if lastProject != projectSnapshot || needsProjectIcons {
                project.apply(projectSnapshot, icons: icons)
                lastProject = projectSnapshot
            }
            let safe = overlay.safeAreaLayoutGuide.layoutFrame
            let anchor = projectSnapshot.anchor?.frame(origin: origin, scale: scale)
                ?? CGRect(x: safe.minX, y: safe.minY, width: 1, height: 1)
            let size = CGSize(width: min(340, safe.width * 0.88), height: max(120, safe.maxY - anchor.maxY))
            requested = PanelRequest(kind: .project, source: projectSnapshot.source, anchor: anchor, size: size)
        } else {
            lastProject = nil
        }
        if let moreSnapshot = snapshot.more {
            let hasCloseIcon = icons["x"] != nil
            if lastMoreRows != moreSnapshot.rows || lastMoreLayout != moreSnapshot.layout || hasCloseIcon != moreHasCloseIcon {
                more.apply(moreSnapshot, icons: icons)
                lastMoreRows = moreSnapshot.rows
                lastMoreLayout = moreSnapshot.layout
                moreHasCloseIcon = hasCloseIcon
            }
            let anchor = moreSnapshot.anchor.frame(origin: origin, scale: scale)
            let size = moreSnapshot.box.frame(origin: origin, scale: scale).size
            requested = PanelRequest(kind: .more, source: moreSnapshot.source, anchor: anchor, size: size)
        } else {
            lastMoreRows = nil
        }

        if requested?.kind != dismissedPanel { dismissedPanel = nil }
        panelRequest = dismissedPanel == nil ? requested : nil
        var visible = snapshot.project == nil ? snapshot.actions : lastActions
        for source in [requested?.source, presentedRequest?.source].compactMap({ $0 }) {
            if !visible.contains(where: { $0.item.id == source }),
               let action = lastActions.first(where: { $0.item.id == source }) {
                visible.append(action)
            }
        }
        lastActions = visible
        applyActions(lastActions)
        overlay.isHidden = false
        reconcilePopover()
        return true
    }

    private func closePanel(_ kind: ChromePanel, event: ChromeEvent) {
        guard dismissedPanel != kind else { return }
        dismissedPanel = kind
        panelRequest = nil
        pendingPanelEvent = event
        reconcilePopover()
    }

    private func reconcilePopover() {
        if let current = presentedPanel {
            if let panelRequest, panelRequest.kind == presentedRequest?.kind {
                if current.preferredContentSize != panelRequest.size { current.preferredContentSize = panelRequest.size }
                current.overrideUserInterfaceStyle = overlay.overrideUserInterfaceStyle
                if current.popoverPresentationController?.sourceItem == nil {
                    current.popoverPresentationController?.sourceRect = panelRequest.anchor
                }
                return
            }
            guard !current.isBeingPresented, !current.isBeingDismissed else { return }
            current.dismiss(animated: animatePanel && panelRequest == nil) { [weak self, weak current] in
                if let current { self?.finishPopover(current) }
            }
            return
        }
        if let event = pendingPanelEvent {
            pendingPanelEvent = nil
            send(event)
        }
        guard let panelRequest, let presenter, presenter.presentedViewController == nil else { return }
        let controller = UIViewController()
        controller.modalPresentationStyle = .popover
        controller.preferredContentSize = panelRequest.size
        controller.overrideUserInterfaceStyle = overlay.overrideUserInterfaceStyle
        controller.view = panelRequest.kind == .project ? project : more
        if let popover = controller.popoverPresentationController {
            popover.delegate = self
            popover.passthroughViews = []
            popover.permittedArrowDirections = .up
            if let barItem = panelRequest.source.flatMap({ slots[$0]?.projectBarItem }) {
                popover.sourceItem = barItem
            } else if let source = panelRequest.source.flatMap({ slots[$0]?.button }), source.window != nil {
                popover.sourceItem = source
            } else {
                // Programs or accessibility can open the web control before its native slot mounts.
                popover.sourceView = overlay
                popover.sourceRect = panelRequest.anchor
            }
        }
        presentedPanel = controller
        presentedRequest = panelRequest
        presenter.present(controller, animated: animatePanel) { [weak self] in self?.reconcilePopover() }
    }

    private func finishPopover(_ controller: UIViewController) {
        guard presentedPanel === controller else { return }
        controller.view = nil
        presentedPanel = nil
        presentedRequest = nil
        reconcilePopover()
    }

    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle { .none }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === presentedPanel, let kind = presentedRequest?.kind else { return }
        dismissedPanel = kind
        panelRequest = nil
        if pendingPanelEvent == nil { pendingPanelEvent = ChromeEvent(kind: kind.rawValue, id: "close") }
        finishPopover(presentationController.presentedViewController)
    }

    private func applyActions(_ visible: [ChromeAction]) {
        let ids = Set(visible.map { $0.item.id })
        for id in Array(slots.keys) where !ids.contains(id) { slots.removeValue(forKey: id)?.removeFromSuperview() }
        var groupFrames: [String: CGRect] = [:]
        for action in visible {
                        guard let group = action.group, group != "project" else { continue }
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
            var adjustedFrame = frame
            if id == "history" {
                adjustedFrame.size.width = max(frame.width, 192)
                adjustedFrame.origin.x = min(frame.maxX, overlay.actions.bounds.maxX - 8) - adjustedFrame.width
            }
            UIView.performWithoutAnimation {
                group.position(in: adjustedFrame, compact: id == "project")
            }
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
                if item.id == "mobile-project-toggle" {
                    button.frame = buttonFrame.insetBy(dx: min(6, buttonFrame.width / 8), dy: min(6, buttonFrame.height / 6))
                } else {
                    button.frame = buttonFrame
                }
            }
            slot.isUserInteractionEnabled = action.webInput != true
            slot.accessibilityElementsHidden = action.webInput == true
                        if slot.item != item {
                configureGlass(button, item, image: item.icon.flatMap { icons[$0] }, shared: group != nil)
                slot.item = item
            }

            if item.id == "mobile-project-toggle" {
                if slot.projectToolbar == nil {
                    let toolbar = UIToolbar()
                    let barItem = UIBarButtonItem(
                        image: UIImage(systemName: "sidebar.left"),
                        primaryAction: UIAction { [weak self, weak button] _ in
                            guard let button else { return }
                            self?.activate(button, event: nil)
                        }
                    )
                    toolbar.items = [barItem]
                    slot.addSubview(toolbar)
                    slot.projectToolbar = toolbar
                    slot.projectBarItem = barItem
                }
                slot.projectToolbar?.frame = slot.bounds
                slot.projectBarItem?.isEnabled = item.enabled && !item.busy
                button.isHidden = true
            }
        }

        if let group = groups["history"] {
            let toolbar = group.historyToolbar ?? UIToolbar()

            if group.historyToolbar == nil {
                group.addSubview(toolbar)
                group.historyToolbar = toolbar
            }

            toolbar.frame = group.bounds
            group.glass.isHidden = true

            let historyActions = visible
                .filter { $0.group == "history" }
                .sorted { $0.box.x < $1.box.x }

            let items = historyActions.compactMap { action -> UIBarButtonItem? in
                guard let slot = slots[action.item.id] else { return nil }

                if slot.projectBarItem == nil {
                    let symbol = action.item.id == "mobile-undo" ? "arrow.uturn.backward"
                        : action.item.id == "mobile-redo" ? "arrow.uturn.forward"
                        : "ellipsis"

                    slot.projectBarItem = UIBarButtonItem(
                        image: UIImage(systemName: symbol),
                        primaryAction: UIAction { [weak self, weak slot] _ in
                            guard let slot else { return }
                            self?.activate(slot.button, event: nil)
                        }
                    )
                }

                slot.projectBarItem?.isEnabled = action.item.enabled && !action.item.busy
                slot.projectBarItem?.accessibilityLabel = action.item.label
                return slot.projectBarItem
            }

            if toolbar.items != items {
                toolbar.setItems(items, animated: false)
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

@available(iOS 26.0, *)
private final class MorePanel: UIView {
    var send: ((ChromeEvent) -> Void)?
    private let scroll = UIScrollView()
    private let rows = UIStackView()
    private let layout = UIStackView()
    private let header = UIStackView()
    private let headerTitle = UILabel()
    private let closeButton = UIButton(type: .system)
    private let headerLine = UIView()
    private var sizing: [NSLayoutConstraint] = []

    init() {
        super.init(frame: .zero)
        accessibilityIdentifier = "keyskin-native-more"
        accessibilityViewIsModal = true
        headerTitle.text = "更多"
        headerTitle.accessibilityTraits = .header
        closeButton.accessibilityLabel = "关闭更多"
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .primaryActionTriggered)
        header.addArrangedSubview(headerTitle)
        header.addArrangedSubview(closeButton)
        header.alignment = .center
        closeButton.setContentHuggingPriority(.required, for: .horizontal)
        rows.axis = .vertical
        scroll.contentInsetAdjustmentBehavior = .never
        rows.translatesAutoresizingMaskIntoConstraints = false
        for child in [header, headerLine, scroll] { layout.addArrangedSubview(child) }
        layout.axis = .vertical
        layout.isLayoutMarginsRelativeArrangement = true
        layout.translatesAutoresizingMaskIntoConstraints = false
        addSubview(layout)
        scroll.addSubview(rows)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: leadingAnchor),
            layout.trailingAnchor.constraint(equalTo: trailingAnchor),
            layout.topAnchor.constraint(equalTo: topAnchor),
            layout.bottomAnchor.constraint(equalTo: bottomAnchor),
            headerLine.heightAnchor.constraint(equalToConstant: 1),
            rows.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func close() { send?(ChromeEvent(kind: "more", id: "close")) }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    func apply(_ snapshot: MoreSnapshot, icons: [String: UIImage]) {
        let style = snapshot.layout
        let primary = style.color(style.primary, fallback: .label)
        let secondary = style.color(style.secondary, fallback: .secondaryLabel)
        let separator = style.color(style.separator, fallback: .separator)
        headerTitle.font = .systemFont(ofSize: style.titleSize, weight: .semibold)
        headerTitle.textColor = primary
        closeButton.tintColor = secondary
        let closeIcon = icons["x"].map { icon in
            let size = CGSize(width: style.iconSize, height: style.iconSize)
            return UIGraphicsImageRenderer(size: size).image { _ in
                icon.draw(in: CGRect(origin: .zero, size: size))
            }.withRenderingMode(.alwaysTemplate)
        }
        closeButton.setImage(closeIcon, for: .normal)
        closeButton.setTitle(closeIcon == nil ? "×" : nil, for: .normal)
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins.leading = style.padding
        NSLayoutConstraint.deactivate(sizing)
        sizing = [
            closeButton.widthAnchor.constraint(equalToConstant: style.closeSize),
            closeButton.heightAnchor.constraint(equalToConstant: style.closeSize),
            header.heightAnchor.constraint(equalToConstant: style.headerHeight)
        ]
        NSLayoutConstraint.activate(sizing)
        headerLine.backgroundColor = separator
        layout.setCustomSpacing(0, after: header)
        layout.spacing = style.rowGap
        layout.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: style.inset,
                                                                    bottom: style.inset, trailing: style.inset)
        rows.spacing = style.rowGap
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in snapshot.rows {
            if row.heading {
                let heading = UILabel()
                heading.text = row.item.title
                heading.font = .systemFont(ofSize: style.detailSize, weight: .semibold)
                heading.textColor = secondary
                heading.accessibilityTraits = .header
                let section = UIStackView(arrangedSubviews: [heading])
                section.axis = .vertical
                section.isLayoutMarginsRelativeArrangement = true
                section.directionalLayoutMargins = NSDirectionalEdgeInsets(top: style.padding, leading: style.padding,
                                                                           bottom: style.smallPadding, trailing: style.padding)
                let group = UIStackView()
                group.axis = .vertical
                if row.separator {
                    let line = UIView()
                    line.backgroundColor = separator
                    line.heightAnchor.constraint(equalToConstant: 1).isActive = true
                    group.addArrangedSubview(line)
                }
                group.addArrangedSubview(section)
                group.heightAnchor.constraint(greaterThanOrEqualToConstant: row.height).isActive = true
                rows.addArrangedSubview(group)
                continue
            }

            let item = row.item
            let button = UIButton(type: .system)
            let content = UIStackView()
            content.alignment = .center
            content.spacing = style.padding
            content.isUserInteractionEnabled = false
            content.accessibilityElementsHidden = true
            content.translatesAutoresizingMaskIntoConstraints = false
            if let image = item.icon.flatMap({ icons[$0] }) { content.addArrangedSubview(glyph(image, size: style.iconSize, color: secondary)) }
            let name = UILabel()
            name.text = item.title
            name.textColor = primary
            name.font = .systemFont(ofSize: style.titleSize)
            name.lineBreakMode = .byTruncatingTail
            name.setContentHuggingPriority(.defaultLow, for: .horizontal)
            content.addArrangedSubview(name)
            if let detail = row.detail {
                let value = UILabel()
                value.text = detail
                value.textColor = secondary
                value.font = .systemFont(ofSize: style.detailSize)
                value.textAlignment = .right
                value.lineBreakMode = .byTruncatingTail
                value.setContentHuggingPriority(.required, for: .horizontal)
                value.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
                name.setContentCompressionResistancePriority(UILayoutPriority(rawValue: 749), for: .horizontal)
                content.addArrangedSubview(value)
                value.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, multiplier: 0.48).isActive = true
            }
            if let image = row.trailingIcon.flatMap({ icons[$0] }) {
                content.addArrangedSubview(glyph(image, size: style.iconSize, color: secondary))
            }
            button.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: style.padding),
                content.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -style.padding),
                content.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: max(row.height, style.minimumRowHeight))
            ])
            button.isEnabled = item.enabled
            content.alpha = item.enabled ? 1 : style.disabledOpacity
            button.accessibilityLabel = item.label
            button.accessibilityValue = row.detail
            if item.selected { button.accessibilityTraits.insert(.selected) }
            button.addAction(UIAction { [weak self] _ in
                self?.send?(ChromeEvent(kind: "more", id: item.id))
            }, for: .primaryActionTriggered)
            rows.addArrangedSubview(button)
        }
    }

    private func glyph(_ image: UIImage, size: CGFloat, color: UIColor) -> UIImageView {
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.tintColor = color
        view.widthAnchor.constraint(equalToConstant: size).isActive = true
        view.heightAnchor.constraint(equalToConstant: size).isActive = true
        return view
    }
}

@available(iOS 26.0, *)
private final class ProjectPanel: UIView, UISearchBarDelegate {
    var send: ((ChromeEvent) -> Void)?
    private let rows = UIStackView()
    private let tools = UIStackView()
    private let scroll = UIScrollView()
    private let search = UISearchBar()
    private let segments = UISegmentedControl(items: ["概览", "源文件"])
    private let closeButton = UIButton(type: .system)
    private let addButton = UIButton(type: .system)

    init() {
        super.init(frame: .zero)
        accessibilityIdentifier = "keyskin-native-project"
        accessibilityViewIsModal = true
        let header = UIStackView()
        header.spacing = 12
        header.alignment = .center
        let title = UILabel()
        title.text = "项目"
        title.font = .preferredFont(forTextStyle: .headline)
        title.textColor = .label
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityTraits = .header
        header.addArrangedSubview(closeButton)
        header.addArrangedSubview(title)
        header.addArrangedSubview(addButton)
        for (button, id) in [(closeButton, "close"), (addButton, "new")] {
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.send?(ChromeEvent(kind: "project", id: id)) }, for: .touchUpInside)
        }
        segments.addTarget(self, action: #selector(changeSegment), for: .valueChanged)
        search.delegate = self
        search.placeholder = "搜索"
        rows.axis = .vertical
        tools.spacing = 4
        tools.distribution = .fillEqually
        let layout = UIStackView(arrangedSubviews: [header, segments, tools, search, scroll])
        layout.axis = .vertical
        layout.spacing = 8
        layout.translatesAutoresizingMaskIntoConstraints = false
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(layout)
        scroll.addSubview(rows)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            layout.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            layout.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            layout.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            rows.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func accessibilityPerformEscape() -> Bool {
        send?(ChromeEvent(kind: "project", id: "close"))
        return true
    }

    @objc private func changeSegment() {
        send?(ChromeEvent(kind: "segment", id: String(segments.selectedSegmentIndex)))
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        send?(ChromeEvent(kind: "search", id: searchText))
    }

    func apply(_ snapshot: ProjectSnapshot, icons: [String: UIImage]) {
        segments.selectedSegmentIndex = snapshot.segment
        search.isHidden = snapshot.search == nil
        if let text = snapshot.search, search.text != text { search.text = text }
        let close = ChromeItem(id: "close", title: "", label: "关闭项目侧栏", icon: "x", enabled: true, selected: false, primary: false, busy: false)
        let add = ChromeItem(id: "new", title: "", label: "新建皮肤", icon: "plus", enabled: true, selected: false, primary: false, busy: false)
        configureGlass(closeButton, close, image: icons["x"])
        configureGlass(addButton, add, image: icons["plus"])
        tools.isHidden = snapshot.tools.isEmpty
        tools.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in snapshot.tools {
            let button = UIButton(type: .system)
            configureGlass(button, item, image: item.icon.flatMap { icons[$0] })
            button.addAction(UIAction { [weak self] _ in self?.send?(ChromeEvent(kind: "project", id: item.id)) }, for: .touchUpInside)
            button.heightAnchor.constraint(equalTo: button.widthAnchor).isActive = true
            tools.addArrangedSubview(button)
        }
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in snapshot.rows {
            let item = row.item
            let button = UIButton(type: .system)
            var configuration = UIButton.Configuration.plain()
            configuration.title = item.title
            configuration.image = item.icon.flatMap { icons[$0] }
            configuration.imagePadding = 7
            configuration.baseForegroundColor = .label
            configuration.contentInsets = .init(top: 5, leading: CGFloat(8 + 12 * row.depth), bottom: 5, trailing: 8)
            if item.selected { configuration.background.backgroundColor = tintColor.withAlphaComponent(0.19) }
            button.configuration = configuration
            button.contentHorizontalAlignment = .leading
            button.isEnabled = item.enabled
            button.accessibilityLabel = item.label
            if row.heading { button.accessibilityTraits.insert(.header) }
            if item.selected { button.accessibilityTraits.insert(.selected) }
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.send?(ChromeEvent(kind: "project", id: item.id)) }, for: .touchUpInside)
            rows.addArrangedSubview(button)
        }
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
