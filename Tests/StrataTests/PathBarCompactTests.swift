import AppKit
import Testing
@testable import Strata

/// The compact path bar shows only the folder on show, with its icon. Its secondary click lists the parent
/// folders from the disk down, as Finder's title does.
@MainActor struct PathBarCompactTests {
    private func makeBar(_ environment: IndependentEnvironment, embedded: Bool = false) -> PathBar {
        let services = environment.services
        return PathBar(preferences: services.preferences, places: services.places, index: services.index,
                       copies: services.copies, names: services.folderNames, clipboard: services.clipboard,
                       embedded: embedded, compact: true)
    }

    @Test(arguments: [false, true])
    func compactBarShowsOnlyTheCurrentFolder(_ embedded: Bool) throws {
        _ = NSApplication.shared
        let environment = try IndependentEnvironment()
        let folder = URL(filePath: "/Users/example/Documents/GitHub/project", directoryHint: .isDirectory)
        let bar = makeBar(environment, embedded: embedded)
        bar.url = folder
        #expect(bar.crumbButtons.count == 1)
        let crumb = try #require(bar.crumbButtons.first)
        #expect(crumb.title == "project")
        #expect(crumb.destination?.path == folder.path)
        #expect(crumb.image != nil)
        #expect(NSApp.sendAction(try #require(crumb.action), to: crumb.target, from: crumb))
        #expect(bar.isEditing)
    }

    @Test(arguments: [false, true])
    func pathMenuListsParentsFromTheDiskDown(_ embedded: Bool) throws {
        _ = NSApplication.shared
        let environment = try IndependentEnvironment()
        let tree = try TestTree("project/")
        let folder = tree.url("project")
        let bar = makeBar(environment, embedded: embedded)
        bar.url = folder
        let menu = bar.pathMenu(for: folder)
        let items = menu.items
        let computer = try #require(items.first)
        #expect(computer.submenu == nil)
        #expect(computer.image != nil)
        #expect(computer.isEnabled)
        #expect((computer.representedObject as? URL)?.standardizedFileURL.path == "/Volumes")
        let pathItems = Array(items.dropFirst()).filter { $0.representedObject is URL }
        #expect(items.count >= 3)
        let paths = pathItems.compactMap { ($0.representedObject as? URL)?.standardizedFileURL.path }
        #expect(paths.count == pathItems.count)
        #expect(paths.first == "/")
        #expect(paths.last == folder.standardizedFileURL.path)
        for (parent, child) in zip(paths, paths.dropFirst()) {
            #expect(URL(filePath: child).deletingLastPathComponent().path == parent)
        }
        #expect(pathItems.last?.title == "project")
        #expect(pathItems.last?.isEnabled == false)
        let parentsEnabled = pathItems.dropLast().allSatisfy { $0.isEnabled }
        #expect(parentsEnabled)
        let allHaveIcons = items.allSatisfy { $0.image != nil }
        #expect(allHaveIcons)

        var went: [URL] = []
        bar.onNavigate = { url, _ in went.append(url) }
        let target = try #require(pathItems.dropLast().last)
        #expect(NSApp.sendAction(try #require(target.action), to: target.target, from: target))
        #expect(went.map(\.standardizedFileURL.path) == [folder.deletingLastPathComponent().standardizedFileURL.path])
    }

    @Test func secondaryClickShowsTheMenuAndTitlesHideIt() throws {
        let environment = try IndependentEnvironment()
        let folder = URL(filePath: "/Users/example/Documents", directoryHint: .isDirectory)
        let bar = makeBar(environment)
        bar.url = folder
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 64),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let root = try #require(window.contentView)
        root.addSubview(bar)
        bar.frame = NSRect(x: 0, y: 0, width: 300, height: 32)
        let point = bar.convert(NSPoint(x: 10, y: 10), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                   eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(bar.menu(for: event)?.items.last?.title == "Documents")
        let crumb = try #require(bar.crumbButtons.first)
        #expect(crumb.menu(for: event)?.items.last?.title == "Documents")
        bar.showTitle("Search", symbol: "magnifyingglass")
        #expect(bar.menu(for: event) == nil)
    }
}
