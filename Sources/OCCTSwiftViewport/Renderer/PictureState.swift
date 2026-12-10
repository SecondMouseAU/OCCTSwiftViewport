// PictureState.swift
// OCCTSwiftViewport
//
// The one answer to "has the picture changed?" (#303, #305). The live renderer reads it for two
// decisions: whether a frame is worth encoding, and whether the TAA history still holds this
// picture. A new input of the picture belongs here, so that it cannot reach one decision and miss
// the other.

import CoreGraphics
import Foundation
import Metal
import os
import simd

/// Counts the changes to a picture that comparing its inputs cannot show.
///
/// Any thread may raise it. `ViewportController` raises it for each of its published changes, so that a new published
/// property is covered without being listed anywhere, and takes the raise back for the few the
/// renderer does not draw. The renderer raises it for what it is told to load or rebuild and for
/// a frame the GPU failed to draw, and `ViewportController.setNeedsRedraw()` for what the host
/// knows and the library does not.
final class RedrawSignal: Sendable {
    private let count = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    /// Compared for equality only: any difference means draw again.
    var revision: UInt64 { count.withLock { $0 } }

    func raise() {
        count.withLock { $0 &+= 1 }
    }

    /// Takes back the raise of a change that is not drawn.
    func excuse() {
        count.withLock { $0 &-= 1 }
    }

    /// A frame the GPU failed to draw leaves the view as it was, so it asks for another.
    func frameEnded(_ status: MTLCommandBufferStatus) {
        if status == .error { raise() }
    }
}

/// What of one body is drawn or picked.
///
/// The geometry arrays are stood for by the generations a change to them takes, and a
/// heightfield's shared contents by its versions, so no array is compared.
struct BodyPictureState: Equatable {
    var id: String
    var generation: UInt64
    var triangleStylesGeneration: UInt64
    var edgeColorsGeneration: UInt64
    var contentVersion: UInt64
    var contentBoundsVersion: UInt64
    var color: SIMD4<Float>
    var transform: simd_float4x4
    var roughness: Float
    var metallic: Float
    var material: PBRMaterial?
    var isVisible: Bool
    var isPickable: Bool
    var renderLayer: RenderLayer
    var pickLayer: PickLayer
    var vertexColorMode: VertexColorMode
    var vertexColorSpace: AuthoredColorSpace
    var edgeColorSpace: AuthoredColorSpace
    var edgeDrawRange: Range<Int>?
    var pointRadius: Float
    var primitiveKind: BodyPrimitiveKind

    init(_ body: ViewportBody) {
        id = body.id
        generation = body.generation
        triangleStylesGeneration = body.triangleStylesGeneration
        edgeColorsGeneration = body.edgeColorsGeneration
        contentVersion = body.inPlaceContent?.version ?? 0
        contentBoundsVersion = body.inPlaceContent?.boundsVersion ?? 0
        color = body.color
        transform = body.transform
        roughness = body.roughness
        metallic = body.metallic
        material = body.material
        isVisible = body.isVisible
        isPickable = body.isPickable
        renderLayer = body.renderLayer
        pickLayer = body.pickLayer
        vertexColorMode = body.vertexColorMode
        vertexColorSpace = body.vertexColorSpace
        edgeColorSpace = body.edgeColorSpace
        edgeDrawRange = body.edgeDrawRange
        pointRadius = body.pointRadius
        primitiveKind = body.primitiveKind
    }
}

/// Everything a live frame is drawn from, as far as it can differ from one frame to the next.
///
/// Two equal values draw the same picture, up to the TAA jitter.
struct PictureState: Equatable {
    /// `RedrawSignal.revision`: the controller's settings, and what was announced.
    var revision: UInt64
    /// The bodies, in draw order: a `Binding` can change them without announcing it.
    var bodies: [BodyPictureState]
    /// The drawable's size in pixels.
    var size: CGSize
    /// Drawable pixels per view point, which sets the width of the pick bands.
    var contentScale: Float
    /// The colour the frame is cleared to.
    var clearColor: SIMD4<Double>

    init(
        revision: UInt64, bodies: [ViewportBody], size: CGSize, contentScale: Float,
        clearColor: MTLClearColor
    ) {
        self.revision = revision
        self.bodies = bodies.map(BodyPictureState.init)
        self.size = size
        self.contentScale = contentScale
        self.clearColor = SIMD4(
            clearColor.red, clearColor.green, clearColor.blue, clearColor.alpha)
    }

    /// Whether this is still what a frame would be drawn from: the same answer as comparing with
    /// a new value, without building one, since an idle view asks at every refresh.
    func matches(
        revision: UInt64, bodies current: [ViewportBody], size: CGSize, contentScale: Float,
        clearColor: MTLClearColor
    ) -> Bool {
        guard revision == self.revision, size == self.size, contentScale == self.contentScale,
            self.clearColor
                == SIMD4(clearColor.red, clearColor.green, clearColor.blue, clearColor.alpha),
            current.count == bodies.count
        else { return false }
        return current.withUnsafeBufferPointer { current in
            bodies.indices.allSatisfy { BodyPictureState(current[$0]) == bodies[$0] }
        }
    }
}
