//
//  BezierPath+Pathfinder.swift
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

//  Illustrator's Pathfinder operations, Divide, Trim, Merge, Crop and
//  Outline, from one planar arrangement of every shape's outline.
//
//  1. Every shape's curves are split where any two cross, as for booleans,
//     and coincident pieces become one edge. Crossing an edge changes each
//     shape's winding number by the pieces of that shape along it; edges
//     that change nothing are dropped.
//  2. Each edge is walked both ways, always turning as sharply left as
//     possible, which traces every face's boundary with the face on the
//     left. Anticlockwise loops are faces; clockwise ones are the outer
//     boundaries of separate clusters, each given to the face around it by
//     a ray from its rightmost point, as for the contour tree.
//  3. Starting outside everything, where every winding is zero, each face's
//     windings follow from a neighbour's and the edge between them: no
//     winding tests at all.
//  4. Each operation labels the faces (by face, by the topmost shape
//     covering it, by that shape's group), and each label's outline is the
//     half-edges with that label on the left and another on the right.

/// Illustrator's Pathfinder operations on shapes stacked in order, the last
/// on top.
public enum Pathfinder {

    /// A piece of a result, with the shape whose appearance it takes.
    public struct Piece: ~Copyable {
        public var path: BezierPath
        public var shape: Int
    }

    /// Every separate face the shapes' outlines make, where any shape is
    /// filled, each with the topmost shape filling it.
    public static func divide(_ shapes: borrowing UniqueArray<BezierPath>, fillRule: BezierPath.FillRule = .nonZero) -> UniqueArray<Piece> {
        let arrangement = Arrangement(shapes)
        var labels = [Int](repeating: -1, count: arrangement.faceCount)
        var owners: [Int] = []
        for face in 0..<arrangement.faceCount {
            let top = arrangement.topmost(face, fillRule)
            guard top >= 0 else { continue }
            labels[face] = owners.count
            owners.append(top)
        }
        return pieces(arrangement.regions(labels, count: owners.count), owners)
    }

    /// Each shape less the parts hidden by shapes above it. One path per
    /// shape, empty where it is wholly hidden.
    public static func trim(_ shapes: borrowing UniqueArray<BezierPath>, fillRule: BezierPath.FillRule = .nonZero) -> UniqueArray<BezierPath> {
        let arrangement = Arrangement(shapes)
        var labels = [Int](repeating: -1, count: arrangement.faceCount)
        for face in 0..<arrangement.faceCount { labels[face] = arrangement.topmost(face, fillRule) }
        return paths(arrangement.regions(labels, count: shapes.count))
    }

    /// Trimmed, then joined where shapes in the same group meet: one piece
    /// per group showing, with the topmost shape of the group. `groups`
    /// gives each shape's group, such as its fill colour.
    public static func merge(
        _ shapes: borrowing UniqueArray<BezierPath>, groups: [Int], fillRule: BezierPath.FillRule = .nonZero
    ) -> UniqueArray<Piece> {
        precondition(groups.count == shapes.count, "one group per shape")
        let arrangement = Arrangement(shapes)
        var labels = [Int](repeating: -1, count: arrangement.faceCount)
        var groupLabel: [(group: Int, label: Int)] = []
        var owners: [Int] = []
        for face in 0..<arrangement.faceCount {
            let top = arrangement.topmost(face, fillRule)
            guard top >= 0 else { continue }
            let group = groups[top]
            if let found = groupLabel.first(where: { $0.group == group }) {
                labels[face] = found.label
                owners[found.label] = max(owners[found.label], top)
            } else {
                labels[face] = owners.count
                groupLabel.append((group, owners.count))
                owners.append(top)
            }
        }
        return pieces(arrangement.regions(labels, count: owners.count), owners)
    }

    /// The shapes beneath the topmost, trimmed and cut to it: one path per
    /// shape but the last.
    public static func crop(_ shapes: borrowing UniqueArray<BezierPath>, fillRule: BezierPath.FillRule = .nonZero) -> UniqueArray<BezierPath> {
        guard shapes.count > 1 else { return UniqueArray() }
        let arrangement = Arrangement(shapes)
        let top = shapes.count - 1
        var labels = [Int](repeating: -1, count: arrangement.faceCount)
        for face in 0..<arrangement.faceCount where arrangement.covers(face, top, fillRule) {
            labels[face] = arrangement.topmost(face, fillRule, below: top)
        }
        return paths(arrangement.regions(labels, count: top))
    }

