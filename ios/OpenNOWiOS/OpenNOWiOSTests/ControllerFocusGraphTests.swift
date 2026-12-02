import CoreGraphics
import XCTest
@testable import OpenNOWiOS

final class ControllerFocusGraphTests: XCTestCase {
    private typealias Graph = ControllerFocusGraph<String>

    /// Console grid metrics: 100 pt tiles on a 110 pt pitch.
    private static func tile(column: Int, row: Int, span: Int = 1) -> CGRect {
        CGRect(x: CGFloat(column) * 110, y: CGFloat(row) * 110, width: CGFloat(span) * 110 - 10, height: 100)
    }

    private static func graph(_ navigation: Graph.Navigation, _ frames: [String: CGRect],
                              disabled: Set<String> = [], adjustable: Set<String> = []) -> Graph {
        var graph = Graph(navigation: navigation)
        for (id, frame) in frames {
            graph.register(id, enabled: !disabled.contains(id), adjustable: adjustable.contains(id))
            graph.setFrame(frame, for: id)
        }
        return graph
    }

    /// a b c
    /// d e f
    func testFocusGraphGridMoves() {
        var graph = Self.graph(.spatial, [
            "a": Self.tile(column: 0, row: 0), "b": Self.tile(column: 1, row: 0), "c": Self.tile(column: 2, row: 0),
            "d": Self.tile(column: 0, row: 1), "e": Self.tile(column: 1, row: 1), "f": Self.tile(column: 2, row: 1),
        ])
        XCTAssertEqual(graph.reachable, ["a", "b", "c", "d", "e", "f"])
        XCTAssertNil(graph.focused)
        XCTAssertEqual(graph.move(.down), .moved("a"), "the first press only lands on the first tile")
        XCTAssertEqual(graph.move(.right), .moved("b"))
        XCTAssertEqual(graph.move(.right), .moved("c"))
        XCTAssertEqual(graph.move(.down), .moved("f"))
        XCTAssertEqual(graph.move(.left), .moved("e"))
        XCTAssertEqual(graph.move(.left), .moved("d"))
        XCTAssertEqual(graph.move(.up), .moved("a"))
        XCTAssertEqual(graph.move(.down), .moved("d"))
        XCTAssertEqual(graph.focused, "d")
    }

    /// Up and down take the nearest row, then the closest tile in it, as the desktop grid does,
    /// even when no tile in that row sits directly below.
    func testFocusGraphTakesNearestRowThenClosestTile() {
        var graph = Self.graph(.spatial, [
            "a": Self.tile(column: 0, row: 0), "b": Self.tile(column: 1, row: 0), "c": Self.tile(column: 2, row: 0),
            "add": Self.tile(column: 0, row: 1), "far": Self.tile(column: 2, row: 3),
        ])
        XCTAssertTrue(graph.focus("c"))
        XCTAssertEqual(graph.move(.down), .moved("add"), "the next row wins over a tile further down in the column")
        XCTAssertEqual(graph.move(.up), .moved("a"))
        XCTAssertTrue(graph.focus("add"))
        XCTAssertEqual(graph.move(.down), .moved("far"))

        // Within the row, an item that spans the column wins over a closer centre beside it: up
        // from a tile reaches the search bar above it, not the profile chip to the left.
        var header = Self.graph(.spatial, [
            "profile": CGRect(x: 0, y: 0, width: 100, height: 44),
            "search": CGRect(x: 150, y: 0, width: 600, height: 44),
            "tile": Self.tile(column: 1, row: 1),
        ])
        XCTAssertTrue(header.focus("tile"))
        XCTAssertEqual(header.move(.up), .moved("search"))
    }

