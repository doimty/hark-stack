import UIKit

protocol FloatingTabContent: AnyObject {
    func setFloatingTabClearance(_ clearance: CGFloat)
}

/// iOS 15 material simulation. The native tab bar is hidden; the navigation
/// stacks extend to the window bottom behind this independently rounded blur.
final class FloatingTabBarController: UITabBarController, UINavigationControllerDelegate {
    private let capsule = UIView()
    private let glass = GlassSurfaceView()
    private let selection = UIView()
    private let stack = UIStackView()
    private var buttons: [UIButton] = []
    private var selectionLeading: NSLayoutConstraint!

    override var viewControllers: [UIViewController]? {
        didSet {
            if isViewLoaded {
                connectNavigationStacks()
                updateSelection()
                updateVisibility()
                view.setNeedsLayout()
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tabBar.isHidden = true
        let layout = Theme.Layout.TabBar.self
        capsule.accessibilityIdentifier = "tabs.glass"
        capsule.backgroundColor = .clear
        capsule.layer.shadowColor = UIColor.black.cgColor
        capsule.layer.shadowOpacity = Theme.Effect.controlShadow
        capsule.layer.shadowRadius = Theme.Effect.shadowRadius
        capsule.layer.shadowOffset = Theme.Effect.shadowOffset
        view.addSubview(capsule)
        capsule.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.backgroundColor = .clear
        capsule.addSubview(glass)
        glass.translatesAutoresizingMaskIntoConstraints = false
        selection.backgroundColor = Theme.tabSelection
        selection.isUserInteractionEnabled = false
        selection.accessibilityIdentifier = "tabs.selection"
        selection.layer.cornerCurve = .continuous
        selection.layer.cornerRadius = (layout.height - layout.selectionInset * 2) / 2
        capsule.addSubview(selection)
        selection.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        capsule.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for (index, entry) in [("对话", "bubble.left.and.bubble.right", "chats"),
                               ("设置", "gearshape", "settings")].enumerated() {
            let button = UIButton(type: .custom)
            button.accessibilityIdentifier = "tabs.\(entry.2)"
            button.accessibilityLabel = entry.0
            button.tag = index
            let icon = UIImageView(image: UIImage(systemName: entry.1, withConfiguration:
                UIImage.SymbolConfiguration(pointSize: Theme.Icon.tab, weight: .medium)))
            icon.contentMode = .scaleAspectFit
            // SF Symbol alignment insets otherwise enlarge a constrained
            // UIImageView's frame in a UIStackView. Constrain a plain box and
            // fit the visible symbol inside it using the shared glyph token.
            let iconBox = UIView()
            iconBox.accessibilityIdentifier = "tabs.icon.\(index)"
            iconBox.addSubview(icon)
            let inset = (layout.iconBox - Theme.Icon.tab) / 2
            icon.frame = CGRect(x: inset, y: inset, width: Theme.Icon.tab, height: Theme.Icon.tab)
            let label = UILabel()
            label.text = entry.0
            label.font = Theme.Font.timestamp
            let content = UIStackView(arrangedSubviews: [iconBox, label])
            content.axis = .vertical
            content.alignment = .center
            content.spacing = layout.titleGap
            content.isUserInteractionEnabled = false
            button.addSubview(content)
            content.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                content.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                content.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                iconBox.widthAnchor.constraint(equalToConstant: layout.iconBox),
                iconBox.heightAnchor.constraint(equalTo: iconBox.widthAnchor),
            ])
            button.addTarget(self, action: #selector(selectTab(_:)), for: .touchUpInside)
            buttons.append(button)
            stack.addArrangedSubview(button)
        }
        selectionLeading = selection.leadingAnchor.constraint(equalTo: stack.leadingAnchor)
        let preferredWidth = capsule.widthAnchor.constraint(equalToConstant: layout.maximumWidth)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            capsule.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            capsule.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: layout.sideInset),
            capsule.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -layout.sideInset),
            preferredWidth,
            capsule.heightAnchor.constraint(equalToConstant: layout.height),
            capsule.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -layout.bottomGap),
            glass.leadingAnchor.constraint(equalTo: capsule.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: capsule.trailingAnchor),
            glass.topAnchor.constraint(equalTo: capsule.topAnchor),
            glass.bottomAnchor.constraint(equalTo: capsule.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: layout.selectionInset),
            stack.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -layout.selectionInset),
            stack.topAnchor.constraint(equalTo: capsule.topAnchor, constant: layout.selectionInset),
            stack.bottomAnchor.constraint(equalTo: capsule.bottomAnchor, constant: -layout.selectionInset),
            selectionLeading,
            selection.topAnchor.constraint(equalTo: stack.topAnchor),
            selection.bottomAnchor.constraint(equalTo: stack.bottomAnchor),
            selection.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.5),
        ])
        connectNavigationStacks()
        updateSelection()
    }

    private func connectNavigationStacks() {
        let layout = Theme.Layout.TabBar.self
        for navigation in (viewControllers ?? []).compactMap({ $0 as? UINavigationController }) {
            navigation.delegate = self
            if let content = navigation.viewControllers.first as? FloatingTabContent {
                navigation.viewControllers.first?.loadViewIfNeeded()
                content.setFloatingTabClearance(layout.height + layout.bottomGap + layout.contentClearance)
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        tabBar.isHidden = true
        // On iOS 15 a hidden UITabBar can leave its layout container fitted
        // above the old bar. Extend the navigation host, not the blur's safe
        // area, so rows actually render underneath the floating material.
        if let navigation = selectedViewController as? UINavigationController,
           let host = navigation.view.superview, host !== view {
            host.frame = view.bounds
            navigation.view.frame = host.bounds
        }
        view.bringSubviewToFront(capsule)
        selectionLeading.constant = stack.bounds.width / 2 * CGFloat(selectedIndex)
    }

    @objc private func selectTab(_ sender: UIButton) {
        selectedIndex = sender.tag
        updateSelection()
        updateVisibility()
        view.setNeedsLayout()
    }

    private func updateSelection() {
        for button in buttons {
            button.isSelected = button.tag == selectedIndex
            button.accessibilityTraits = button.isSelected ? [.button, .selected] : [.button]
            for label in button.subviews.flatMap({ $0.subviews }).compactMap({ $0 as? UILabel }) {
                label.textColor = button.isSelected ? Theme.accent : Theme.text2
            }
            button.tintColor = button.isSelected ? Theme.accent : Theme.text2
        }
    }

    private func updateVisibility(showing controller: UIViewController? = nil) {
        guard let navigation = selectedViewController as? UINavigationController else { return }
        capsule.isHidden = (controller ?? navigation.topViewController) !== navigation.viewControllers.first
    }

    func navigationController(_ navigationController: UINavigationController,
                              willShow viewController: UIViewController, animated: Bool) {
        guard navigationController === selectedViewController else { return }
        updateVisibility(showing: viewController)
    }

    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController, animated: Bool) {
        updateVisibility()
    }
}
