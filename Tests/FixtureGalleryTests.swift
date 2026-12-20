//
//  FixtureGalleryTests.swift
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

//  Draws every fixture to TestOutput/fixtures and every pair to
//  TestOutput/pairs, so the catalog can be reviewed by eye.

import Testing
@testable import BezierPath

@Suite("Fixture gallery")
struct FixtureGalleryTests {

    @Test(arguments: PathFixture.all)
    func fixture(_ fixture: PathFixture) {
        var svg = SVGDocument(fixture.name)
        svg.note(fixture.notes)
        svg.path(fixture.path)
        SVGOutput.write(svg, to: "fixtures/\(fixture.name)")

        // Fill rules only differ where contours nest or cross.
        if !fixture.kinds.isDisjoint(with: [.multipleContours, .selfIntersecting]) {
            var evenOdd = SVGDocument("\(fixture.name) (evenodd)")
            evenOdd.note(fixture.notes)
            evenOdd.path(fixture.path, fillRule: .evenodd)
            SVGOutput.write(evenOdd, to: "fixtures/\(fixture.name)-evenodd")
        }
    }

    @Test(arguments: PathPair.all)
    func pair(_ pair: PathPair) {
        var svg = SVGDocument(pair.name)
        svg.note(pair.notes)
        svg.note("A blue, B orange")
        svg.path(pair.pathA, style: .subject)
        svg.path(pair.pathB, style: .other)
        SVGOutput.write(svg, to: "pairs/\(pair.name)")
    }
}