    /// The outlines of each shape's visible parts as separate open edges,
    /// split wherever other outlines meet them: one path per shape.
    public static func outline(_ shapes: borrowing UniqueArray<BezierPath>, fillRule: BezierPath.FillRule = .nonZero) -> UniqueArray<BezierPath> {
        let arrangement = Arrangement(shapes)
        var result = UniqueArray<BezierPath>(capacity: shapes.count)
        for _ in 0..<shapes.count { result.append(BezierPath()) }
        var tops = [Int](repeating: -1, count: arrangement.faceCount + 1)
        for face in 0..<arrangement.faceCount { tops[face] = arrangement.topmost(face, fillRule) }
        for edge in 0..<arrangement.edgeCount {
            let (left, right) = arrangement.faces(of: edge)
            let a = left >= 0 ? tops[left] : -1
            let b = right >= 0 ? tops[right] : -1
            // Each edge drawn once, by the topmost shape beside it.
            let owner = max(a, b)
            guard owner >= 0 else { continue }
            let curve = arrangement.curve(of: edge)
            result[owner].move(to: curve.from)
            result[owner].append(curve.segment)
        }
        return result
    }

    fileprivate static func pieces(_ regions: [[OutlineLoop]], _ owners: [Int]) -> UniqueArray<Piece> {
        var result = UniqueArray<Piece>(capacity: regions.count)
        for (label, loops) in regions.enumerated() {
            var path = BezierPath()
            for loop in loops { loop.append(to: &path) }
            result.append(Piece(path: path, shape: owners[label]))
        }
        return result
    }

    fileprivate static func paths(_ regions: [[OutlineLoop]]) -> UniqueArray<BezierPath> {
        var result = UniqueArray<BezierPath>(capacity: regions.count)
        for loops in regions {
            var path = BezierPath()
            for loop in loops { loop.append(to: &path) }
            result.append(path)
        }
        return result
    }
}

public extension SegmentContainer where Self: ~Copyable {

    /// The filled area split into every face its outline makes: where the
    /// path crosses itself or its subpaths overlap, each region separately.
    func divided(fillRule: BezierPath.FillRule = .nonZero) -> UniqueArray<BezierPath> {
        var shapes = UniqueArray<BezierPath>(capacity: 1)
        shapes.append(BezierPath(copying: self))
        let arrangement = Arrangement(shapes)
        var labels = [Int](repeating: -1, count: arrangement.faceCount)
        var count = 0
        for face in 0..<arrangement.faceCount where arrangement.covers(face, 0, fillRule) {
            labels[face] = count
            count += 1
        }
        var result = UniqueArray<BezierPath>(capacity: segments.count)
        for loops in arrangement.regions(labels, count: count) {
            var path = BezierPath()
            for loop in loops { loop.append(to: &path) }
            result.append(path)
        }
        return result
    }
}

// MARK: - Arrangement

/// The faces every shape's outline divides the plane into, with each face's
/// winding number for each shape.
struct Arrangement {

    /// An edge walked one way: 2e along edge e's lead piece, 2e + 1 back.
    private struct HalfEdge {
        var curve: BezierCurve
        var start: Int
        var end: Int
    }

    private var halfEdges: [HalfEdge] = []
    /// Per edge: how each shape's winding is higher on the left of its lead
    /// piece than on the right.
    /// Flat: edge e's run is stepStart[e]..<stepStart[e + 1].
    private var stepStart: [Int] = [0]
    private var steps: [(shape: Int32, step: Int32)] = []
    private var loopOf: [Int] = []
    /// Per loop: the face it bounds, or -1 for outside everything.
    private var faceOfLoop: [Int] = []
    /// Per face: its non-zero windings, by shape, as a run of `windings`.
    private var windingRange: [Range<Int>] = []
    private var windings: [(shape: Int32, winding: Int32)] = []
    /// Per edge: the lead piece's share of a loop's area.
    private var edgeArea: [Double] = []
    /// Per edge: whether a knife runs along it.
    private var isCut: [Bool] = []
    private(set) var faceCount = 0
    private var vertexCount = 0

    var edgeCount: Int { stepStart.count - 1 }

    /// Shapes from `filled` on are knives: their outlines, left open,
    /// separate faces but fill nothing.
    init(_ shapes: borrowing UniqueArray<BezierPath>, filled: Int = .max) {
        var table = CurveTable()
        for k in 0..<shapes.count {
            table.append(shapes[k], operand: Int32(k), closingOpenSubpaths: k < filled)
        }
        guard !table.entries.isEmpty else { return }
        var graph = PieceGraph(table: table)
        graph.split()
        vertexCount = graph.vertices.count
        buildEdges(graph, filled: Int32(clamping: filled))
        let loops = traceLoops()
        assignFaces(loops)
        spreadWindings()
    }

