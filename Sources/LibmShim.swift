//
//  LibmShim.swift
//  swift-bezier-path
//
//  Created by Simon Whitty on 20/12/26.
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

// The maths functions the library uses, declared for Embedded Swift on
// bare metal, where no C library module can be imported. They're found at
// link time in the board's own libm, such as newlib's. Everywhere else the
// files that need them import the platform's C library instead.

#if !canImport(Darwin) && !canImport(Glibc) && !canImport(Musl) && !canImport(WASILibc) && !canImport(Android) && !canImport(ucrt)
@_extern(c, "sin") func sin(_ x: Double) -> Double
@_extern(c, "cos") func cos(_ x: Double) -> Double
@_extern(c, "tan") func tan(_ x: Double) -> Double
@_extern(c, "acos") func acos(_ x: Double) -> Double
@_extern(c, "atan2") func atan2(_ y: Double, _ x: Double) -> Double
@_extern(c, "exp") func exp(_ x: Double) -> Double
@_extern(c, "cbrt") func cbrt(_ x: Double) -> Double
#endif
