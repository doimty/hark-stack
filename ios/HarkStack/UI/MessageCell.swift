import UIKit
import CoreText

/// TG ChatMessageBubbleItemNode reference: a continuous silhouette, with a tail only at group end.
final class BubbleView: UIView {
    private let shape = CAShapeLayer()
    var fillColor: UIColor = Theme.bubbleIn { didSet { setNeedsLayout() } }
    var isOutgoing = false { didSet { setNeedsLayout() } }
    var groupFirst = true { didSet { setNeedsLayout() } }
    var groupLast = true { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.addSublayer(shape)
        shape.shadowOpacity = 0.07
        shape.shadowOffset = CGSize(width: 0, height: 1)
        shape.shadowRadius = 1
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        shape.frame = bounds
        shape.fillColor = fillColor.resolvedColor(with: traitCollection).cgColor
        shape.path = bubblePath(in: bounds).cgPath
        shape.shadowPath = shape.path
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        setNeedsLayout()
    }

    private func bubblePath(in rect: CGRect) -> UIBezierPath {
        let path = UIBezierPath()
        let width = rect.width, height = rect.height
        let radius = min(Theme.Layout.bubbleRadius, min(width, height) / 2)
        let small = min(Theme.Layout.joinedRadius, radius)
        let top = groupFirst ? radius : small
        path.move(to: CGPoint(x: radius, y: 0))
        path.addLine(to: CGPoint(x: width - top, y: 0))
        path.addArc(withCenter: CGPoint(x: width - top, y: top), radius: top,
                    startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        if groupLast {
            path.addLine(to: CGPoint(x: width, y: height - 14))
            path.addCurve(to: CGPoint(x: width + 4, y: height - 1),
                          controlPoint1: CGPoint(x: width, y: height - 6),
                          controlPoint2: CGPoint(x: width + 1, y: height - 4))
            path.addQuadCurve(to: CGPoint(x: width - 5, y: height - 2),
                              controlPoint: CGPoint(x: width + 2, y: height + 1))
            path.addQuadCurve(to: CGPoint(x: width - 12, y: height),
                              controlPoint: CGPoint(x: width - 8, y: height))
        } else {
            path.addLine(to: CGPoint(x: width, y: height - small))
            path.addArc(withCenter: CGPoint(x: width - small, y: height - small), radius: small,
                        startAngle: 0, endAngle: .pi / 2, clockwise: true)
        }
        path.addLine(to: CGPoint(x: radius, y: height))
        path.addArc(withCenter: CGPoint(x: radius, y: height - radius), radius: radius,
                    startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: 0, y: radius))
        path.addArc(withCenter: CGPoint(x: radius, y: radius), radius: radius,
                    startAngle: .pi, endAngle: -.pi / 2, clockwise: true)
        path.close()
        if !isOutgoing {
            path.apply(CGAffineTransform(translationX: width, y: 0).scaledBy(x: -1, y: 1))
        }
        return path
    }
}

/// Ticks drawn as vector paths (check / double-check / clock).
final class TicksView: UIView {
    enum Kind { case clock, single, double, none }
    var kind: Kind = .none { didSet { setNeedsDisplay(); isHidden = kind == .none } }
    var color: UIColor = Theme.metaOut { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: 16, height: 11) }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        color.setStroke()
        let path = UIBezierPath()
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        switch kind {
        case .clock:
            let circle = UIBezierPath(ovalIn: CGRect(x: 3, y: 0.75, width: 9.5, height: 9.5))
            circle.lineWidth = 1.4
            circle.stroke()
            path.move(to: CGPoint(x: 7.5, y: 3))
            path.addLine(to: CGPoint(x: 7.5, y: 6))
            path.addLine(to: CGPoint(x: 9.5, y: 7.5))
            path.stroke()
        case .single:
            path.move(to: CGPoint(x: 2, y: 6))
            path.addLine(to: CGPoint(x: 6, y: 9.5))
            path.addLine(to: CGPoint(x: 14, y: 1.5))
            path.stroke()
        case .double:
            path.move(to: CGPoint(x: 1, y: 6))
            path.addLine(to: CGPoint(x: 4.5, y: 9.5))
            path.addLine(to: CGPoint(x: 12, y: 1.5))
            path.move(to: CGPoint(x: 7, y: 8))
            path.addLine(to: CGPoint(x: 8.5, y: 9.5))
            path.addLine(to: CGPoint(x: 15.5, y: 2.5))
            path.stroke()
        case .none:
            break
        }
    }
}

