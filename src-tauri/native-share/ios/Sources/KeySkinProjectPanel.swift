import UIKit

@available(iOS 26.0, *)
final class ProjectPanel: UIView, UISearchBarDelegate {
    var send: ((ChromeEvent) -> Void)?
    private let rows = UIStackView()
    private let tools = UIStackView()
    private let scroll = UIScrollView()
    private let search = UISearchBar()
    private let segments = UISegmentedControl(items: ["概览", "源文件"])

    init() {
        super.init(frame: .zero)
        backgroundColor = .systemGroupedBackground
        accessibilityIdentifier = "keyskin-native-project"
        accessibilityViewIsModal = true
        segments.addTarget(self, action: #selector(changeSegment), for: .valueChanged)
        search.delegate = self
        search.placeholder = "搜索"
        rows.axis = .vertical
        tools.spacing = 4
        tools.distribution = .fillEqually
        let layout = UIStackView(arrangedSubviews: [segments, tools, search, scroll])
        layout.axis = .vertical
        layout.spacing = 8
        layout.translatesAutoresizingMaskIntoConstraints = false
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(layout)
        scroll.addSubview(rows)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            layout.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            layout.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
            layout.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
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

    func apply(_ snapshot: ProjectSnapshot) {
        segments.selectedSegmentIndex = snapshot.segment
        search.isHidden = snapshot.search == nil
        if let text = snapshot.search, search.text != text { search.text = text }
        tools.isHidden = snapshot.tools.isEmpty
        tools.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in snapshot.tools {
            let button = UIButton(type: .system)
            var configuration = UIButton.Configuration.plain()
            configuration.image = nativeSymbol(item.icon)
            button.configuration = configuration
            button.isEnabled = item.enabled && !item.busy
            button.accessibilityLabel = item.label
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
            configuration.image = nativeSymbol(item.icon)
            configuration.imagePadding = 7
            configuration.baseForegroundColor = .label
            configuration.contentInsets = .init(top: 5, leading: CGFloat(8 + 12 * row.depth), bottom: 5, trailing: 8)
            if item.selected { configuration.background.backgroundColor = tintColor.withAlphaComponent(0.19) }
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var result = attributes
                result.font = UIFont.preferredFont(forTextStyle: .body)
                return result
            }
            button.configuration = configuration
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.titleLabel?.numberOfLines = 0
            button.contentHorizontalAlignment = .leading
            button.isEnabled = item.enabled && !item.busy
            button.accessibilityLabel = item.label
            if row.heading { button.accessibilityTraits.insert(.header) }
            if item.selected { button.accessibilityTraits.insert(.selected) }
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.send?(ChromeEvent(kind: "project", id: item.id)) }, for: .touchUpInside)
            rows.addArrangedSubview(button)
        }
    }
}
