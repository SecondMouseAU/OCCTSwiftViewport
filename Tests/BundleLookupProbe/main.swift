// main.swift
// BundleLookupProbe
//
// A host for `BundleLookupTests` (#276). The test copies this executable away from the build
// directory, with or without the module's resource bundle beside it, runs it, and reads what the
// two renderer inits returned. It is not a product of the package.
//
// Output, one line each: `device: yes|no`, `offscreen: renderer|nil`, `viewport: renderer|nil`,
// then `done: yes`. A process that ends before `done` died inside an init.

import Metal
import OCCTSwiftViewport
import SwiftUI

print("device: \(MTLCreateSystemDefaultDevice() == nil ? "no" : "yes")")

let offscreen = OffscreenRenderer()
print("offscreen: \(offscreen == nil ? "nil" : "renderer")")

let viewport = ViewportRenderer(controller: ViewportController(), bodies: .constant([]))
print("viewport: \(viewport == nil ? "nil" : "renderer")")

print("done: yes")
