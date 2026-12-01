import UIKit

// The native shell uses SF Symbols; the Web editor keeps its existing Lucide registry.
func nativeSymbol(_ name: String?) -> UIImage? {
    guard let name else { return nil }
    let symbols = [
        "house": "house", "sliders-horizontal": "slider.horizontal.3", "layers": "square.3.layers.3d",
        "sparkles": "sparkles", "settings": "gearshape", "download": "square.and.arrow.up",
        "code-xml": "chevron.left.forwardslash.chevron.right", "mouse-pointer-2": "cursorarrow",
        "hand": "hand.draw", "scan": "arrow.up.left.and.arrow.down.right", "copy": "doc.on.doc",
        "image": "photo", "smartphone": "iphone", "wrench": "wrench.and.screwdriver",
        "info": "info.circle", "grid-2x2": "square.grid.2x2", "crosshair": "scope",
        "sun-moon": "circle.lefthalf.filled", "folder": "folder", "folder-open": "folder",
        "file": "doc", "file-text": "doc.text", "keyboard": "keyboard", "plus": "plus",
        "x": "xmark", "search": "magnifyingglass", "trash-2": "trash", "pencil": "pencil",
        "upload": "square.and.arrow.up", "clipboard-paste": "clipboard", "scissors": "scissors",
        "pencil-line": "pencil", "grid-3x3": "square.grid.3x3", "brush": "paintbrush",
        "chevron-right": "chevron.right", "chevron-down": "chevron.down", "music": "music.note"
    ]
    return symbols[name].flatMap { UIImage(systemName: $0) }
}

/// Persistent editor chrome. UIKit owns sizing, safe areas and the lifetime of its glass surfaces.
@available(iOS 26.0, *)
final class EditorNavigationController: UINavigationController {
    var send: ((ChromeEvent) -> Void)?
    var layoutChanged: (() -> Void)?
    private let editor = UIViewController()
    private let titleButton = UIButton(type: .system)
    private var state: EditorSnapshot?
    private lazy var projectItem = command("project", symbol: "sidebar.left")
    private lazy var undoItem = command("undo", symbol: "arrow.uturn.backward")
    private lazy var redoItem = command("redo", symbol: "arrow.uturn.forward")
    private let moreItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), primaryAction: nil, menu: UIMenu(children: []))

    init() {
        super.init(nibName: nil, bundle: nil)
        setViewControllers([editor], animated: false)
        view.backgroundColor = .clear
        editor.view.backgroundColor = .clear
        navigationBar.prefersLargeTitles = false
        navigationBar.accessibilityIdentifier = "keyskin-editor-navigation"
        editor.navigationItem.leftBarButtonItem = projectItem
        editor.navigationItem.rightBarButtonItems = [moreItem, redoItem, undoItem]
        moreItem.accessibilityLabel = "更多"
        moreItem.accessibilityIdentifier = "keyskin-editor-more"
        titleButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        titleButton.titleLabel?.adjustsFontForContentSizeCategory = true
        titleButton.titleLabel?.lineBreakMode = .byTruncatingTail
        titleButton.setTitleColor(.label, for: .normal)
        titleButton.addAction(UIAction { [weak self] _ in
            self?.send?(ChromeEvent(kind: "command", id: "rename"))
        }, for: .primaryActionTriggered)
        editor.navigationItem.titleView = titleButton
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutChanged?()
    }

    private func command(_ id: String, symbol: String) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { [weak self] _ in
            self?.send?(ChromeEvent(kind: "command", id: id))
        })
        item.accessibilityIdentifier = "keyskin-editor-\(id)"
        return item
    }

    func apply(_ snapshot: EditorSnapshot) {
        guard state != snapshot else { return }
        state = snapshot
        titleButton.setTitle(snapshot.title + (snapshot.dirty ? " •" : ""), for: .normal)
        titleButton.accessibilityLabel = snapshot.title + (snapshot.dirty ? "，未保存，修改名称" : "，修改名称")
        titleButton.isEnabled = snapshot.rename.map { $0.enabled && !$0.busy } ?? false
        titleButton.invalidateIntrinsicContentSize()
        for (button, item) in [(projectItem, snapshot.project), (undoItem, snapshot.undo), (redoItem, snapshot.redo)] {
            button.isEnabled = item.map { $0.enabled && !$0.busy } ?? false
            button.accessibilityLabel = item?.label
        }
        var sections: [UIMenuElement] = []
        var actions: [UIMenuElement] = []
        var title = ""
        for row in snapshot.rows {
            if row.heading {
                if !actions.isEmpty { sections.append(UIMenu(title: title, options: .displayInline, children: actions)) }
                title = row.item.title
                actions = []
            } else {
                let item = row.item
                let action = UIAction(title: item.title, subtitle: row.detail, image: nativeSymbol(item.icon),
                    attributes: item.enabled && !item.busy ? [] : .disabled,
                    state: item.selected ? .on : .off) { [weak self] _ in
                    self?.send?(ChromeEvent(kind: "more", id: item.id))
                }
                actions.append(action)
            }
        }
        if !actions.isEmpty { sections.append(UIMenu(title: title, options: .displayInline, children: actions)) }
        moreItem.menu = UIMenu(children: sections)
        moreItem.isEnabled = !sections.isEmpty
    }
}
