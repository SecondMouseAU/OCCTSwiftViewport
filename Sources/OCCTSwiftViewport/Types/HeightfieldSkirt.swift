// HeightfieldSkirt.swift
// OCCTSwiftViewport
//
// The skirt of a heightfield: side walls from the edge cells down to a base height, and a base
// quad, so a field that stands for the top of a block reads as solid (#277). Design notes live in
// docs/reference/Heightfield.md.

import simd

/// The side walls and base that make a ``Heightfield`` read as the top of a solid block.
///
/// A wall hangs from each edge of the drawn surface, the field's four edges and those of any
/// ``Heightfield/emptyHeight`` cells, from the edge cells' heights down to ``baseHeight``, and the
/// base closes the underside of the drawn surface at that height. The walls read the same height
/// texture as the sheet, so editing the edge cells with
/// ``Heightfield/replace(region:heights:attributes:ids:)`` moves them with no rebuild, and at a
/// coarser level of detail a wall's top is the sheet's own edge, so there is no gap.
///
/// The skirt is part of the surface: it is drawn, shadowed, clipped by section planes, drawn
/// translucent and picked wherever the sheet is, and in no other display mode (so not in
/// `.wireframe`, which draws no surface). It is shaded with the body's material.
public struct HeightfieldSkirt: Sendable, Hashable {

    /// The height, in the body's local Z, the walls reach down to and the base lies at.
    ///
    /// Keep it below the field's heights. Where an edge cell is at or below it, that part of the wall
    /// has no height (it does not turn inside out).
    ///
    /// Setting a value that is not finite is a programmer error and traps.
    public var baseHeight: Float {
        didSet { precondition(baseHeight.isFinite, "a skirt's baseHeight must be finite") }
    }

    /// Whether the base quad is drawn. `false` leaves the block open underneath, for a field that
    /// stands on something else.
    public var drawsBase: Bool

    /// The colour of the walls and the base, as ``ViewportBody/color`` is authored (sRGB); its
    /// alpha is ignored, the body's opacity applies. `nil` shades the skirt with the body's own
    /// colour or material.
    public var color: SIMD4<Float>?

    /// Creates a skirt reaching down to `baseHeight`.
    ///
    /// A `baseHeight` that is not finite is a programmer error and traps, here and when set later.
    public init(baseHeight: Float, drawsBase: Bool = true, color: SIMD4<Float>? = nil) {
        precondition(baseHeight.isFinite, "a skirt's baseHeight must be finite")
        self.baseHeight = baseHeight
        self.drawsBase = drawsBase
        self.color = color
    }
}

/// Which part of a heightfield a pick landed on.
///
/// ``HeightfieldHit/cell`` is the cell in every case: for the sheet the cell under the pick, for a
/// wall the edge cell beside it, for the base the cell above it.
public enum HeightfieldPart: Sendable, Hashable {
    /// The displaced sheet.
    case top
    /// A side wall of the ``HeightfieldSkirt``.
    case wall
    /// The base of the ``HeightfieldSkirt``.
    case base
}
