//
//  BezierPath+Projector.swift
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

//  Nearest points for many queries against one path: the path's curves go
//  into a tree of bounding boxes once, and each query descends it nearest
//  box first, skipping every box farther than the best distance so far. A
//  query then solves only the few curves near the answer, instead of
//  checking every curve as `BezierPath.project(_:)` does.

/// A path indexed for repeated nearest-point queries.
public struct PathProjector: Sendable {

    /// A box around a node's curves. Leaves hold `count` curves from
    /// `first`; inner nodes have their first child next and their second
    /// at `first`.
    struct Node: Sendable {
        var minX, minY, maxX, maxY: Double
        var first: Int32
        var count: Int32

        @inline(__always)
        mutating func include(_ other: Node) {
            minX = Swift.min(minX, other.minX)
            minY = Swift.min(minY, other.minY)
            maxX = Swift.max(maxX, other.maxX)
            maxY = Swift.max(maxY, other.maxY)
        }

        @inline(__always)
        func squaredDistance(to p: Point) -> Double {
            let dx = Swift.max(minX - p.x, 0, p.x - maxX)
            let dy = Swift.max(minY - p.y, 0, p.y - maxY)
            return dx * dx + dy * dy
        }
    }

    /// The curves in tree order, and the path segment each one draws.
    private var curves: [BezierCurve] = []
    private var segmentIndices: [Int32] = []
    private var nodes: [Node] = []

    /// At most this many curves in a leaf.
    private static let leafSize = 4

    public init(_ path: borrowing some SegmentContainer & ~Copyable) {
        var boxes: [Node] = []
        var items: [BezierCurve] = []
        var indices: [Int32] = []
        var all = Node(minX: .infinity, minY: .infinity, maxX: -.infinity, maxY: -.infinity, first: 0, count: 0)
        path.forEachCurve { index, curve in
            let box = Node(
                minX: min4(curve.from.x, curve.control1.x, curve.control2.x, curve.to.x),
                minY: min4(curve.from.y, curve.control1.y, curve.control2.y, curve.to.y),
                maxX: max4(curve.from.x, curve.control1.x, curve.control2.x, curve.to.x),
                maxY: max4(curve.from.y, curve.control1.y, curve.control2.y, curve.to.y),
                first: 0, count: 0
            )
            all.include(box)
            boxes.append(box)
            items.append(curve)
            indices.append(Int32(index))
        }
        guard !boxes.isEmpty else { return }

        // Curves in Z-order of their box centres, so curves near each other
        // sit near each other in the order: halving runs of it makes the
        // tree. Each key holds the Morton code above the curve's number.
        let scaleX = all.maxX > all.minX ? 65535 / (all.maxX - all.minX) : 0
        let scaleY = all.maxY > all.minY ? 65535 / (all.maxY - all.minY) : 0
        var keys: [UInt64] = []
        keys.reserveCapacity(boxes.count)
        for (k, box) in boxes.enumerated() {
            let x = UInt32(((box.minX + box.maxX) / 2 - all.minX) * scaleX)
            let y = UInt32(((box.minY + box.maxY) / 2 - all.minY) * scaleY)
            keys.append(UInt64(Self.spread(x) | Self.spread(y) << 1) << 32 | UInt64(k))
        }
        keys.sort()

        curves.reserveCapacity(boxes.count)
        segmentIndices.reserveCapacity(boxes.count)
        var leafBoxes: [Node] = []
        leafBoxes.reserveCapacity(boxes.count)
        for key in keys {
            let k = Int(truncatingIfNeeded: key & 0xFFFF_FFFF)
            curves.append(items[k])
            segmentIndices.append(indices[k])
            leafBoxes.append(boxes[k])
        }
        nodes.reserveCapacity(2 * boxes.count / Self.leafSize + 1)
        _ = build(leafBoxes, 0, boxes.count)
    }

