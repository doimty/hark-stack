import UIKit

/// UIRefreshControl can send valueChanged when its threshold is crossed while
/// a finger is still down. It supplies the native pull/progress presentation;
/// the scroll delegate's actual release is the only trigger for network work.
final class ReleaseRefreshControl: UIRefreshControl {
    var onRefresh: (() -> Void)?
    private var dragging = false
    private var running = false
    private var originalTopInset: CGFloat = 0

    override init() {
        super.init()
        addTarget(self, action: #selector(nativeValueChanged), for: .valueChanged)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func nativeValueChanged() {
        // Never dispatch work from valueChanged, including UIKit's late event
        // after release. A below-threshold release must stop its spinner too.
        if !dragging && !running { super.endRefreshing() }
    }

    func dragBegan(in scrollView: UIScrollView) {
        guard !running else { return }
        dragging = true
        originalTopInset = scrollView.adjustedContentInset.top
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled { UIAutomation.beginRefreshGesture(in: scrollView) }
        #endif
    }

    func dragEnded(in scrollView: UIScrollView) {
        guard dragging else { return }
        let distance = max(0, -scrollView.contentOffset.y - originalTopInset)
        dragging = false
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled { UIAutomation.endRefreshGesture() }
        #endif
        guard !running, distance >= Theme.Layout.Refresh.releaseDistance else {
            super.endRefreshing()
            return
        }
        running = true
        beginRefreshing()
        onRefresh?()
    }

    override func endRefreshing() {
        running = false
        super.endRefreshing()
    }
}