    // MARK: Edges

    private mutating func buildEdges(_ graph: PieceGraph, filled: Int32) {
        let groups = graph.coincidentGroups(tolerance: graph.scale * 1e-7)
        halfEdges.reserveCapacity(2 * groups.count)
        steps.reserveCapacity(groups.count)
        stepStart.reserveCapacity(groups.count + 1)
        edgeArea.reserveCapacity(groups.count)
        var step: [(shape: Int32, step: Int32)] = []
        for g in 0..<groups.count {
            let group = groups[g]
            let lead = graph.pieces[Int(group[group.startIndex])]
            step.removeAll(keepingCapacity: true)
            var cuts = false
            for k in group {
                let piece = graph.pieces[Int(k)]
                let along = piece.start != piece.end
                    ? piece.start == lead.start
                    : piece.curve.tangent(at: 0).dot(lead.curve.tangent(at: 0)) > 0
                let shape = graph.table.entries[piece.entry].operand
                guard shape < filled else {
                    cuts = true
                    continue
                }
                let delta: Int32 = along ? 1 : -1
                if let i = step.firstIndex(where: { $0.shape == shape }) {
                    step[i].step += delta
                } else {
                    step.append((shape, delta))
                }
            }
            step.removeAll { $0.step == 0 }
            // An edge no winding changes across separates nothing, unless
            // a knife runs along it.
            guard !step.isEmpty || cuts else { continue }
            if step.count > 1 { step.sort { $0.shape < $1.shape } }
            steps.append(contentsOf: step)
            stepStart.append(steps.count)
            edgeArea.append(lead.curve.signedAreaContribution)
            isCut.append(cuts)
            halfEdges.append(HalfEdge(curve: lead.curve, start: lead.start, end: lead.end))
            halfEdges.append(HalfEdge(curve: lead.curve.reversed(), start: lead.end, end: lead.start))
        }
    }

    func curve(of edge: Int) -> BezierCurve { halfEdges[2 * edge].curve }

    /// The faces left and right of an edge's lead piece; -1 outside.
    func faces(of edge: Int) -> (left: Int, right: Int) {
        (faceOfLoop[loopOf[2 * edge]], faceOfLoop[loopOf[2 * edge + 1]])
    }

    // MARK: Faces

    /// Every face boundary, face on the left: each half-edge followed by the
    /// one leaving its end that turns most sharply left.
    private mutating func traceLoops() -> [[Int]] {
        let outgoing = outgoingRows(halfEdges.indices)
        loopOf = [Int](repeating: -1, count: halfEdges.count)
        var loops: [[Int]] = []
        for first in halfEdges.indices where loopOf[first] < 0 {
            var loop = [first]
            loopOf[first] = loops.count
            var current = first
            while let next = nextHalfEdge(after: current, outgoing, allowed: { _ in true }), next != first, loopOf[next] < 0 {
                loopOf[next] = loops.count
                loop.append(next)
                current = next
            }
            loops.append(loop)
        }
        return loops
    }

    /// Anticlockwise loops are faces; each clockwise loop, the outside of a
    /// cluster, belongs to the face around it.
    private mutating func assignFaces(_ loops: [[Int]]) {
        var areas = [Double](repeating: 0, count: loops.count)
        faceOfLoop = [Int](repeating: -2, count: loops.count)
        for (index, loop) in loops.enumerated() {
            for h in loop { areas[index] += h & 1 == 0 ? edgeArea[h >> 1] : -edgeArea[h >> 1] }
            if areas[index] > 0 {
                faceOfLoop[index] = faceCount
                faceCount += 1
            }
        }

        // A ray right from each clockwise loop's rightmost point meets the
        // face around it first.
        var pieces: [CurvePiece] = []
        var pieceEdge: [Int] = []
        var scale = 0.0
        for edge in 0..<edgeCount {
            let curve = halfEdges[2 * edge].curve
            scale = max(scale, curve.controlScale)
            let monotone = MonotonePieces(curve)
            let span = monotone.span
            pieces.append(copying: span)
            pieceEdge.append(contentsOf: repeatElement(edge, count: span.count))
        }
        let index = RayIndex(pieces)
        var met = [Int](repeating: -1, count: loops.count)
        for (loop, halves) in loops.enumerated() where areas[loop] <= 0 {
            var rightmost = Point(x: -.infinity, y: 0)
            for h in halves {
                let monotone = MonotonePieces(halfEdges[h].curve)
                let span = monotone.span
                for k in span.indices {
                    if span[k].p0.x > rightmost.x { rightmost = span[k].p0 }
                    if span[k].p3.x > rightmost.x { rightmost = span[k].p3 }
                }
            }
            guard let hit = index.firstHit(from: rightmost, beyond: rightmost.x + 1e-9 * max(scale, 1), pieces: pieces) else { continue }
            // The side facing back along the ray: left of the lead piece
            // where it rises.
            let piece = pieces[hit.piece]
            let edge = pieceEdge[hit.piece]
            met[loop] = loopOf[piece.p3.y > piece.p0.y ? 2 * edge : 2 * edge + 1]
        }
        for loop in loops.indices where faceOfLoop[loop] == -2 {
            var chain: [Int] = []
            var current = loop
            var face = -1
            while true {
                if faceOfLoop[current] != -2 {
                    face = faceOfLoop[current]
                    break
                }
                chain.append(current)
                let next = met[current]
                if next < 0 || chain.contains(next) {
                    face = -1
                    break
                }
                current = next
            }
            for k in chain { faceOfLoop[k] = face }
        }
    }

