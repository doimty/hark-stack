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
        shape.shadowOpacity = Theme.Effect.bubbleShadow
        shape.shadowOffset = CGSize(width: 0, height: Theme.Space.hairline)
        shape.shadowRadius = Theme.Space.hairline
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
            let tail = Theme.Layout.Drawing.self
            func point(_ offset: CGPoint) -> CGPoint { CGPoint(x: width + offset.x, y: height + offset.y) }
            path.addLine(to: CGPoint(x: width, y: height - tail.tailStart))
            path.addCurve(to: point(tail.tailTip), controlPoint1: point(tail.tailControl1),
                          controlPoint2: point(tail.tailControl2))
            path.addQuadCurve(to: point(tail.tailInner), controlPoint: point(tail.tailInnerControl))
            path.addQuadCurve(to: CGPoint(x: width - tail.tailEnd, y: height),
                              controlPoint: CGPoint(x: width - tail.tailEndControl, y: height))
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

    override var intrinsicContentSize: CGSize { Theme.Layout.ticksSize }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: bounds.width / Theme.Layout.Drawing.ticksCanvas.width,
                        y: bounds.height / Theme.Layout.Drawing.ticksCanvas.height)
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
        bubbleWidth = bubble.widthAnchor.constraint(equalToConstant: Theme.Layout.bubbleMinimumWidth)
        let bottom = bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        bottom.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            bubbleTop, bottom, bubbleWidth,
        ])

        mediaStack.axis = .vertical
        mediaStack.spacing = Theme.Space.xs
        bubble.addSubview(mediaStack)
        mediaStack.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.textContainer.widthTracksTextView = false
        textView.font = Theme.Font.message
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
        status.spacing = Theme.Space.xxs
        status.isUserInteractionEnabled = false
        status.isLayoutMarginsRelativeArrangement = true
        status.insetsLayoutMarginsFromSafeArea = false
        Theme.round(status, radius: Theme.Radius.small)
        bubble.addSubview(status)
        status.translatesAutoresizingMaskIntoConstraints = false

        alertButton.setImage(UIImage(systemName: "exclamationmark.circle.fill", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: Theme.Icon.attachment, weight: .semibold)), for: .normal)
        alertButton.tintColor = Theme.danger
        alertButton.accessibilityLabel = "发送未确认，点按处理"
        alertButton.addAction(UIAction { [weak self] _ in self?.onAlert?() }, for: .touchUpInside)
        contentView.addSubview(alertButton)
        alertButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            alertButton.widthAnchor.constraint(equalToConstant: Theme.Layout.touchTarget),
            alertButton.heightAnchor.constraint(equalToConstant: Theme.Layout.touchTarget),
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
            mediaStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: Theme.Space.xs),
            mediaStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -Theme.Space.xs),
            mediaTop, textTop, textHeight, textBottom,
            textView.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: padding.left),
            textView.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -padding.right),
            status.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -Theme.Layout.statusTrailing),
            status.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -Theme.Layout.statusBottom),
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
                   legacy: Bool, highlight: String?, cookieHeader: String?, rowWidth: CGFloat,
                   pendingIsActive: Bool = true) {
        let outgoing = message.isUser
        let displayState: MessageState? = outgoing && message.state == .pending && !pendingIsActive
            ? .unknown : message.effectiveState
        let identifier = message.serverId ?? message.clientId ?? String(message.createdAtMs)
        accessibilityIdentifier = "message.\(identifier)"
        textView.accessibilityIdentifier = "message.text.\(identifier)"
        status.accessibilityIdentifier = "message.status.\(identifier)"
        status.accessibilityValue = displayState?.rawValue
        alertButton.accessibilityIdentifier = "message.recovery.\(identifier)"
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
        mediaTop.constant = mediaStack.isHidden ? 0 : Theme.Space.xs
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
        status.layoutMargins = photoStatus ? UIEdgeInsets(top: Theme.Space.xxs, left: Theme.Space.small,
            bottom: Theme.Space.xxs, right: Theme.Space.small) : .zero
        if outgoing && !legacy {
            switch displayState {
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
                file.layoutMargins = UIEdgeInsets(top: Theme.Space.xs, left: Theme.Space.medium,
                    bottom: Theme.Space.xs, right: Theme.Space.medium + inset)
                mediaStack.addArrangedSubview(file)
            }
        }
        let showAlert = outgoing && message.clientId != nil
            && !legacy && (displayState == .failed || displayState == .unknown)
        alertButton.isHidden = !showAlert
        measure(for: rowWidth)
    }

    private var statusSpace: CGSize {
        guard !status.isHidden else { return .zero }
        let size = status.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: ceil(size.width) + Theme.Layout.statusGap, height: ceil(size.height))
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
        let limit = Theme.Layout.bubbleWidth(for: width)
        let minimum = mediaStack.isHidden ? Theme.Layout.bubbleMinimumWidth : min(Theme.Layout.mediaWidth, limit)
        let reserve = statusSpace
        guard !textView.isHidden else {
            bubbleWidth.constant = max(minimum, reserve.width + padding)
            textHeight.constant = mediaStack.isHidden ? ceil(Theme.Font.message.lineHeight) : 0
            textBottom.constant = mediaStack.isHidden ? -Theme.Layout.bubblePadding.bottom : -Theme.Space.xs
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
        let used = manager.usedRect(for: container)
        let statusRow = needsStatusRow ? reserve.height : 0
        let minimumTextHeight = Theme.Layout.bubbleMinimumHeight
            - Theme.Layout.bubblePadding.top - Theme.Layout.bubblePadding.bottom - statusRow
        textHeight.constant = ceil(max(minimumTextHeight, max(used.maxY,
            manager.extraLineFragmentTextContainer === container ? manager.extraLineFragmentUsedRect.maxY : 0)))
        textBottom.constant = -Theme.Layout.bubblePadding.bottom - statusRow
    }

    private func makeMediaView(_ media: MediaAttachment, cookieHeader: String?) -> UIView {
        if media.kind == "image" {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            Theme.round(imageView)
            imageView.backgroundColor = Theme.field
            imageView.heightAnchor.constraint(equalToConstant: Theme.Layout.mediaHeight).isActive = true
            imageView.accessibilityLabel = "附件"
            ImageLoader.shared.load(urlString: media.url, cookieHeader: cookieHeader) { image in
                imageView.image = image
            }
            return imageView
        }
        if media.url.hasPrefix("https://") {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = Theme.Space.medium
            row.alignment = .center
            let circle = UILabel()
            circle.text = Format.fileExtLabel(media.name ?? media.url)
            circle.font = Theme.Font.timestamp
            circle.textColor = .white
            circle.textAlignment = .center
            circle.backgroundColor = Theme.accent
            circle.layer.cornerRadius = Theme.Layout.fileIcon / 2
            circle.clipsToBounds = true
            circle.widthAnchor.constraint(equalToConstant: Theme.Layout.fileIcon).isActive = true
            circle.heightAnchor.constraint(equalTo: circle.widthAnchor).isActive = true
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
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 0 // Telegram text uses the font's native line metrics.
        let base: [NSAttributedString.Key: Any] = [
            .font: Theme.Font.message,
            .foregroundColor: Theme.text,
            .paragraphStyle: paragraph,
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
