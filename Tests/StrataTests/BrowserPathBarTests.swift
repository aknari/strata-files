import AppKit
import Testing
@testable import Strata

/// The path bar under the file list: a click on a parent folder goes to it; the item on show does not navigate.
@MainActor struct BrowserPathBarTests {
    private func pressable(in view: NSView) -> [NSView] {
        var found: [NSView] = []
        func walk(_ candidate: NSView) {
            if candidate.accessibilityRole() == .button { found.append(candidate) }
            for child in candidate.subviews { walk(child) }
        }
        for child in view.subviews { walk(child) }
        return found
    }

    @Test func parentFoldersNavigateAndTheCurrentItemDoesNot() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "strata-pathbar-\(UUID().uuidString)")
        let parent = root.appending(path: "parent")
        let child = parent.appending(path: "child")
        let item = child.appending(path: "item.txt")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        FileManager.default.createFile(atPath: item.path, contents: Data())

        let bar = BrowserPathBarView()
        bar.frame = NSRect(x: 0, y: 0, width: 900, height: BrowserPathBarView.height)
        var visited: [URL] = []
        bar.onNavigate = { visited.append($0) }
        bar.show(path: item.path)
        bar.layout()

        let buttons = pressable(in: bar)
        let labels = buttons.compactMap { $0.accessibilityLabel() }
        #expect(labels.contains("parent") && labels.contains("child"))
        #expect(!labels.contains("item.txt"))

        let target = try #require(buttons.first { $0.accessibilityLabel() == "parent" })
        #expect(target.accessibilityPerformPress())
        #expect(visited.map(\.path) == [parent.path])
    }
}
