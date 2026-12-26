import AppKit
import Foundation
import SwiftUI
import Testing
import VoxFlowCore
@testable import VoxFlow

/// Draws the real screen in a window that is never put on screen, with
/// made-up entries in a temporary folder.
@MainActor
@Suite("Transcript Log screen", .serialized)
struct TranscriptLogScreenTests {
    @MainActor private final class OffscreenLog {
        let log: TranscriptLogCoordinator
        let window: NSWindow
        let directory: URL

        init(entries: Int) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("voxflow-log-screen-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let madeUp = (0..<entries).map { TranscriptLogEntry(timestamp: Date(timeIntervalSince1970: 1_700_000_000 - Double($0) * 60), text: "Made-up entry \($0) with a few more words") }
            try encoder.encode(madeUp).write(to: directory.appendingPathComponent("transcript-log.json"))

            NSApplication.shared.setActivationPolicy(.prohibited)
            log = TranscriptLogCoordinator(directoryURL: directory)
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 520), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: TranscriptLogScreen(log: log))
            settle()
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func settle() {
            for _ in 0..<3 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                window.contentView?.layoutSubtreeIfNeeded()
            }
        }

        /// Grows with every row that is actually built.
        var viewCount: Int {
            func count(_ view: NSView) -> Int { 1 + view.subviews.reduce(0) { $0 + count($1) } }
            return count(window.contentView!)
        }

        var scrollView: NSScrollView? {
            func find(_ view: NSView) -> NSScrollView? {
                (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first
            }
            return find(window.contentView!)
        }

        var scrollPosition: CGFloat? { scrollView?.contentView.bounds.origin.y }

        func scroll(to y: CGFloat) {
            guard let scrollView else { return }
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            settle()
        }
    }

    @Test("a full log only builds the rows near the visible ones, not all 200")
    func fullLogBuildsOnlyNearbyRows() throws {
        let screen = try OffscreenLog(entries: 200)
        #expect(screen.log.entries.count == 200)
        // Every row adds several views, so all 200 rows would be far over 200.
        #expect(screen.viewCount < 200)
    }

    @Test("opens at the newest entry, and an arriving entry leaves it there")
    func opensAtTheTopAndStaysThere() throws {
        let screen = try OffscreenLog(entries: 200)
        #expect(screen.scrollPosition == 0)

        screen.log.append("A new made-up entry")
        screen.settle()

        #expect(screen.log.entries.first?.text == "A new made-up entry")
        #expect(screen.scrollPosition == 0)
    }

    @Test("scrolls to the end and back")
    func scrollsToTheEndAndBack() throws {
        let screen = try OffscreenLog(entries: 200)
        let page = try #require(screen.scrollView).contentView.bounds.height
        // The height of rows not seen yet is an estimate, so keep going
        // until it stops changing.
        var height: CGFloat = 0
        for _ in 0..<50 where height != screen.scrollView!.documentView!.frame.height {
            height = screen.scrollView!.documentView!.frame.height
            screen.scroll(to: height - page)
        }
        #expect(abs(screen.scrollPosition! + page - screen.scrollView!.documentView!.frame.height) < 1)
        #expect(screen.scrollPosition! > page * 10)

        screen.scroll(to: 0)
        #expect(screen.scrollPosition == 0)
    }

    @Test("clearing empties the screen, and it fills again afterwards")
    func clearAndRefill() throws {
        let screen = try OffscreenLog(entries: 200)
        screen.log.clear()
        screen.settle()
        #expect(screen.scrollView == nil)

        screen.log.append("First after clearing")
        screen.settle()
        #expect(screen.scrollView != nil)
    }
}
