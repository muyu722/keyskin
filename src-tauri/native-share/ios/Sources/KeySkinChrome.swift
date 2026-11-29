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
    let segment: Int
    let rows: [ProjectRow]
    let tools: [ChromeItem]
    let search: String?
}

private struct MoreRow: Decodable, Equatable {
    let item: ChromeItem
    let heading: Bool
    let detail: String?
}

private struct MoreSnapshot: Decodable, Equatable {
    let anchor: ChromeRect
    let box: ChromeRect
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
    weak var project: UIView?
    weak var more: UIView?
    let moreBackdrop = UIControl()
    let actions = UIView()

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, bounds.contains(point) else { return nil }
        if let project = project, !project.isHidden, project.isUserInteractionEnabled {
            return project.hitTest(convert(point, to: project), with: event)
        }
        if let more, !more.isHidden, more.isUserInteractionEnabled {
            return more.hitTest(convert(point, to: more), with: event)
                ?? moreBackdrop.hitTest(convert(point, to: moreBackdrop), with: event)
        }
        if let bar = bar, !bar.isHidden,
           let hit = bar.hitTest(convert(point, to: bar), with: event) { return hit }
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

    func position(in frame: CGRect, compact: Bool) {
        self.frame = frame
        glass.frame = bounds.insetBy(dx: min(compact ? 6 : 2, bounds.width / 8), dy: min(6, bounds.height / 6))
        glass.layoutIfNeeded()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, bounds.contains(point) else { return nil }
        // Hit regions keep their WebView sizes, including the margins around the glass.
        for slot in glass.contentView.subviews.reversed() {
            if let hit = slot.hitTest(convert(point, to: slot), with: event) { return hit }
        }
        return nil
    }
}

@available(iOS 26.0, *)
private final class ChromeController: NSObject, UITabBarControllerDelegate {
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
    private var moreHasCloseIcon = false
    private var tabIconKeys: [String: String] = [:]
    private var scale: CGFloat = 1
    private var origin: CGPoint = .zero

    init(parent: UIViewController, webview: WKWebView) {
        self.webview = webview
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
        overlay.moreBackdrop.frame = overlay.bounds
        overlay.moreBackdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.moreBackdrop.addAction(UIAction { [weak self] _ in
            self?.send(ChromeEvent(kind: "more", id: "close"))
        }, for: .touchUpInside)
        overlay.addSubview(overlay.moreBackdrop)
        overlay.more = more
        overlay.addSubview(more)
        more.send = { [weak self] event in self?.send(event) }
        overlay.project = project
        overlay.addSubview(project)
        project.translatesAutoresizingMaskIntoConstraints = false
        let idealWidth = project.widthAnchor.constraint(equalToConstant: 340)
        idealWidth.priority = .defaultHigh
        let safeBottom = project.bottomAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.bottomAnchor)
        safeBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            project.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            project.topAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.topAnchor),
            project.bottomAnchor.constraint(lessThanOrEqualTo: overlay.keyboardLayoutGuide.topAnchor),
            safeBottom,
            project.widthAnchor.constraint(lessThanOrEqualTo: overlay.widthAnchor, multiplier: 0.88),
            idealWidth
        ])
        project.send = { [weak self] event in self?.send(event) }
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
        project.present(false, animated: false)
        more.present(false, animated: false)
    }

    func detach() {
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

        let animatePanels = !snapshot.reduceMotion && !UIAccessibility.isReduceMotionEnabled
        if let projectSnapshot = snapshot.project {
            if lastProject != projectSnapshot || needsProjectIcons {
                project.apply(projectSnapshot, icons: icons)
                lastProject = projectSnapshot
            }
            overlay.layoutIfNeeded()
            project.present(true, anchor: anchorPoint(projectSnapshot.anchor), animated: animatePanels)
        } else {
            project.present(false, animated: animatePanels && !snapshot.otherModal && snapshot.more == nil)
            lastProject = nil
        }
        if let moreSnapshot = snapshot.more {
            let bounds = moreSnapshot.box.frame(origin: origin, scale: scale)
            // Assign the resting bounds without disturbing a running anchor transform.
            more.bounds.size = bounds.size
            more.center = CGPoint(x: bounds.midX, y: bounds.midY)
            let hasCloseIcon = icons["x"] != nil
            if lastMoreRows != moreSnapshot.rows || hasCloseIcon != moreHasCloseIcon {
                more.apply(moreSnapshot.rows, icons: icons)
                lastMoreRows = moreSnapshot.rows
                moreHasCloseIcon = hasCloseIcon
            }
            more.layoutIfNeeded()
            more.present(true, anchor: anchorPoint(moreSnapshot.anchor), animated: animatePanels)
        } else {
            more.present(false, animated: animatePanels && !snapshot.otherModal && snapshot.project == nil)
            lastMoreRows = nil
        }

        let visible = snapshot.project == nil ? snapshot.actions : []
        applyActions(visible)
        overlay.isHidden = false
        return true
    }

    private func anchorPoint(_ box: ChromeRect?) -> CGPoint? {
        guard let frame = box?.frame(origin: origin, scale: scale) else { return nil }
        return CGPoint(x: frame.midX, y: frame.midY)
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
            UIView.performWithoutAnimation { group.position(in: frame, compact: id == "project") }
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
                button.frame = frame.offsetBy(dx: -clip.minX, dy: -clip.minY)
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

@available(iOS 26.0, *)
private class AnchoredGlassPanel: UIVisualEffectView {
    private var shown = false
    private var anchor: CGPoint?

    init(cornerRadius: CGFloat) {
        super.init(effect: UIGlassEffect(style: .regular))
        clipsToBounds = true
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        accessibilityViewIsModal = true
        contentView.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.68)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present(_ visible: Bool, anchor: CGPoint? = nil, animated: Bool) {
        if let anchor { self.anchor = anchor }
        if !visible && !animated {
            layer.removeAllAnimations()
            shown = false
            isUserInteractionEnabled = false
            isHidden = true
            transform = .identity
            return
        }
        guard shown != visible else { return }
        shown = visible
        isUserInteractionEnabled = visible
        let start = self.anchor ?? center
        let scale = min(1, 32 / max(1, bounds.width, bounds.height))
        let collapsed = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: start.x - center.x, ty: start.y - center.y)
        if visible {
            if isHidden && animated { transform = collapsed }
            isHidden = false
        }
        let end = visible ? CGAffineTransform.identity : collapsed
        if !animated {
            layer.removeAllAnimations()
            transform = end
            return
        }
        UIView.animate(withDuration: visible ? 0.28 : 0.20, delay: 0,
                       options: [.beginFromCurrentState, visible ? .curveEaseOut : .curveEaseIn]) {
            self.transform = end
        } completion: { finished in
            if finished && !visible && !self.shown {
                self.isHidden = true
                self.transform = .identity
            }
        }
    }
}