    /// The bits of a 16-bit value moved to the even positions of 32.
    @inline(__always)
    fileprivate static func spread(_ value: UInt32) -> UInt32 {
        var v = value & 0xFFFF
        v = (v | v << 8) & 0x00FF_00FF
        v = (v | v << 4) & 0x0F0F_0F0F
        v = (v | v << 2) & 0x3333_3333
        v = (v | v << 1) & 0x5555_5555
        return v
    }

    /// Adds the node for curves `lo..<hi` and everything below it, and
    /// returns its box.
    private mutating func build(_ boxes: [Node], _ lo: Int, _ hi: Int) -> Node {
        let here = nodes.count
        nodes.append(Node(minX: .infinity, minY: .infinity, maxX: -.infinity, maxY: -.infinity, first: 0, count: 0))
        var node = nodes[here]
        if hi - lo <= Self.leafSize {
            for k in lo..<hi { node.include(boxes[k]) }
            node.first = Int32(lo)
            node.count = Int32(hi - lo)
        } else {
            let mid = (lo + hi) / 2
            node.include(build(boxes, lo, mid))
            node.first = Int32(nodes.count)
            node.include(build(boxes, mid, hi))
        }
        nodes[here] = node
        return node
    }

    /// The closest point on the path to `point`, or `nil` for a path that
    /// draws nothing. Agrees with `BezierPath.project(_:)`, except that
    /// between curves exactly as close it may pick another.
    public func project(_ point: Point) -> PathProjection? {
        guard !nodes.isEmpty else { return nil }
        var best: PathProjection?
        var bestSquared = Double.infinity
        // Nodes still to visit, with their distances when pushed. The tree
        // is balanced, so its depth stays far below the stack's size.
        var stack = InlineArray<64, (node: Int32, distance: Double)>(repeating: (0, 0))
        var top = 1
        stack[0] = (0, nodes[0].squaredDistance(to: point))
        while top > 0 {
            top -= 1
            let (index, distance) = stack[top]
            guard distance <= bestSquared else { continue }
            let node = nodes[Int(index)]
            if node.count > 0 {
                for k in Int(node.first)..<Int(node.first + node.count) {
                    let curve = curves[k]
                    guard Self.boxDistance(curve, point) <= bestSquared,
                          let projection = curve.project(point, within: bestSquared) else { continue }
                    let squared = projection.distance * projection.distance
                    let segment = Int(segmentIndices[k])
                    if squared < bestSquared || (squared == bestSquared && segment < (best?.location.segmentIndex ?? .max)) {
                        bestSquared = squared
                        best = PathProjection(
                            point: projection.point,
                            location: PathLocation(segmentIndex: segment, t: projection.t),
                            distance: projection.distance
                        )
                    }
                }
                continue
            }
            // Visit the nearer child first: push it last.
            let a = index + 1
            let b = node.first
            let da = nodes[Int(a)].squaredDistance(to: point)
            let db = nodes[Int(b)].squaredDistance(to: point)
            if da <= db {
                if db <= bestSquared { stack[top] = (b, db); top += 1 }
                if da <= bestSquared { stack[top] = (a, da); top += 1 }
            } else {
                if da <= bestSquared { stack[top] = (a, da); top += 1 }
                if db <= bestSquared { stack[top] = (b, db); top += 1 }
            }
        }
        return best
    }

    @inline(__always)
    fileprivate static func boxDistance(_ curve: BezierCurve, _ p: Point) -> Double {
        let minX = min4(curve.from.x, curve.control1.x, curve.control2.x, curve.to.x)
        let maxX = max4(curve.from.x, curve.control1.x, curve.control2.x, curve.to.x)
        let minY = min4(curve.from.y, curve.control1.y, curve.control2.y, curve.to.y)
        let maxY = max4(curve.from.y, curve.control1.y, curve.control2.y, curve.to.y)
        let dx = Swift.max(minX - p.x, 0, p.x - maxX)
        let dy = Swift.max(minY - p.y, 0, p.y - maxY)
        return dx * dx + dy * dy
    }
}