    /// W W x
    /// c d e
    func testFocusGraphWideItemIsOneStop() {
        var graph = Self.graph(.spatial, [
            "W": Self.tile(column: 0, row: 0, span: 2), "x": Self.tile(column: 2, row: 0),
            "c": Self.tile(column: 0, row: 1), "d": Self.tile(column: 1, row: 1), "e": Self.tile(column: 2, row: 1),
        ])
        XCTAssertEqual(graph.reachable, ["W", "x", "c", "d", "e"])
        XCTAssertTrue(graph.focus("d"))
        XCTAssertEqual(graph.move(.up), .moved("W"), "either column under a wide tile reaches it")
        XCTAssertEqual(graph.move(.right), .moved("x"), "a wide tile is crossed in one press")
        XCTAssertEqual(graph.move(.left), .moved("W"))
        XCTAssertEqual(graph.move(.down), .moved("c"), "down from a wide tile takes its first column")
        XCTAssertEqual(graph.move(.right), .moved("d"))
        XCTAssertEqual(graph.move(.right), .moved("e"))
        XCTAssertEqual(graph.move(.up), .moved("x"))
        XCTAssertTrue(graph.focus("c"))
        XCTAssertEqual(graph.move(.up), .moved("W"))
    }

    func testFocusGraphSkipsDisabledItems() {
        var row = Self.graph(.spatial, [
            "a": Self.tile(column: 0, row: 0), "off": Self.tile(column: 1, row: 0), "c": Self.tile(column: 2, row: 0),
        ], disabled: ["off"])
        XCTAssertEqual(row.reachable, ["a", "c"])
        XCTAssertFalse(row.focus("off"), "a disabled tile cannot take focus")
        XCTAssertTrue(row.focus("a"))
        XCTAssertEqual(row.move(.right), .moved("c"))
        XCTAssertEqual(row.move(.left), .moved("a"))

        var list = Self.graph(.readingOrder, [
            "first": CGRect(x: 0, y: 0, width: 200, height: 44),
            "off": CGRect(x: 0, y: 50, width: 200, height: 44),
            "last": CGRect(x: 0, y: 100, width: 200, height: 44),
        ], disabled: ["off"])
        XCTAssertTrue(list.focus("first"))
        XCTAssertEqual(list.move(.down), .moved("last"))
        XCTAssertEqual(list.move(.up), .moved("first"))

        // A focused item that becomes disabled loses focus: the next press only selects.
        list.register("first", enabled: false)
        list.register("off", enabled: true)
        XCTAssertEqual(list.move(.down), .moved("off"))
        XCTAssertEqual(list.focused, "off")

        // An item with no frame yet cannot be reached either.
        list.register("unplaced", enabled: true)
        XCTAssertFalse(list.isReachable("unplaced"))
        XCTAssertEqual(list.reachable, ["off", "last"])
    }

    func testFocusGraphAdjustsSliders() {
        for navigation in [Graph.Navigation.readingOrder, .spatial] {
            var graph = Self.graph(navigation, [
                "toggle": CGRect(x: 0, y: 0, width: 300, height: 44),
                "slider": CGRect(x: 0, y: 50, width: 300, height: 44),
                "button": CGRect(x: 0, y: 100, width: 300, height: 44),
            ], adjustable: ["slider"])
            XCTAssertTrue(graph.focus("toggle"))
            XCTAssertEqual(graph.move(.down), .moved("slider"), "\(navigation)")
            XCTAssertEqual(graph.move(.left), .adjust("slider", -1), "\(navigation)")
            XCTAssertEqual(graph.move(.right), .adjust("slider", 1), "\(navigation)")
            XCTAssertEqual(graph.focused, "slider", "adjusting keeps focus on the slider")
            XCTAssertEqual(graph.move(.down), .moved("button"), "\(navigation)")
            XCTAssertEqual(graph.move(.up), .moved("slider"), "\(navigation)")
        }
    }

