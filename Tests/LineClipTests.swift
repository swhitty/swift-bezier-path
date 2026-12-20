//
//  LineClipTests.swift
//  swift-bezier-path
//
//  Created by Simon Whitty on 19/12/26.
//  Copyright 2026 Simon Whitty
//
//  Distributed under the permissive zlib license
//  Get the latest version from here:
//
//  https://github.com/swhitty/swift-bezier-path
//
//  This software is provided 'as-is', without any express or implied
//  warranty.  In no event will the authors be held liable for any damages
//  arising from the use of this software.
//
//  Permission is granted to anyone to use this software for any purpose,
//  including commercial applications, and to alter it and redistribute it
//  freely, subject to the following restrictions:
//
//  1. The origin of this software must not be misrepresented; you must not
//  claim that you wrote the original software. If you use this software
//  in a product, an acknowledgment in the product documentation would be
//  appreciated but is not required.
//
//  2. Altered source versions must be plainly marked as such, and must not be
//  misrepresented as being the original software.
//
//  3. This notice may not be removed or altered from any source distribution.
//

//  Clipping lines and curves to a fill: the parts inside and outside must
//  add up to the whole path, lie on the right side of the clip's outline,
//  and be cut exactly on it.
//
//  CGPath's lineIntersection isn't a usable oracle: it flattens curves, so
//  its cuts lie up to 0.1 off the outline, and it keeps pieces its own
//  contains puts outside (s-curve × pentagram). The gallery draws its
//  result thinly in red for comparison.

@testable import BezierPath
import Testing