    /// Each face's windings, from outside everything inwards, one edge at a
    /// time.
    private mutating func spreadWindings() {
        let outside = faceCount
        windingRange = [Range<Int>](repeating: 0..<0, count: faceCount + 1)
        windings.removeAll()
        // Edges between faces, as compressed rows per face.
        var rowStart = [Int](repeating: 0, count: faceCount + 2)
        func id(_ face: Int) -> Int { face < 0 ? outside : face }
        for edge in 0..<edgeCount {
            let (left, right) = faces(of: edge)
            rowStart[id(left) + 1] += 1
            rowStart[id(right) + 1] += 1
        }
        for k in 0...faceCount { rowStart[k + 1] += rowStart[k] }
        var rows = [Int](repeating: 0, count: rowStart[faceCount + 1])
        var fill = rowStart
        for edge in 0..<edgeCount {
            let (left, right) = faces(of: edge)
            rows[fill[id(left)]] = edge
            fill[id(left)] += 1
            rows[fill[id(right)]] = edge
            fill[id(right)] += 1
        }
        var seen = [Bool](repeating: false, count: faceCount + 1)
        seen[outside] = true
        var queue = [outside]
        var head = 0
        while head < queue.count {
            let face = queue[head]
            head += 1
            for k in rowStart[face]..<rowStart[face + 1] {
                let edge = rows[k]
                let (left, right) = faces(of: edge)
                let (l, r) = (id(left), id(right))
                let next = l == face ? r : l
                guard !seen[next] else { continue }
                seen[next] = true
                // Left of the lead piece is higher by the edge's steps.
                let start = windings.count
                Self.add(windingRange[face], stepStart[edge]..<stepStart[edge + 1], sign: next == l ? 1 : -1, into: &windings, steps)
                windingRange[next] = start..<windings.count
                queue.append(next)
            }
        }
    }

    /// Appends a face's windings plus an edge's steps, both sorted by shape.
    fileprivate static func add(
        _ a: Range<Int>, _ b: Range<Int>, sign: Int32,
        into windings: inout [(shape: Int32, winding: Int32)], _ steps: [(shape: Int32, step: Int32)]
    ) {
        var (i, j) = (a.lowerBound, b.lowerBound)
        while i < a.upperBound || j < b.upperBound {
            if j == b.upperBound || i < a.upperBound && windings[i].shape < steps[j].shape {
                windings.append(windings[i])
                i += 1
            } else if i == a.upperBound || steps[j].shape < windings[i].shape {
                windings.append((steps[j].shape, sign * steps[j].step))
                j += 1
            } else {
                let w = windings[i].winding + sign * steps[j].step
                if w != 0 { windings.append((windings[i].shape, w)) }
                i += 1
                j += 1
            }
        }
    }

    // MARK: Queries

    func covers(_ face: Int, _ shape: Int, _ rule: BezierPath.FillRule) -> Bool {
        for k in windingRange[face] where windings[k].shape == Int32(shape) {
            return rule.isInside(Int(windings[k].winding))
        }
        return false
    }