final class MessageCell: UITableViewCell {
    private let bubble = BubbleView()
    private let textView = UITextView()
    private let metaLabel = UILabel()
    private let ticks = TicksView()
    private lazy var status = UIStackView(arrangedSubviews: [metaLabel, ticks])
    private let alertButton = UIButton(type: .system)
    private let mediaStack = UIStackView()
    private var bubbleLeading: NSLayoutConstraint!
    private var bubbleTrailing: NSLayoutConstraint!
    private var bubbleTop: NSLayoutConstraint!
    private var bubbleWidth: NSLayoutConstraint!
    private var mediaTop: NSLayoutConstraint!
    private var noMedia: NSLayoutConstraint!
    private var textTop: NSLayoutConstraint!
    private var textHeight: NSLayoutConstraint!
    private var textBottom: NSLayoutConstraint!
    private var measuredWidth: CGFloat = 0
    var onAlert: (() -> Void)?
    var onLink: ((URL) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        contentView.addSubview(bubble)
        bubble.translatesAutoresizingMaskIntoConstraints = false
        let edge = Theme.Layout.bubbleEdge
        bubbleLeading = bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: edge)
        bubbleTrailing = bubble.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -edge)
        bubbleTop = bubble.topAnchor.constraint(equalTo: contentView.topAnchor)
        bubbleWidth = bubble.widthAnchor.constraint(equalToConstant: 100)
        let bottom = bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        bottom.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            bubbleTop, bottom, bubbleWidth,
        ])

        mediaStack.axis = .vertical
        mediaStack.spacing = 4
        bubble.addSubview(mediaStack)
        mediaStack.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.textContainer.widthTracksTextView = false
        textView.font = Theme.Font.body
        textView.textColor = Theme.text
        textView.linkTextAttributes = [
            .foregroundColor: Theme.accent,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        textView.delegate = self
        bubble.addSubview(textView)
        textView.translatesAutoresizingMaskIntoConstraints = false

        metaLabel.font = Theme.Font.timestamp
        status.alignment = .center
        status.spacing = 3
        status.isUserInteractionEnabled = false
        status.isLayoutMarginsRelativeArrangement = true
        status.insetsLayoutMarginsFromSafeArea = false
        Theme.round(status, radius: 9)
        bubble.addSubview(status)
        status.translatesAutoresizingMaskIntoConstraints = false

        alertButton.setImage(UIImage(systemName: "exclamationmark.circle.fill", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)), for: .normal)
        alertButton.tintColor = Theme.danger
        alertButton.accessibilityLabel = "发送未确认，点按处理"
        alertButton.addAction(UIAction { [weak self] _ in self?.onAlert?() }, for: .touchUpInside)
        contentView.addSubview(alertButton)
        alertButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            alertButton.widthAnchor.constraint(equalToConstant: 36),
            alertButton.heightAnchor.constraint(equalToConstant: 36),
            alertButton.trailingAnchor.constraint(equalTo: bubble.leadingAnchor),
            alertButton.bottomAnchor.constraint(equalTo: bubble.bottomAnchor),
        ])

        let padding = Theme.Layout.bubblePadding
        mediaTop = mediaStack.topAnchor.constraint(equalTo: bubble.topAnchor)
        noMedia = mediaStack.heightAnchor.constraint(equalToConstant: 0)
        textTop = textView.topAnchor.constraint(equalTo: mediaStack.bottomAnchor)
        textHeight = textView.heightAnchor.constraint(equalToConstant: 0)
        textBottom = textView.bottomAnchor.constraint(equalTo: bubble.bottomAnchor)
        NSLayoutConstraint.activate([
            mediaStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 4),
            mediaStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -4),
            mediaTop, textTop, textHeight, textBottom,
            textView.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: padding.left),
            textView.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -padding.right),
            status.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -10),
            status.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -6),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        for sub in mediaStack.arrangedSubviews {
            mediaStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        onAlert = nil
        onLink = nil
    }

    func configure(message: ChatMessage, groupFirst: Bool, groupLast: Bool,
                   legacy: Bool, highlight: String?, cookieHeader: String?, rowWidth: CGFloat) {
        let outgoing = message.isUser
        let identifier = message.serverId ?? message.clientId ?? String(message.createdAtMs)
        accessibilityIdentifier = "message.\(identifier)"
        textView.accessibilityIdentifier = "message.text.\(identifier)"
        status.accessibilityIdentifier = "message.status.\(identifier)"
        status.accessibilityValue = message.effectiveState?.rawValue
        bubble.isOutgoing = outgoing
        bubble.groupFirst = groupFirst
        bubble.groupLast = groupLast
        bubble.fillColor = outgoing ? Theme.bubbleOut : Theme.bubbleIn
        bubbleTop.constant = groupFirst ? Theme.Layout.groupGap : Theme.Layout.messageGap
        bubbleLeading.isActive = !outgoing
        bubbleTrailing.isActive = outgoing
        measuredWidth = 0

        mediaStack.isHidden = message.media.isEmpty
        noMedia.isActive = mediaStack.isHidden
        mediaTop.constant = mediaStack.isHidden ? 0 : 4
        let mediaOnly = !message.media.isEmpty && message.content.isEmpty
        let photoStatus = mediaOnly && message.media.last?.kind == "image"
        textTop.constant = mediaOnly ? 0 : Theme.Layout.bubblePadding.top

        // Text with links / finder highlight
        textView.attributedText = Self.attributedText(message.content, highlight: highlight)
        textView.isHidden = message.content.isEmpty

        metaLabel.text = Format.clock(message.createdAtMs)
        metaLabel.isHidden = metaLabel.text?.isEmpty != false
        metaLabel.textColor = photoStatus ? .white : (outgoing ? Theme.metaOut : Theme.metaIn)
        ticks.color = photoStatus ? .white : Theme.metaOut
        status.backgroundColor = photoStatus ? Theme.photoMetaBg : .clear
        status.layoutMargins = photoStatus ? UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6) : .zero
        if outgoing && !legacy {
            switch message.effectiveState {
            case .pending: ticks.kind = .clock
            case .sent: ticks.kind = .single
            case .synced: ticks.kind = .double
            case .failed, .unknown: ticks.kind = .none
            case nil: ticks.kind = .single
            }
        } else {
            ticks.kind = .none
        }
        status.isHidden = metaLabel.isHidden && ticks.isHidden
        for (index, media) in message.media.enumerated() {
            let item = makeMediaView(media, cookieHeader: cookieHeader)
            if media.kind == "image" {
                mediaStack.addArrangedSubview(item)
            } else {
                let file = UIStackView(arrangedSubviews: [item])
                file.isLayoutMarginsRelativeArrangement = true
                let inset = mediaOnly && index == message.media.count - 1 ? statusSpace.width : 0
                file.layoutMargins = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8 + inset)
                mediaStack.addArrangedSubview(file)
            }
        }
        let showAlert = outgoing && message.clientId != nil
            && (message.state == .failed || message.state == .unknown)
        alertButton.isHidden = !showAlert
        measure(for: rowWidth)
    }

    private var statusSpace: CGSize {
        guard !status.isHidden else { return .zero }
        let size = status.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: ceil(size.width) + 8, height: ceil(size.height))
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize,
                                          withHorizontalFittingPriority horizontal: UILayoutPriority,
                                          verticalFittingPriority vertical: UILayoutPriority) -> CGSize {
        measure(for: targetSize.width > 0 ? targetSize.width : bounds.width)
        return super.systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: horizontal,
                                             verticalFittingPriority: vertical)
    }

    override func layoutSubviews() {
        measure(for: bounds.width)
        super.layoutSubviews()
    }

    // TG ChatMessageTextBubbleContentNode reference: float the status into the last line.
    // Use the displaying TextKit container so links, emoji and highlights wrap identically.
    private func measure(for width: CGFloat) {
        guard width > 0, width != measuredWidth else { return }
        measuredWidth = width
        let padding = Theme.Layout.bubblePadding.left + Theme.Layout.bubblePadding.right
        let limit = floor(width * Theme.Layout.bubbleFraction)
        let minimum = mediaStack.isHidden ? 44 : min(248, limit)
        let reserve = statusSpace
        guard !textView.isHidden else {
            bubbleWidth.constant = max(minimum, reserve.width + padding)
            textHeight.constant = mediaStack.isHidden ? ceil(Theme.Font.body.lineHeight) : 0
            textBottom.constant = mediaStack.isHidden ? -Theme.Layout.bubblePadding.bottom : -4
            return
        }

        let container = textView.textContainer
        let manager = textView.layoutManager
        let storage = textView.textStorage
        func textMetrics() -> (width: CGFloat, trailingEnd: CGFloat, hasRTL: Bool) {
            let count = manager.numberOfGlyphs
            var width: CGFloat = 0
            var trailingEnd: CGFloat = 0
            var hasRTL = false
            manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: count)) {
                _, usedRect, _, glyphRange, _ in
                // maxX includes the unused leading space of right-aligned RTL
                // lines. Only the actual line width should size the bubble.
                width = max(width, usedRect.width)
                trailingEnd = usedRect.maxX
                if !hasRTL {
                    let range = manager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
                    let line = CTLineCreateWithAttributedString(storage.attributedSubstring(from: range))
                    let runs = CTLineGetGlyphRuns(line) as NSArray
                    if let first = runs.firstObject {
                        let run = first as! CTRun
                        hasRTL = CTRunGetStatus(run).contains(.rightToLeft)
                    }
                }
            }
            return (width, trailingEnd, hasRTL)
        }

        let available = max(1, limit - padding)
        container.size = CGSize(width: available, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let initial = textMetrics()
        // Telegram-iOS 871072ba, ChatMessageTextBubbleContentNode L675–681:
        // an RTL text segment always reserves a separate date/status row.
        let desired = ceil(max(initial.width, initial.hasRTL ? reserve.width : initial.trailingEnd + reserve.width))
        let bodyWidth = min(available, max(minimum - padding, desired))
        container.size = CGSize(width: bodyWidth, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let finalMetrics = textMetrics()
        let needsStatusRow = reserve.height > 0
            && (finalMetrics.hasRTL || finalMetrics.trailingEnd + reserve.width > bodyWidth)
        bubbleWidth.constant = bodyWidth + padding
        textHeight.constant = ceil(manager.usedRect(for: container).height)
        textBottom.constant = -Theme.Layout.bubblePadding.bottom - (needsStatusRow ? reserve.height : 0)
    }

    private func makeMediaView(_ media: MediaAttachment, cookieHeader: String?) -> UIView {
        if media.kind == "image" {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            Theme.round(imageView)
            imageView.backgroundColor = Theme.field
            imageView.heightAnchor.constraint(equalToConstant: 200).isActive = true
            imageView.accessibilityLabel = "附件"
            ImageLoader.shared.load(urlString: media.url, cookieHeader: cookieHeader) { image in
                imageView.image = image
            }
            return imageView
        }
        if media.url.hasPrefix("https://") {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .center
            let circle = UILabel()
            circle.text = Format.fileExtLabel(media.name ?? media.url)
            circle.font = .systemFont(ofSize: 11, weight: .semibold)
            circle.textColor = .white
            circle.textAlignment = .center
            circle.backgroundColor = Theme.accent
            circle.layer.cornerRadius = 22
            circle.clipsToBounds = true
            circle.widthAnchor.constraint(equalToConstant: 44).isActive = true
            circle.heightAnchor.constraint(equalToConstant: 44).isActive = true
            let labels = UIStackView()
            labels.axis = .vertical
            let name = UILabel()
            name.text = media.name ?? "打开附件"
            name.font = Theme.Font.emphasis
            name.textColor = Theme.text
            name.lineBreakMode = .byTruncatingTail
            let sub = UILabel()
            sub.text = "点按打开"
            sub.font = Theme.Font.detail
            sub.textColor = Theme.text2
            labels.addArrangedSubview(name)
            labels.addArrangedSubview(sub)
            row.addArrangedSubview(circle)
            row.addArrangedSubview(labels)
            let tap = UITapGestureRecognizer(target: self, action: #selector(mediaTapped(_:)))
            row.addGestureRecognizer(tap)
            row.isUserInteractionEnabled = true
            row.accessibilityHint = media.url
            return row
        }
        let label = UILabel()
        label.text = "附件暂不支持预览"
        label.font = Theme.Font.detail
        label.textColor = Theme.text2
        return label
    }

    @objc private func mediaTapped(_ gesture: UITapGestureRecognizer) {
        guard let hint = gesture.view?.accessibilityHint, let url = URL(string: hint) else { return }
        onLink?(url)
    }

    static func attributedText(_ content: String, highlight: String?) -> NSAttributedString {
        let base: [NSAttributedString.Key: Any] = [
            .font: Theme.Font.body,
            .foregroundColor: Theme.text,
        ]
        let result = NSMutableAttributedString(string: content, attributes: base)
        if let highlight, !highlight.isEmpty {
            var searchRange = NSRange(location: 0, length: result.length)
            while true {
                let found = (content as NSString).range(
                    of: highlight, options: .caseInsensitive, range: searchRange)
                if found.location == NSNotFound { break }
                result.addAttribute(.backgroundColor, value: Theme.markBg, range: found)
                let next = found.location + found.length
                if next >= result.length { break }
                searchRange = NSRange(location: next, length: result.length - next)
            }
            return result
        }
        // Linkify https:// runs terminated by whitespace or <>「」。，！？”）
        let terminators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "<>「」。，！？”）"))
        var searchStart = content.startIndex
        while let range = content.range(of: "https://", range: searchStart..<content.endIndex) {
            var end = range.upperBound
            while end < content.endIndex,
                  content[end].unicodeScalars.allSatisfy({ !terminators.contains($0) }) {
                end = content.index(after: end)
            }
            let urlString = String(content[range.lowerBound..<end])
            if urlString.count > 8, let url = URL(string: urlString) {
                let nsRange = NSRange(range.lowerBound..<end, in: content)
                result.addAttribute(.link, value: url, range: nsRange)
            }
            searchStart = end
        }
        return result
    }
}

extension MessageCell: UITextViewDelegate {
    func textView(_ textView: UITextView, shouldInteractWith URL: URL,
                  in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
        onLink?(URL)
        return false
    }
}