@available(iOS 26.0, *)
private final class MorePanel: AnchoredGlassPanel {
    var send: ((ChromeEvent) -> Void)?
    private let scroll = UIScrollView()
    private let rows = UIStackView()
    private let closeButton = UIButton(type: .system)

    init() {
        super.init(cornerRadius: 24)
        accessibilityIdentifier = "keyskin-native-more"
        let title = UILabel()
        title.text = "更多"
        title.font = .preferredFont(forTextStyle: .headline)
        title.textColor = .label
        title.accessibilityTraits = .header
        title.adjustsFontForContentSizeCategory = true
        let header = UIStackView(arrangedSubviews: [title, closeButton])
        header.alignment = .center
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .primaryActionTriggered)
        rows.axis = .vertical
        rows.translatesAutoresizingMaskIntoConstraints = false
        let layout = UIStackView(arrangedSubviews: [header, scroll])
        layout.axis = .vertical
        layout.spacing = 4
        layout.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(layout)
        scroll.addSubview(rows)
        NSLayoutConstraint.activate([
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),
            layout.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            layout.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            layout.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            layout.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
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

    func apply(_ snapshot: [MoreRow], icons: [String: UIImage]) {
        let close = ChromeItem(id: "close", title: icons["x"] == nil ? "×" : "", label: "关闭更多", icon: "x",
                               enabled: true, selected: false, primary: false, busy: false)
        configureGlass(closeButton, close, image: icons["x"])
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in snapshot {
            let item = row.item
            if row.heading {
                let heading = UILabel()
                heading.text = item.title
                heading.font = .preferredFont(forTextStyle: .footnote)
                heading.textColor = .secondaryLabel
                heading.accessibilityTraits = .header
                heading.adjustsFontForContentSizeCategory = true
                heading.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
                rows.addArrangedSubview(heading)
                continue
            }
            let button = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.title = item.title
            config.subtitle = row.detail
            config.image = item.icon.flatMap { icons[$0] }
            config.imagePadding = 8
            config.baseForegroundColor = .label
            button.configuration = config
            button.contentHorizontalAlignment = .leading
            button.isEnabled = item.enabled
            button.accessibilityLabel = item.label
            button.accessibilityValue = row.detail
            if item.selected { button.accessibilityTraits.insert(.selected) }
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in
                self?.send?(ChromeEvent(kind: "more", id: item.id))
            }, for: .primaryActionTriggered)
            rows.addArrangedSubview(button)
        }
    }
}

@available(iOS 26.0, *)
private final class ProjectPanel: AnchoredGlassPanel, UISearchBarDelegate {
    var send: ((ChromeEvent) -> Void)?
    private let rows = UIStackView()
    private let tools = UIStackView()
    private let scroll = UIScrollView()
    private let search = UISearchBar()
    private let segments = UISegmentedControl(items: ["概览", "源文件"])
    private let closeButton = UIButton(type: .system)
    private let addButton = UIButton(type: .system)

    init() {
        super.init(cornerRadius: 24)
        accessibilityIdentifier = "keyskin-native-project"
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
        contentView.addSubview(layout)
        scroll.addSubview(rows)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            layout.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            layout.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            layout.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            rows.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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