    func testFocusGraphEdgesDoNotWrap() {
        // a b
        // c d e
        var grid = Self.graph(.spatial, [
            "a": Self.tile(column: 0, row: 0), "b": Self.tile(column: 1, row: 0),
            "c": Self.tile(column: 0, row: 1), "d": Self.tile(column: 1, row: 1), "e": Self.tile(column: 2, row: 1),
        ])
        XCTAssertTrue(grid.focus("a"))
        XCTAssertEqual(grid.move(.up), .edge(.up))
        XCTAssertEqual(grid.move(.left), .edge(.left))
        XCTAssertTrue(grid.focus("b"))
        XCTAssertEqual(grid.move(.right), .edge(.right), "the end of a row does not continue on the next")
        XCTAssertEqual(grid.focused, "b")
        XCTAssertTrue(grid.focus("c"))
        XCTAssertEqual(grid.move(.left), .edge(.left), "the start of a row does not go back to the last")
        XCTAssertEqual(grid.move(.down), .edge(.down))
        XCTAssertEqual(grid.focused, "c", "focus stays put at an edge")

        var list = Self.graph(.readingOrder, [
            "first": CGRect(x: 0, y: 0, width: 200, height: 44),
            "last": CGRect(x: 0, y: 50, width: 200, height: 44),
        ])
        XCTAssertTrue(list.focus("first"))
        XCTAssertEqual(list.move(.up), .edge(.up))
        XCTAssertEqual(list.move(.left), .edge(.left))
        XCTAssertTrue(list.focus("last"))
        XCTAssertEqual(list.move(.down), .edge(.down))
        XCTAssertEqual(list.move(.right), .edge(.right))
        XCTAssertEqual(list.focused, "last")
    }

    func testFocusGraphParkedFocusComesBack() {
        var graph = Self.graph(.spatial, [
            "a": Self.tile(column: 0, row: 0), "b": Self.tile(column: 1, row: 0), "c": Self.tile(column: 2, row: 0),
        ])
        graph.park()
        XCTAssertNil(graph.parked, "nothing focused, nothing to park")

        XCTAssertTrue(graph.focus("b"))
        XCTAssertEqual(graph.move(.up), .edge(.up), "the owner moves focus to the nav pill here")
        graph.park()
        XCTAssertNil(graph.focused)
        XCTAssertEqual(graph.parked, "b")
        XCTAssertNil(graph.claimFocus(), "coming back only lands; it does not act")
        XCTAssertEqual(graph.focused, "b", "focus returns to the parked tile, not the first")
        XCTAssertNil(graph.parked)

        graph.park()
        XCTAssertEqual(graph.move(.right), .moved("b"), "a press while parked returns to the tile without moving on")

        graph.park()
        XCTAssertTrue(graph.focus("c"), "a touch or a restore takes over from the parked tile")
        XCTAssertNil(graph.parked)

        graph.park()
        graph.remove("c")
        XCTAssertNil(graph.parked, "a removed tile is no longer parked")
        XCTAssertEqual(graph.move(.down), .moved("a"))
    }

    func testFocusGraphReadingOrderGroupsNearlyAlignedRows() {
        var graph = Self.graph(.readingOrder, [
            "right": CGRect(x: 200, y: 0, width: 100, height: 44),
            "left": CGRect(x: 0, y: 6, width: 100, height: 44),
            "below": CGRect(x: 0, y: 60, width: 300, height: 44),
        ])
        XCTAssertEqual(graph.reachable, ["left", "right", "below"], "centres within 8 pt share a row")
        XCTAssertEqual(graph.move(.right), .moved("left"))
        XCTAssertEqual(graph.move(.right), .moved("right"))
        XCTAssertEqual(graph.move(.right), .moved("below"), "reading order runs on to the next row")
        XCTAssertEqual(graph.move(.left), .moved("right"))
    }

    func testFocusGraphWithNothingReachable() {
        var graph = Self.graph(.spatial, ["off": Self.tile(column: 0, row: 0)], disabled: ["off"])
        XCTAssertEqual(graph.move(.down), .empty)
        XCTAssertNil(graph.claimFocus())
        XCTAssertNil(graph.focused)
        XCTAssertTrue(graph.reachableFrames.isEmpty)

        // The focused item becomes unreachable and nothing else is: still `.empty`, not a move
        // onto the stale item.
        var stale = Self.graph(.spatial, ["a": Self.tile(column: 0, row: 0)])
        XCTAssertTrue(stale.focus("a"))
        stale.register("a", enabled: false)
        XCTAssertEqual(stale.move(.down), .empty)
        XCTAssertEqual(stale.focused, "a", "focus is left as it is")
        XCTAssertNil(stale.claimFocus())
        stale.register("a", enabled: true)
        XCTAssertEqual(stale.move(.down), .edge(.down), "focus resumes on the item once it is reachable again")
    }
}
