import XCTest
import UIKit
@testable import HarkStack

final class ReleaseRefreshTests: XCTestCase {
    @MainActor func testThresholdWhileHeldDoesNotRefreshAndReleaseStartsExactlyOnce() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        scroll.contentInset.top = 44
        scroll.contentOffset.y = -44
        let refresh = ReleaseRefreshControl()
        var calls = 0
        refresh.onRefresh = { calls += 1 }
        refresh.dragBegan(in: scroll)
        scroll.contentOffset.y = -44 - Theme.Layout.Refresh.releaseDistance - 20
        refresh.sendActions(for: .valueChanged)
        refresh.sendActions(for: .valueChanged)
        XCTAssertEqual(calls, 0, "UIKit threshold events while held must never start work")
        refresh.dragEnded(in: scroll)
        refresh.sendActions(for: .valueChanged)
        refresh.dragEnded(in: scroll)
        XCTAssertEqual(calls, 1, "Release and a late UIKit event must not duplicate work")
        refresh.endRefreshing()
    }

    @MainActor func testShortPullAndThresholdRetractionCancelWithoutWork() {
        for crossedThreshold in [false, true] {
            let scroll = UIScrollView()
            let refresh = ReleaseRefreshControl()
            var calls = 0
            refresh.onRefresh = { calls += 1 }
            refresh.dragBegan(in: scroll)
            if crossedThreshold {
                scroll.contentOffset.y = -Theme.Layout.Refresh.releaseDistance - 20
                refresh.sendActions(for: .valueChanged)
            }
            scroll.contentOffset.y = -Theme.Layout.Refresh.releaseDistance + 20
            refresh.dragEnded(in: scroll)
            refresh.sendActions(for: .valueChanged)
            XCTAssertEqual(calls, 0)
            XCTAssertFalse(refresh.isRefreshing)
        }
    }
}