    /// Labels joining faces that `covered` marks wherever they meet along
    /// an edge no knife runs along: the separate pieces a knife leaves.
    func pieces(_ covered: [Bool]) -> (labels: [Int], count: Int) {
        var parent = Array(0..<faceCount)
        func root(_ x: Int) -> Int {
            var x = x
            while parent[x] != x {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }
        for edge in 0..<edgeCount where !isCut[edge] {
            let (left, right) = faces(of: edge)
            guard left >= 0, right >= 0, covered[left], covered[right] else { continue }
            let (a, b) = (root(left), root(right))
            if a != b { parent[max(a, b)] = min(a, b) }
        }
        var labels = [Int](repeating: -1, count: faceCount)
        var labelOfRoot = [Int](repeating: -1, count: faceCount)
        var count = 0
        for face in 0..<faceCount where covered[face] {
            let r = root(face)
            if labelOfRoot[r] < 0 {
                labelOfRoot[r] = count
                count += 1
            }
            labels[face] = labelOfRoot[r]
        }
        return (labels, count)
    }

    /// The topmost shape filling a face, below `below` if given; -1 if none.
    func topmost(_ face: Int, _ rule: BezierPath.FillRule, below: Int = .max) -> Int {
        var top = -1
        for k in windingRange[face] where Int(windings[k].shape) < below && rule.isInside(Int(windings[k].winding)) {
            top = max(top, Int(windings[k].shape))
        }
        return top
    }

    /// The outline of each label's faces: half-edges with the label on the
    /// left and another on the right, walked into loops.
    func regions(_ labels: [Int], count: Int) -> [[OutlineLoop]] {
        var result = [[OutlineLoop]](repeating: [], count: count)
        guard count > 0, !halfEdges.isEmpty else { return result }
        func label(_ h: Int) -> Int {
            let face = faceOfLoop[loopOf[h]]
            return face >= 0 ? labels[face] : -1
        }
        var halfLabel = [Int](repeating: -1, count: halfEdges.count)
        for h in halfEdges.indices {
            let mine = label(h)
            if mine >= 0 && mine != label(h ^ 1) { halfLabel[h] = mine }
        }
        let selected = halfEdges.indices.filter { halfLabel[$0] >= 0 }
        let outgoing = outgoingRows(selected)
        var used = [Bool](repeating: false, count: halfEdges.count)
        for first in selected where !used[first] {
            let mine = halfLabel[first]
            var curves = [halfEdges[first].curve]
            used[first] = true
            var current = first
            while let next = nextHalfEdge(after: current, outgoing, allowed: { halfLabel[$0] == mine }), next != first, !used[next] {
                used[next] = true
                curves.append(halfEdges[next].curve)
                current = next
            }
            result[mine].append(OutlineLoop(curves: curves))
        }
        return result
    }

    // MARK: Walking

    private func outgoingRows(_ halves: some Sequence<Int>) -> (start: [Int], items: [Int]) {
        var start = [Int](repeating: 0, count: vertexCount + 1)
        for h in halves { start[halfEdges[h].start + 1] += 1 }
        for v in 0..<vertexCount { start[v + 1] += start[v] }
        var items = [Int](repeating: 0, count: start[vertexCount])
        var fill = start
        for h in halves {
            items[fill[halfEdges[h].start]] = h
            fill[halfEdges[h].start] += 1
        }
        return (start, items)
    }

    /// The half-edge leaving where `current` ends that turns most sharply
    /// left; its own twin only at a dead end.
    private func nextHalfEdge(after current: Int, _ outgoing: (start: [Int], items: [Int]), allowed: (Int) -> Bool) -> Int? {
        let vertex = halfEdges[current].end
        let incoming = halfEdges[current].curve
        let back = -incoming.tangent(at: 1)
        let backChord = incoming.point(at: 0.75) - incoming.to
        var best: Int?
        var bestAngle = -1.0
        var bestTie = -1.0
        for k in outgoing.start[vertex]..<outgoing.start[vertex + 1] {
            let candidate = outgoing.items[k]
            guard allowed(candidate) else { continue }
            let curve = halfEdges[candidate].curve
            let chord = curve.point(at: 0.25) - curve.from
            var angle = PieceGraph.anticlockwiseAngle(from: back, to: curve.tangent(at: 0))
            var tie = PieceGraph.anticlockwiseAngle(from: back, to: chord)
            if angle <= 1e-12 || angle >= 4 - 1e-12 {
                // Leaving along the way back: just anticlockwise of it, or
                // a whole turn round, by the side it bends to.
                let side = PieceGraph.anticlockwiseAngle(from: backChord, to: chord)
                angle = side > 2 ? 4 - 1e-9 : 0
                tie = side
            }
            // Straight back the way it came: last resort.
            if candidate == current ^ 1 {
                angle = -0.5
                tie = -0.5
            }
            if angle > bestAngle + 1e-12 || (abs(angle - bestAngle) <= 1e-12 && tie > bestTie) {
                best = candidate
                bestAngle = angle
                bestTie = tie
            }
        }
        return best
    }
}
