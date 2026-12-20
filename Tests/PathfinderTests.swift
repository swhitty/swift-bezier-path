//
//  PathfinderTests.swift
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

//  Pathfinder operations checked point by point against which shapes
//  contain each point: Divide's faces are disjoint, cover exactly the
//  filled area, and each is filled by one set of shapes; Trim, Merge and
//  Crop keep each point for the shape (or group) showing on top there.

@testable import BezierPath
import Testing

struct PathfinderTests {

    struct Stack: Sendable, CustomTestStringConvertible {
        var name: String
        var shapes: [String]

        var testDescription: String { name }

        func make() -> UniqueArray<BezierPath> {
            var result = UniqueArray<BezierPath>(capacity: shapes.count)
            for data in shapes { result.append(PathFixture(name: name, data: data, kinds: [], notes: "").path) }
            return result
        }

        static let all: [Stack] = PathPair.all.map { Stack(name: $0.name, shapes: [$0.a, $0.b]) } + [
            Stack(name: "three-circles", shapes: [
                Shapes.circle(cx: 80, cy: 80, r: 50),
                Shapes.circle(cx: 130, cy: 80, r: 50),
                Shapes.circle(cx: 105, cy: 125, r: 50),
            ]),
            Stack(name: "ring-and-bar", shapes: [
                Shapes.circle(cx: 100, cy: 100, r: 70) + " " + Shapes.circle(cx: 100, cy: 100, r: 35, clockwise: false),
                Shapes.rect(x: 20, y: 85, width: 160, height: 30),
                Shapes.star(cx: 100, cy: 100, r: 30, points: 5, step: 2),
            ]),
            Stack(name: "island-in-hole", shapes: [
                Shapes.rect(x: 20, y: 20, width: 160, height: 160) + " " + Shapes.rect(x: 50, y: 50, width: 100, height: 100, clockwise: false),
                Shapes.circle(cx: 100, cy: 100, r: 20),
                Shapes.rect(x: 160, y: 90, width: 40, height: 20),
            ]),
        ]
    }

    /// Random points around the shapes, away from every outline.
    private func probes(_ shapes: borrowing UniqueArray<BezierPath>, count: Int, seed: UInt64) -> [Point] {
        var lo = Point(Double.infinity, Double.infinity)
        var hi = Point(-Double.infinity, -Double.infinity)
        var outlines: [[BezierPath.Segment]] = []
        for k in 0..<shapes.count {
            if let box = shapes[k].controlBox {
                lo = Point(min(lo.x, box.min.x), min(lo.y, box.min.y))
                hi = Point(max(hi.x, box.max.x), max(hi.y, box.max.y))
            }
            let outline = closedOutline(shapes[k])
            let span = outline.segments
            outlines.append(span.indices.map { span[$0] })
        }
        var rng = SplitMix64(seed: seed)
        var points: [Point] = []
        while points.count < count {
            let p = Point(Double.random(in: (lo.x - 10)...(hi.x + 10), using: &rng), Double.random(in: (lo.y - 10)...(hi.y + 10), using: &rng))
            if outlines.contains(where: { (BezierPath(segments: $0).project(p)?.distance ?? .infinity) < 1e-3 }) { continue }
            points.append(p)
        }
        return points
    }

    private func topmost(_ shapes: borrowing UniqueArray<BezierPath>, _ p: Point, below: Int = .max) -> Int {
        var top = -1
        for k in 0..<min(shapes.count, below) where shapes[k].contains(p) { top = k }
        return top
    }

    @Test(arguments: Stack.all)
    func divideMakesDisjointFacesOfOneCover(_ stack: Stack) {
        let shapes = stack.make()
        let faces = Pathfinder.divide(shapes)
        var cover: [[Int]?] = Array(repeating: nil, count: faces.count)
        for p in probes(shapes, count: 300, seed: 11) {
            let inside = (0..<faces.count).filter { faces[$0].path.contains(p) }
            let covering = (0..<shapes.count).filter { shapes[$0].contains(p) }
            #expect(inside.count == (covering.isEmpty ? 0 : 1), "\(p) in faces \(inside), shapes \(covering)")
            guard let face = inside.first else { continue }
            #expect(faces[face].shape == covering.last, "\(p) face owner")
            if let seen = cover[face] {
                #expect(seen == covering, "\(p): face \(face) is filled by \(seen) and \(covering)")
            } else {
                cover[face] = covering
            }
        }
    }

