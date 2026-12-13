import UIKit

/// TG-style bottom sheet: sheet-bg radius 14, centered title, action group,
/// separate cancel group. Presented via UISheetPresentationController (iOS 15).
final class SheetViewController: UIViewController {
    enum ActionStyle { case normal, strong, danger, dangerStrong }

    private let titleText: String
    private let contentStack = UIStackView()
    private let actionsStack = UIStackView()
    private var actionButtons: [UIButton] = []
    private var contentView: UIView?

    init(title: String) {
        self.titleText = title
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 14
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setContent(_ view: UIView) {
        contentView = view
        if isViewLoaded { rebuild() }
    }

    func addAction(title: String, style: ActionStyle, enabled: Bool = true, handler: @escaping () -> Void) {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.isEnabled = enabled
        button.alpha = enabled ? 1 : 0.45
        button.titleLabel?.font = .systemFont(
            ofSize: 17, weight: (style == .strong || style == .dangerStrong) ? .semibold : .regular)
        button.setTitleColor((style == .danger || style == .dangerStrong) ? Theme.danger : Theme.accent,
                             for: .normal)
        button.backgroundColor = Theme.bg
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        button.addAction(UIAction { _ in handler() }, for: .touchUpInside)
        actionButtons.append(button)
        if isViewLoaded { rebuild() }
    }

    func updateActionTitle(at index: Int, title: String) {
        guard actionButtons.indices.contains(index) else { return }
        actionButtons[index].setTitle(title, for: .normal)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.sheetBg
        rebuild()
    }

    private func rebuild() {
        for sub in view.subviews { sub.removeFromSuperview() }
        let scroll = UIScrollView()
        view.addSubview(scroll)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        scroll.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])

        let titleLabel = UILabel()
        titleLabel.text = titleText
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = Theme.text
        titleLabel.textAlignment = .center
        stack.addArrangedSubview(titleLabel)

        if let contentView {
            stack.addArrangedSubview(contentView)
        }

        if !actionButtons.isEmpty {
            let group = UIStackView()
            group.axis = .vertical
            group.spacing = 0
            group.layer.cornerRadius = 12
            group.clipsToBounds = true
            for (i, button) in actionButtons.enumerated() {
                if i > 0 {
                    let sep = UIView()
                    sep.backgroundColor = Theme.sep
                    sep.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                    group.addArrangedSubview(sep)
                }
                group.addArrangedSubview(button)
            }
            stack.addArrangedSubview(group)
        }

        let cancel = UIButton(type: .system)
        cancel.setTitle("取消", for: .normal)
        cancel.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        cancel.setTitleColor(Theme.accent, for: .normal)
        cancel.backgroundColor = Theme.bg
        cancel.layer.cornerRadius = 12
        cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        cancel.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        stack.addArrangedSubview(cancel)
    }
}
