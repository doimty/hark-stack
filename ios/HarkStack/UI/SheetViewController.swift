import UIKit

/// TG ActionSheetController reference: grouped actions and a separate cancel row.
final class SheetViewController: UIViewController {
    enum ActionStyle { case normal, strong, danger, dangerStrong }

    private let titleText: String
    private let subtitleText: String?
    private let stack = UIStackView()
    private var actionButtons: [PressButton] = []
    private var contentView: UIView?

    init(title: String, subtitle: String? = nil) {
        self.titleText = title
        self.subtitleText = subtitle
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = Theme.Layout.sheetRadius
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setContent(_ view: UIView) {
        contentView = view
        if isViewLoaded { rebuild() }
    }

    func addAction(title: String, symbol: String? = nil, style: ActionStyle, enabled: Bool = true,
                   handler: @escaping () -> Void) {
        let button = PressButton(frame: .zero)
        let strong = style == .strong || style == .dangerStrong
        let destructive = style == .danger || style == .dangerStrong
        let primary = style == .strong && enabled
        let foreground = primary ? UIColor.white : (destructive ? Theme.danger : Theme.accent)
        button.setTitle(title, for: .normal)
        button.isEnabled = enabled
        button.titleLabel?.font = strong ? Theme.Font.title : Theme.Font.body
        button.setTitleColor(foreground, for: .normal)
        button.setTitleColor(Theme.text3, for: .disabled)
        button.tintColor = foreground
        button.backgroundColor = primary ? Theme.primaryFill : Theme.sheetCell
        button.pressedFill = primary ? Theme.primaryPressed : Theme.cellPress
        if let symbol {
            button.setImage(UIImage(systemName: symbol, withConfiguration:
                UIImage.SymbolConfiguration(pointSize: Theme.Icon.row, weight: .medium)), for: .normal)
            button.imageEdgeInsets = UIEdgeInsets(top: 0, left: -Theme.Space.xs, bottom: 0, right: Theme.Space.xs)
            button.titleEdgeInsets = UIEdgeInsets(top: 0, left: Theme.Space.xs, bottom: 0, right: -Theme.Space.xs)
        }
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.actionHeight).isActive = true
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
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .onDrag
        view.addSubview(scroll)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
        stack.axis = .vertical
        stack.spacing = Theme.Space.regular
        scroll.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = scroll.contentLayoutGuide
        let frame = scroll.frameLayoutGuide
        let preferred = stack.widthAnchor.constraint(equalTo: frame.widthAnchor,
                                                      constant: -2 * Theme.Layout.pageInset)
        preferred.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: Theme.Space.section),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Theme.Layout.pageInset),
            stack.widthAnchor.constraint(lessThanOrEqualTo: frame.widthAnchor, constant: -2 * Theme.Layout.pageInset),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.Layout.sheetMaximumWidth),
            preferred,
        ])
        rebuild()
    }

    private func rebuild() {
        for item in stack.arrangedSubviews { item.removeFromSuperview() }
        let titleLabel = UILabel()
        titleLabel.text = titleText
        titleLabel.font = Theme.Font.sheetTitle
        titleLabel.textColor = Theme.text
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header
        let header = UIStackView(arrangedSubviews: [titleLabel])
        header.axis = .vertical
        header.spacing = Theme.Space.xs
        if let subtitleText {
            let subtitle = UILabel()
            subtitle.text = subtitleText
            subtitle.font = Theme.Font.preview
            subtitle.textColor = Theme.text2
            subtitle.textAlignment = .center
            subtitle.numberOfLines = 0
            header.addArrangedSubview(subtitle)
        }
        stack.addArrangedSubview(header)
        stack.setCustomSpacing(Theme.Space.page, after: header)

        if let contentView { stack.addArrangedSubview(contentView) }

        if !actionButtons.isEmpty {
            let group = UIStackView()
            group.axis = .vertical
            Theme.round(group)
            for (i, button) in actionButtons.enumerated() {
                if i > 0 {
                    let sep = UIView()
                    sep.backgroundColor = Theme.sep
                    sep.heightAnchor.constraint(equalToConstant: Theme.Layout.pixel).isActive = true
                    group.addArrangedSubview(sep)
                }
                group.addArrangedSubview(button)
            }
            stack.addArrangedSubview(group)
        }

        let cancel = PressButton(frame: .zero)
        cancel.setTitle("取消", for: .normal)
        cancel.titleLabel?.font = Theme.Font.title
        cancel.setTitleColor(Theme.accent, for: .normal)
        cancel.backgroundColor = Theme.sheetCell
        cancel.pressedFill = Theme.cellPress
        Theme.round(cancel)
        cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.touchTarget).isActive = true
        cancel.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        stack.addArrangedSubview(cancel)
    }
}
