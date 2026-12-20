//
//  RectClipTests.swift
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

//  Clipping to a rectangle: inside it every point keeps its winding number
//  and outside nothing is filled; lines clipped to it match the general
//  line clip against the rectangle as a path.

@testable import BezierPath
import Testing

struct RectClipTests {

    enum Window: String, CaseIterable, Sendable, CustomTestStringConvertible {
        /// Over the middle, cutting the path.
        case middle
        /// Over one corner of the path's box.
        case corner
        /// Around everything.
        case around
        /// Clear of everything.
        case clear

        var testDescription: String { rawValue }

        func rect(around path: borrowing BezierPath) -> Rect {
            let box = path.controlBox ?? (min: Point(0, 0), max: Point(100, 100))
            let (w, h) = (max(box.max.x - box.min.x, 10), max(box.max.y - box.min.y, 10))
            let (x, y) = (box.min.x, box.min.y)
            switch self {
            case .middle: return Rect(min: Point(x + 0.27 * w, y + 0.21 * h), max: Point(x + 0.71 * w, y + 0.77 * h))
            case .corner: return Rect(min: Point(x - 0.1 * w, y - 0.1 * h), max: Point(x + 0.43 * w, y + 0.57 * h))
            case .around: return Rect(min: Point(x - 10, y - 10), max: Point(x + w + 10, y + h + 10))
            case .clear: return Rect(min: Point(x + w + 20, y), max: Point(x + w + 60, y + h))
            }
        }
    }

    private func rectPath(_ rect: Rect) -> BezierPath {
        var path = BezierPath()
        path.move(to: rect.min)
        path.line(to: Point(rect.max.x, rect.min.y))
        path.line(to: rect.max)
        path.line(to: Point(rect.min.x, rect.max.y))
        path.close()
        return path
    }

    /// Random points around the path and the rectangle, away from both.
    private func probes(_ path: borrowing BezierPath, _ rect: Rect, count: Int, seed: UInt64) -> [Point] {
        let box = path.controlBox ?? (min: rect.min, max: rect.max)
        let lo = Point(min(box.min.x, rect.min.x) - 15, min(box.min.y, rect.min.y) - 15)
        let hi = Point(max(box.max.x, rect.max.x) + 15, max(box.max.y, rect.max.y) + 15)
        let outline = closedOutline(path)
        var rng = SplitMix64(seed: seed)
        var points: [Point] = []
        while points.count < count {
            let p = Point(Double.random(in: lo.x...hi.x, using: &rng), Double.random(in: lo.y...hi.y, using: &rng))
            if min(abs(p.x - rect.min.x), abs(p.x - rect.max.x), abs(p.y - rect.min.y), abs(p.y - rect.max.y)) < 1e-3 { continue }
            if let near = outline.project(p), near.distance < 1e-3 { continue }
            points.append(p)
        }
        return points
    }

    @Test(arguments: PathFixture.drawable, Window.allCases)
    func windingsKeptInsideAndGoneOutside(_ fixture: PathFixture, _ window: Window) {
        let path = fixture.path
        let rect = window.rect(around: path)
        let clipped = path.clipped(to: rect)
        for p in probes(path, rect, count: 300, seed: 17) {
            let expected = rect.contains(point: p) ? path.windingNumber(at: p) : 0
            #expect(clipped.windingNumber(at: p) == expected, "\(p)")
        }
    }

    @Test(arguments: PathFixture.drawable, Window.allCases)
    func matchesBooleanIntersection(_ fixture: PathFixture, _ window: Window) {
        let path = fixture.path
        let rect = window.rect(around: path)
        let ours = path.clipped(to: rect)
        for rule in [BezierPath.FillRule.nonZero, .evenOdd] {
            let general = path.intersection(rectPath(rect), fillRule: rule)
            for p in probes(path, rect, count: 150, seed: 23) {
                #expect(ours.contains(p, fillRule: rule) == general.contains(p), "\(rule) \(p)")
            }
        }
    }

    @Test(arguments: PathFixture.drawable, Window.allCases)
    func linesMatchTheGeneralClip(_ fixture: PathFixture, _ window: Window) {
        let path = fixture.path
        let rect = window.rect(around: path)
        let ours = path.lineIntersection(rect).length()
        let general = path.lineIntersection(rectPath(rect)).length()
        #expect(abs(ours - general) <= 1e-6 * max(general, 1), "\(ours) vs \(general)")
        let outside = path.lineSubtracting(rectPath(rect)).length()
        #expect(abs(ours + outside - path.length()) <= 1e-6 * max(path.length(), 1))
    }

    @Test
    func circleInSquareKeepsItsCurves() {
        let circle = PathFixture(name: "", data: Shapes.circle(cx: 50, cy: 50, r: 40), kinds: [], notes: "").path
        let clipped = circle.clipped(to: Rect(min: Point(50, 0), max: Point(100, 100)))
        var curves = 0
        let segments = clipped.segments
        for k in segments.indices {
            if case .curve = segments[k] { curves += 1 }
        }
        // Two quarter circles and the cut along x = 50.
        #expect(curves == 2)
        let length = clipped.length()
        #expect(abs(length - (circle.length() / 2 + 80)) < 1e-9)
    }

    @Test(arguments: PathFixture.drawable)
    func gallery(_ fixture: PathFixture) {
        let path = fixture.path
        let rect = Window.middle.rect(around: path)
        var svg = SVGDocument("rect clip · \(fixture.name)")
        svg.note("The fill (blue) clipped to the rectangle (green); its lines clipped to it (dark).")
        svg.path(path, style: .subject, anatomy: false)
        svg.rect(rect)
        svg.path(path.clipped(to: rect), style: .result, anatomy: false)
        svg.path(path.lineIntersection(rect), style: SVGDocument.Style(stroke: "#111827", fill: nil, strokeWidth: 3), anatomy: false)
        SVGOutput.write(svg, to: "rectclip/\(fixture.name)")
    }
}