#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct LineClipTests {

    enum Clip: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case circle
        case pentagram
        case square

        var testDescription: String { rawValue }

        /// A clip over the middle of the path's box.
        func path(around path: borrowing BezierPath) -> BezierPath {
            let box = path.controlBox ?? (min: Point(0, 0), max: Point(100, 100))
            let c = Point((box.min.x + box.max.x) / 2 + 3, (box.min.y + box.max.y) / 2 + 2)
            let r = max(0.35 * max(box.max.x - box.min.x, box.max.y - box.min.y), 10)
            let data = switch self {
            case .circle: Shapes.circle(cx: c.x, cy: c.y, r: r)
            case .pentagram: Shapes.star(cx: c.x, cy: c.y, r: r * 1.2, points: 5, step: 2)
            case .square: Shapes.rect(x: c.x - r, y: c.y - r * 0.7, width: 2 * r, height: 1.4 * r)
            }
            return PathFixture(name: rawValue, data: data, kinds: [], notes: "").path
        }
    }

    static let rules: [BezierPath.FillRule] = [.nonZero, .evenOdd]

    private func count(_ path: borrowing BezierPath, _ matching: (BezierPath.Segment) -> Bool) -> Int {
        let segments = path.segments
        var total = 0
        for k in segments.indices where matching(segments[k]) { total += 1 }
        return total
    }

    @Test(arguments: PathFixture.drawable, Clip.allCases)
    func partsAddUpToTheWhole(_ fixture: PathFixture, _ clip: Clip) {
        let path = fixture.path
        let region = clip.path(around: path)
        let whole = path.length()
        for rule in Self.rules {
            let inside = path.lineIntersection(region, fillRule: rule).length()
            let outside = path.lineSubtracting(region, fillRule: rule).length()
            #expect(abs(inside + outside - whole) <= 1e-6 * max(whole, 1), "\(rule): \(inside) + \(outside) ≠ \(whole)")
        }
    }

    @Test(arguments: PathFixture.drawable, Clip.allCases)
    func partsLieOnTheirSide(_ fixture: PathFixture, _ clip: Clip) {
        let path = fixture.path
        let region = clip.path(around: path)
        let outline = closedOutline(region)
        for rule in Self.rules {
            for inside in [true, false] {
                let parts = inside ? path.lineIntersection(region, fillRule: rule) : path.lineSubtracting(region, fillRule: rule)
                parts.forEachCurve { _, curve in
                    for t in [0.25, 0.5, 0.75] {
                        let p = curve.point(at: t)
                        if let near = outline.project(p), near.distance < 1e-6 { continue }
                        #expect(region.contains(p, fillRule: rule) == inside, "\(rule) \(inside ? "inside" : "outside") \(p)")
                    }
                }
            }
        }
    }

    /// Each subpath of the result starts and ends at an end of the path or
    /// on the clip's outline.
    @Test(arguments: PathFixture.drawable, Clip.allCases)
    func cutsLieOnTheOutline(_ fixture: PathFixture, _ clip: Clip) {
        let path = fixture.path
        let region = clip.path(around: path)
        let outline = closedOutline(region)
        var ends: [Point] = []
        path.forEachCurve { _, curve in ends += [curve.from, curve.to] }
        for inside in [true, false] {
            let parts = inside ? path.lineIntersection(region) : path.lineSubtracting(region)
            parts.forEachCurve { _, curve in
                for p in [curve.from, curve.to] where !ends.contains(where: { $0.distance(to: p) < 1e-9 }) {
                    let distance = outline.project(p)?.distance ?? .infinity
                    #expect(distance < 1e-7, "\(p) is \(distance) from the outline")
                }
            }
        }
    }

    @Test
    func closedSubpathsInsideStayClosed() {
        let square = PathFixture(name: "", data: Shapes.rect(x: 40, y: 40, width: 20, height: 20), kinds: [], notes: "").path
        let circle = PathFixture(name: "", data: Shapes.circle(cx: 50, cy: 50, r: 40), kinds: [], notes: "").path
        let inside = square.lineIntersection(circle)
        let closes = count(inside) { if case .close = $0 { true } else { false } }
        #expect(closes == 1)
        let outside = square.lineSubtracting(circle)
        let empty = outside.isEmpty
        #expect(empty)
    }

    /// A circle starts at its rightmost point; clipping away its left half
    /// leaves one arc across that start, not two.
    @Test
    func keptStretchAcrossTheStartIsOneSubpath() {
        let circle = PathFixture(name: "", data: Shapes.circle(cx: 50, cy: 50, r: 40), kinds: [], notes: "").path
        let right = PathFixture(name: "", data: Shapes.rect(x: 50, y: 0, width: 100, height: 100), kinds: [], notes: "").path
        let arc = circle.lineIntersection(right)
        let moves = count(arc) { if case .move = $0 { true } else { false } }
        #expect(moves == 1)
        let length = arc.length()
        #expect(abs(length - circle.length() / 2) < 1e-6)
    }

    @Test(arguments: PathFixture.drawable)
    func gallery(_ fixture: PathFixture) {
        let path = fixture.path
        for clip in Clip.allCases {
            let region = clip.path(around: path)
            var svg = SVGDocument("line clip · \(fixture.name) · \(clip.rawValue)")
            svg.note("Parts inside the \(clip.rawValue) (green), outside (orange, dashed), CGPath's inside (thin red); non-zero.")
            svg.path(region, style: SVGDocument.Style(stroke: "#9ca3af", fill: "#9ca3af", fillOpacity: 0.18, strokeWidth: 1), anatomy: false)
            svg.path(path.lineSubtracting(region), style: SVGDocument.Style(stroke: "#d97706", fill: nil, strokeWidth: 2, dashed: true), anatomy: false)
            svg.path(path.lineIntersection(region), style: SVGDocument.Style(stroke: "#15803d", fill: nil, strokeWidth: 4), anatomy: false)
            #if canImport(CoreGraphics)
            svg.path(BezierPath(path.cgPath.lineIntersection(region.cgPath, using: .winding)), style: SVGDocument.Style(stroke: "#dc2626", fill: nil, strokeWidth: 1), anatomy: false)
            #endif
            SVGOutput.write(svg, to: "lineclip/\(fixture.name)-\(clip.rawValue)")
        }
    }
}
