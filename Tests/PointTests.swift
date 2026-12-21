//
//  PointTests.swift
//  swift-bezier-path
//
//  Created by Simon Whitty on 22/12/26.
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

import Testing
@testable import BezierPath

struct PointTests {

    @Test
    func minimumCombining() {
        let point = Point(10, 40)
        let other = Point(30, 20)

        #expect(point.minimum(combining: other) == Point(10, 20))
        #expect(other.minimum(combining: point) == Point(10, 20))
        #expect(point.minimum(combining: point) == point)
        #expect(point.minimum(combining: Point(-5, -50)) == Point(-5, -50))
        #expect(point.minimum(combining: .maximum) == point)
        #expect(point.minimum(combining: .minimum) == .minimum)
    }

    @Test
    func maximumCombining() {
        let point = Point(10, 40)
        let other = Point(30, 20)

        #expect(point.maximum(combining: other) == Point(30, 40))
        #expect(other.maximum(combining: point) == Point(30, 40))
        #expect(point.maximum(combining: point) == point)
        #expect(point.maximum(combining: Point(-5, -50)) == point)
        #expect(point.maximum(combining: .minimum) == point)
        #expect(point.maximum(combining: .maximum) == .maximum)
    }

    @Test
    func combiningFoldsToBounds() {
        let points = [Point(3, -2), Point(-7, 5), Point(4, 9), Point(0, -6)]

        let lower = points.reduce(Point.maximum) { $0.minimum(combining: $1) }
        let upper = points.reduce(Point.minimum) { $0.maximum(combining: $1) }

        #expect(lower == Point(-7, -6))
        #expect(upper == Point(4, 9))
    }
}
