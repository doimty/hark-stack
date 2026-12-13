import UIKit

/// TG bubble: radius 17, inner corners 6 within group, tail wedge on
/// group-last, time+ticks inside bottom-right.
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
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        shape.frame = bounds
        shape.fillColor = fillColor.resolvedColor(with: traitCollection).cgColor
        shape.path = bubblePath(in: bounds).cgPath
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        setNeedsLayout()
    }

    private func bubblePath(in rect: CGRect) -> UIBezierPath {
        let r: CGFloat = 17
        let small: CGFloat = 6
        // Corner radii: TL TR BR BL
        var tl = r, tr = r, br = r, bl = r
        if isOutgoing {
            if !groupFirst { tr = small }
            if !groupLast { br = small } else { br = 0 }
        } else {
            if !groupFirst { tl = small }
            if !groupLast { bl = small } else { bl = 0 }
        }
        let path = UIBezierPath()
        let w = rect.width, h = rect.height
        path.move(to: CGPoint(x: tl, y: 0))
        path.addLine(to: CGPoint(x: w - tr, y: 0))
        path.addArc(withCenter: CGPoint(x: w - tr, y: tr), radius: tr,
                    startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: w, y: h - br))
        if br > 0 {
            path.addArc(withCenter: CGPoint(x: w - br, y: h - br), radius: br,
                        startAngle: 0, endAngle: .pi / 2, clockwise: true)
        } else {
            path.addLine(to: CGPoint(x: w, y: h))
        }
        path.addLine(to: CGPoint(x: bl, y: h))
        if bl > 0 {
            path.addArc(withCenter: CGPoint(x: bl, y: h - bl), radius: bl,
                        startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        } else {
            path.addLine(to: CGPoint(x: 0, y: h))
        }
        path.addLine(to: CGPoint(x: 0, y: tl))
        path.addArc(withCenter: CGPoint(x: tl, y: tl), radius: tl,
                    startAngle: .pi, endAngle: -.pi / 2, clockwise: true)
        path.close()

        // Tail wedge on group-last: 9x17, offset beyond bubble edge.
        if groupLast {
            let tail = UIBezierPath()
            if isOutgoing {
                // M0 0 C0 9 3 14 9 17 H0 Z, anchored at bottom-right corner,
                // extending 8pt right and 17pt up from bottom.
                let ox = w - 1
                let oy = h - 17
                tail.move(to: CGPoint(x: ox, y: oy))
                tail.addCurve(to: CGPoint(x: ox + 9, y: oy + 17),
                              controlPoint1: CGPoint(x: ox, y: oy + 9),
                              controlPoint2: CGPoint(x: ox + 3, y: oy + 14))
                tail.addLine(to: CGPoint(x: ox, y: oy + 17))
                tail.close()
            } else {
                let ox: CGFloat = 1
                let oy = h - 17
                tail.move(to: CGPoint(x: ox, y: oy))
                tail.addCurve(to: CGPoint(x: ox - 9, y: oy + 17),
                              controlPoint1: CGPoint(x: ox, y: oy + 9),
                              controlPoint2: CGPoint(x: ox - 3, y: oy + 14))
                tail.addLine(to: CGPoint(x: ox, y: oy + 17))
                tail.close()
            }
            path.append(tail)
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

    override func draw(_ rect: CGRect) {
        color.setStroke()
        let path = UIBezierPath()
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        switch kind {
        case .clock:
            let circle = UIBezierPath(ovalIn: CGRect(x: 2, y: 0, width: 11, height: 11))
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
    private let alertButton = UIButton(type: .system)
    private let mediaStack = UIStackView()
    private var bubbleLeading: NSLayoutConstraint!
    private var bubbleTrailing: NSLayoutConstraint!
    private var bubbleWidth: NSLayoutConstraint!
    var onAlert: (() -> Void)?
    var onLink: ((URL) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        contentView.addSubview(bubble)
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubbleLeading = bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16)
        bubbleTrailing = bubble.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
        bubbleWidth = bubble.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.78)
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 1),
            bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -1),
            bubbleWidth,
            bubble.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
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
        textView.font = .systemFont(ofSize: 17)
        textView.textColor = Theme.text
        textView.linkTextAttributes = [
            .foregroundColor: Theme.accent,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        textView.delegate = self
        bubble.addSubview(textView)
        textView.translatesAutoresizingMaskIntoConstraints = false

        metaLabel.font = .systemFont(ofSize: 12)
        bubble.addSubview(metaLabel)
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        bubble.addSubview(ticks)
        ticks.translatesAutoresizingMaskIntoConstraints = false

        alertButton.setTitle("!", for: .normal)
        alertButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .bold)
        alertButton.setTitleColor(.white, for: .normal)
        alertButton.backgroundColor = Theme.danger
        alertButton.layer.cornerRadius = 10
        alertButton.accessibilityLabel = "发送未确认，点按处理"
        alertButton.addAction(UIAction { [weak self] _ in self?.onAlert?() }, for: .touchUpInside)
        contentView.addSubview(alertButton)
        alertButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            alertButton.widthAnchor.constraint(equalToConstant: 20),
            alertButton.heightAnchor.constraint(equalToConstant: 20),
            alertButton.trailingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: -6),
            alertButton.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -4),
        ])

        NSLayoutConstraint.activate([
            mediaStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 6),
            mediaStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -6),
            mediaStack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 4),
            textView.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 12),
            textView.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -12),
            textView.topAnchor.constraint(equalTo: mediaStack.bottomAnchor, constant: 2),
            metaLabel.trailingAnchor.constraint(equalTo: ticks.leadingAnchor, constant: -3),
            metaLabel.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -5),
            ticks.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -10),
            ticks.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -6),
            ticks.widthAnchor.constraint(equalToConstant: 16),
            ticks.heightAnchor.constraint(equalToConstant: 11),
        ])
        // Text bottom leaves room for meta row.
        textView.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -18).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        for sub in mediaStack.arrangedSubviews {
            mediaStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        onAlert = nil
    }

    func configure(message: ChatMessage, groupFirst: Bool, groupLast: Bool,
                   legacy: Bool, highlight: String?, cookieHeader: String?) {
        let outgoing = message.isUser
        bubble.isOutgoing = outgoing
        bubble.groupFirst = groupFirst
        bubble.groupLast = groupLast
        bubble.fillColor = outgoing ? Theme.bubbleOut : Theme.bubbleIn
        bubbleLeading.isActive = !outgoing
        bubbleTrailing.isActive = outgoing

        // Media
        for media in message.media {
            mediaStack.addArrangedSubview(makeMediaView(media, cookieHeader: cookieHeader))
        }
        mediaStack.isHidden = message.media.isEmpty

        // Text with links / finder highlight
        textView.attributedText = Self.attributedText(message.content, highlight: highlight)
        textView.isHidden = message.content.isEmpty

        metaLabel.text = Format.clock(message.createdAtMs)
        metaLabel.textColor = outgoing ? Theme.metaOut : Theme.metaIn
        ticks.color = Theme.metaOut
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
        let showAlert = outgoing && message.clientId != nil
            && (message.state == .failed || message.state == .unknown)
        alertButton.isHidden = !showAlert
    }

    private func makeMediaView(_ media: MediaAttachment, cookieHeader: String?) -> UIView {
        if media.kind == "image" {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = 12
            imageView.backgroundColor = Theme.field
            imageView.heightAnchor.constraint(equalToConstant: 200).isActive = true
            imageView.widthAnchor.constraint(equalToConstant: 240).isActive = true
            imageView.accessibilityLabel = "附件"
            ImageLoader.load(urlString: media.url, cookieHeader: cookieHeader) { image in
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
            name.font = .systemFont(ofSize: 16, weight: .semibold)
            name.textColor = Theme.text
            name.lineBreakMode = .byTruncatingTail
            let sub = UILabel()
            sub.text = "点按打开"
            sub.font = .systemFont(ofSize: 14)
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
        label.font = .systemFont(ofSize: 14)
        label.textColor = Theme.text2
        return label
    }

    @objc private func mediaTapped(_ gesture: UITapGestureRecognizer) {
        guard let hint = gesture.view?.accessibilityHint, let url = URL(string: hint) else { return }
        onLink?(url)
    }

    static func attributedText(_ content: String, highlight: String?) -> NSAttributedString {
        let base: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 17),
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

/// Simple image loader with session cookie for app.hark.com hosts.
enum ImageLoader {
    private static let cache = NSCache<NSString, UIImage>()
    static func load(urlString: String, cookieHeader: String?,
                     completion: @escaping (UIImage?) -> Void) {
        if urlString.hasPrefix("data:"),
           let comma = urlString.firstIndex(of: ","),
           let data = Data(base64Encoded: String(urlString[urlString.index(after: comma)...])) {
            completion(UIImage(data: data))
            return
        }
        if let cached = cache.object(forKey: urlString as NSString) {
            completion(cached)
            return
        }
        guard let url = URL(string: urlString), url.scheme == "https" else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url)
        request.setValue(HarkAPI.safariUA, forHTTPHeaderField: "User-Agent")
        if url.host == "app.hark.com", let cookieHeader {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let image = data.flatMap { UIImage(data: $0) }
            if let image { cache.setObject(image, forKey: urlString as NSString) }
            DispatchQueue.main.async { completion(image) }
        }.resume()
    }
}