    @Test(arguments: Stack.all)
    func trimKeepsWhatShows(_ stack: Stack) {
        let shapes = stack.make()
        let trimmed = Pathfinder.trim(shapes)
        #expect(trimmed.count == shapes.count)
        for p in probes(shapes, count: 300, seed: 13) {
            let top = topmost(shapes, p)
            for k in 0..<trimmed.count {
                #expect(trimmed[k].contains(p) == (k == top), "\(p) shape \(k), top \(top)")
            }
        }
    }

    @Test(arguments: Stack.all)
    func mergeJoinsGroups(_ stack: Stack) {
        let shapes = stack.make()
        // The first and last shapes share a group.
        var groups = Array(0..<shapes.count)
        groups[groups.count - 1] = 0
        let merged = Pathfinder.merge(shapes, groups: groups)
        for p in probes(shapes, count: 300, seed: 17) {
            let top = topmost(shapes, p)
            let inside = (0..<merged.count).filter { merged[$0].path.contains(p) }
            if top < 0 {
                #expect(inside.isEmpty, "\(p)")
            } else {
                #expect(inside.count == 1, "\(p) in \(inside)")
                if let piece = inside.first { #expect(groups[merged[piece].shape] == groups[top], "\(p)") }
            }
        }
    }

    @Test(arguments: Stack.all)
    func cropKeepsWhatShowsInsideTheTop(_ stack: Stack) {
        let shapes = stack.make()
        let cropped = Pathfinder.crop(shapes)
        #expect(cropped.count == shapes.count - 1)
        for p in probes(shapes, count: 300, seed: 19) {
            let inTop = shapes[shapes.count - 1].contains(p)
            let top = topmost(shapes, p, below: shapes.count - 1)
            for k in 0..<cropped.count {
                #expect(cropped[k].contains(p) == (inTop && k == top), "\(p) shape \(k)")
            }
        }
    }

    @Test(arguments: Stack.all)
    func outlineEdgesLieOnOutlines(_ stack: Stack) {
        let shapes = stack.make()
        let outlines = Pathfinder.outline(shapes)
        var all: [[BezierPath.Segment]] = []
        for k in 0..<shapes.count {
            let outline = closedOutline(shapes[k])
            let span = outline.segments
            all.append(span.indices.map { span[$0] })
        }
        var edges = 0
        for k in 0..<outlines.count {
            outlines[k].forEachCurve { _, curve in
                edges += 1
                let p = curve.point(at: 0.5)
                let d = all.map { BezierPath(segments: $0).project(p)?.distance ?? .infinity }.min() ?? .infinity
                #expect(d < 1e-6, "\(p) is \(d) from every outline")
            }
        }
        #expect(edges > 0)
    }

    @Test(arguments: PathFixture.drawable)
    func dividedFacesHaveOneWinding(_ fixture: PathFixture) {
        let path = fixture.path
        let faces = path.divided()
        var shapes = UniqueArray<BezierPath>(capacity: 1)
        shapes.append(path.copy())
        var windings: [Int?] = Array(repeating: nil, count: faces.count)
        for p in probes(shapes, count: 200, seed: 23) {
            let inside = (0..<faces.count).filter { faces[$0].contains(p) }
            let winding = path.windingNumber(at: p)
            #expect(inside.count == (winding != 0 ? 1 : 0), "\(p) winding \(winding) in faces \(inside)")
            guard let face = inside.first else { continue }
            if let seen = windings[face] {
                #expect(seen == winding, "\(p)")
            } else {
                windings[face] = winding
            }
        }
    }

    @Test(arguments: Stack.all)
    func gallery(_ stack: Stack) {
        let shapes = stack.make()
        let colors = ["#2563eb", "#16a34a", "#d97706", "#db2777", "#7c3aed", "#0891b2"]
        let faces = Pathfinder.divide(shapes)
        var svg = SVGDocument("divide · \(stack.name)")
        svg.note("Each face of the shapes, coloured by the topmost shape filling it.")
        for k in 0..<faces.count {
            let color = colors[(faces[k].shape * 2 + k) % colors.count]
            svg.path(faces[k].path, style: SVGDocument.Style(stroke: "#111827", fill: color, fillOpacity: 0.45, strokeWidth: 1.5), anatomy: false)
        }
        SVGOutput.write(svg, to: "pathfinder/\(stack.name)-divide")

        let trimmed = Pathfinder.trim(shapes)
        var trim = SVGDocument("trim · \(stack.name)")
        trim.note("Each shape less what the shapes above it hide.")
        for k in 0..<trimmed.count {
            trim.path(trimmed[k], style: SVGDocument.Style(stroke: "#111827", fill: colors[k % colors.count], fillOpacity: 0.45, strokeWidth: 1.5), anatomy: false)
        }
        SVGOutput.write(trim, to: "pathfinder/\(stack.name)-trim")
    }
}
