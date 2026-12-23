// ViewportBody.swift
// ViewportKit
//
// Geometry-source-agnostic input type for Metal rendering.

import os
import simd

/// What a per-body bounds cache compares to know a body's bounds are still current.
///
/// A body's `generation`, plus the version of the shared content it draws, if any. See
/// ``ViewportBody/boundsKey``.
struct BoundsKey: Hashable, Sendable {
    let generation: UInt64
    let contentVersion: UInt64
}

/// Content a body draws from a shared handle that is edited in place, rather than from its
/// value-type arrays.
///
/// A `ViewportBody` is a value type, so any change to its arrays takes a new `generation`. A
/// handle shared between copies can change without the body being touched at all; it publishes
/// that through `boundsVersion` so caches keyed on ``ViewportBody/boundsKey`` notice.
protocol InPlaceBodyContent: AnyObject, Sendable {
    /// Local-space bounds of everything the content draws, or `nil` when it draws nothing.
    var contentBounds: BoundingBox? { get }

    /// Changes whenever `contentBounds` changes, and may change more often.
    var boundsVersion: UInt64 { get }

    /// Changes whenever what the content draws changes. The live renderer reads it to know that a
    /// frame is due, since an edit through the handle publishes nothing (`PictureState`).
    var version: UInt64 { get }

    /// What the content calls after every change of `version` or `boundsVersion`, so that a
    /// paused view looks again at once (#343).
    ///
    /// `nil`, the default, leaves a paused view to find the change at its next timed check.
    var changeWakers: ChangeWakers? { get }
}

extension InPlaceBodyContent {
    var changeWakers: ChangeWakers? { nil }

    /// Calls `waker` once at the next change, or at once when either version has already moved
    /// on from the ones given.
    func wakeOnChange(
        of owner: AnyObject, version: UInt64, boundsVersion: UInt64,
        _ waker: @escaping @Sendable () -> Void
    ) {
        guard let changeWakers else { return }
        changeWakers.set(for: owner, waker)
        if self.version != version || self.boundsVersion != boundsVersion {
            changeWakers.remove(for: owner)?()
        }
    }
}

/// Render-time layering for a body.
///
/// `.geometry` participates in normal depth testing. `.overlay` is drawn after the
/// selection outline pass with an always-pass depth state, so the body is visible
/// even when occluded by other geometry, which is what manipulator widgets and similar
/// always-on-top UI affordances need. Overlay bodies get no selection or hover outline.
///
/// Overlay bodies are widgets, not model geometry: their surfaces draw in every display mode,
/// `.wireframe` included, they neither cast nor receive shadows, and their edges and arcs are
/// drawn on top as well. The GPU pick pass stamps exactly what they draw, over all geometry,
/// including edges without `edgeIndices`.
public enum RenderLayer: Hashable, Sendable {
    case geometry
    case overlay
}

/// Pick stream a body belongs to.
///
/// `.userGeometry` results land in `ViewportController.pickResult`. `.widget`
/// results land in `ViewportController.widgetPickResult`, so consumers (e.g.,
/// OCCTSwiftAIS manipulators) can run their own pick handling without leaking
/// into the user selection stream.
public enum PickLayer: Hashable, Sendable {
    case userGeometry
    case widget
}

/// What primitive type the renderer should draw a body as.
///
/// Existing bodies default to `.mesh` (vertexData + indices + optional edges),
/// so this is source-compatible. `.point` switches the body to a point-cloud
/// pass that draws `vertices` as visible point sprites, ignoring `vertexData` and
/// `indices`. `.wire` is reserved for an explicit wire-only intent; today
/// such bodies render through the existing edge-only path with `.mesh` and
/// `.wire` is treated identically by the renderer.
///
/// Named to avoid collision with the pick-result `PrimitiveKind` enum
/// (`.face/.edge/.vertex`).
public enum BodyPrimitiveKind: Sendable, Hashable {
    case mesh
    case point
    case wire
}

/// How a mesh body's per-vertex colours (`ViewportBody.vertexColors`) combine with its base colour.
///
/// The default, `.ignored`, leaves every existing render unchanged: a mesh body draws with its
/// `color` (or `material`) alone, whether or not `vertexColors` is populated. The other two modes
/// colour the shaded surface from the vertices. `.point` bodies always use their `vertexColors` and
/// ignore this setting. See ``ViewportBody/vertexColors`` and ``ViewportBody/vertexColorSpace``.
public enum VertexColorMode: UInt32, Sendable, Hashable, CaseIterable {
    /// The shaded surface uses the body's `color` or `material` base colour only.
    case ignored = 0

    /// The base colour is multiplied by the interpolated vertex colour, per channel.
    ///
    /// A white body shows the vertex colours as authored; a coloured body tints them.
    case multiply = 1

    /// The interpolated vertex colour replaces the base colour as the surface albedo.
    ///
    /// Lighting, `roughness`, `metallic`, clearcoat, emission and opacity still come from the
    /// body's material.
    case replace = 2
}

/// Per-triangle highlight style. `.zero` alpha = no highlight; non-zero alpha
/// composites the given color over the base shading at that triangle.
///
/// A single 32-bit-aligned `SIMD4<Float>` keeps the per-triangle memory cheap
/// (16 bytes × triangle count) and gives the renderer a uniform layout for
/// `[[primitive_id]]`-indexed lookup.
public struct TriangleStyle: Hashable, Sendable {
    /// Highlight colour composited over the triangle's base shading, as sRGB (display) RGBA.
    ///
    /// Alpha doubles as the on/off switch: 0 leaves the triangle untouched, and any alpha
    /// above 0 composites this colour over the base shading at that triangle.
    public var color: SIMD4<Float>

    public init(color: SIMD4<Float> = .zero) { self.color = color }

    /// The no-op style: alpha is 0, so the renderer skips this triangle.
    public static let none = TriangleStyle(color: .zero)
}

/// A renderable body for the Metal viewport.
///
/// Contains interleaved vertex data, triangle indices, and edge polylines
/// for shaded and wireframe rendering.
public struct ViewportBody: Identifiable, Sendable {

    /// Process-wide source of generation values, shared by every body and every thread.
    ///
    /// A lock rather than `nonisolated(unsafe)`: bodies are `Sendable` and get built and mutated
    /// off the main actor (background meshing), so two increments can race (issue #166).
    private static let generationCounter = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    /// Returns a generation value no other body or mutation has been given.
    static func nextGeneration() -> UInt64 {
        generationCounter.withLock { value in
            value &+= 1
            return value
        }
    }

    /// Unique identifier for this body.
    public var id: String

    /// Monotonic tag that changes whenever the body's geometry may have changed.
    ///
    /// Each `ViewportBody.init` call takes the next value, and so does every assignment or
    /// in-place mutation of a geometry field (`vertexData`, `indices`, `edges`, `arcs`,
    /// `faceIndices`, `edgeIndices`, `vertices`, `vertexIndices`, `vertexColors`,
    /// `meshPositions`, `meshNormals`). The renderers compare it with the generation they cached
    /// GPU buffers for under this `id` and re-upload when it differs, so mutating a body and
    /// handing it back is enough to update the GPU (issue #166). Appearance and placement fields
    /// (`color`, `material`, `transform`, `isVisible`, `triangleStyles`, `edgeColors`,
    /// `edgeDrawRange`, `edgeColorSpace`, ...) leave it unchanged, since they are read per frame or re-upload only
    /// their own small buffer.
    ///
    /// Copies share a generation until one of them is mutated. Two bodies with the same `id`
    /// and `generation` therefore hold the same geometry.
    ///
    /// **Invariant:** any change that affects a body's bounds must change `generation`, or the
    /// body must expose a different ``boundsKey``. Caches of bounds key on `boundsKey`, never on
    /// `generation`; only caches of GPU buffers built from the value-type arrays, which cannot
    /// change in place, may key on `generation` alone.
    public private(set) var generation: UInt64

    /// What a per-body bounds cache compares to know the bounds are still current.
    ///
    /// Equal to the body's `generation`, plus the version of its ``inPlaceContent`` if it has any.
    var boundsKey: BoundsKey {
        BoundsKey(generation: generation, contentVersion: inPlaceContent?.boundsVersion ?? 0)
    }

    /// The shared, in-place-editable content this body draws instead of its mesh arrays, or `nil`.
    ///
    /// Assigning takes a fresh generation. Edits made through the handle do not: they change
    /// ``boundsKey`` instead. A body with in-place content draws, and is bounded by, only that
    /// content (its `vertexData`, `edges` and the like are ignored).
    var inPlaceContent: (any InPlaceBodyContent)? {
        didSet { geometryDidChange() }
    }

    /// This body with every array empty, for a renderer that holds on to a body after its frame
    /// (#304): a copy that kept them would make the app's next in-place edit copy the array.
    ///
    /// Its geometry, and so its bounds, are not the body's; only placement, appearance and pick
    /// settings are.
    var withoutGeometryArrays: ViewportBody {
        ViewportBody(withoutArraysOf: self)
    }

    /// An `init` runs no `didSet`, so this takes no generation: it runs for every body of every
    /// frame.
    private init(withoutArraysOf body: ViewportBody) {
        id = body.id
        generation = body.generation
        triangleStylesGeneration = body.triangleStylesGeneration
        edgeColorsGeneration = body.edgeColorsGeneration
        inPlaceContent = body.inPlaceContent
        vertexData = []
        indices = []
        edges = []
        arcs = []
        faceIndices = []
        edgeIndices = []
        vertices = []
        vertexIndices = []
        vertexColors = []
        triangleStyles = []
        edgeColors = []
        meshPositions = []
        meshNormals = []
        vertexColorMode = body.vertexColorMode
        vertexColorSpace = body.vertexColorSpace
        edgeDrawRange = body.edgeDrawRange
        edgeColorSpace = body.edgeColorSpace
        color = body.color
        roughness = body.roughness
        metallic = body.metallic
        material = body.material
        pointRadius = body.pointRadius
        primitiveKind = body.primitiveKind
        isVisible = body.isVisible
        isPickable = body.isPickable
        renderLayer = body.renderLayer
        pickLayer = body.pickLayer
        transform = body.transform
    }

    /// Takes a fresh generation after a geometry field changed (not called during `init`).
    private mutating func geometryDidChange() {
        generation = Self.nextGeneration()
    }

    /// Interleaved vertex data: [px, py, pz, nx, ny, nz, ...] with stride 6.
    public var vertexData: [Float] {
        didSet { geometryDidChange() }
    }

    /// Triangle indices for shaded rendering.
    public var indices: [UInt32] {
        didSet { geometryDidChange() }
    }

    /// Pre-sampled polylines drawn by the wireframe and edge passes, in body-local space.
    ///
    /// Each inner array is one connected polyline, so its points are consecutive rather
    /// than paired per segment. Sampling is fixed when the body is built, unlike `arcs`.
    public var edges: [[SIMD3<Float>]] {
        didSet { geometryDidChange() }
    }

    /// Analytic arc and circle feature edges, in body-local space (issue #48).
    ///
    /// Unlike `edges` (pre-sampled polylines), these are tessellated to line segments by
    /// the renderer **adaptively to projected size each frame**, so they stay smooth at
    /// any zoom independent of mesh density. Empty by default.
    public var arcs: [ViewportArc] {
        didSet { geometryDidChange() }
    }

    /// Maps each triangle back to the B-Rep face it was tessellated from, for face selection.
    ///
    /// Parallel to the triangle count (`indices.count / 3`). Empty when the body has no
    /// B-Rep provenance, which leaves it pickable only as a whole.
    public var faceIndices: [Int32] {
        didSet { geometryDidChange() }
    }

    /// Number of line segments in `edges` once flattened (a polyline of `n` points has `n - 1`).
    ///
    /// The length `edgeColors` and `edgeIndices` need, and the bound of `edgeDrawRange`.
    public var edgeSegmentCount: Int {
        edges.reduce(0) { $0 + max($1.count - 1, 0) }
    }

    /// Maps each drawn line segment back to the B-Rep edge it came from, for edge selection.
    ///
    /// Parallel to the line primitives of `edges` flattened
    /// (`[poly0.seg0, poly0.seg1, ..., poly1.seg0, ...]`). Empty leaves a `.geometry` body not
    /// edge-pickable; an `.overlay` body's drawn edges are pickable either way.
    public var edgeIndices: [Int32] {
        didSet { geometryDidChange() }
    }

    /// B-Rep vertex positions, drawn as point sprites in the pick pass so vertices can be picked.
    ///
    /// Each entry is one vertex position in body-local space. Empty leaves the body not
    /// vertex-pickable. Doubles as the bounding-box source for point-cloud bodies, which
    /// carry no `vertexData`.
    public var vertices: [SIMD3<Float>] {
        didSet { geometryDidChange() }
    }

    /// Maps each entry of `vertices` back to its B-Rep vertex index, for vertex selection.
    ///
    /// Parallel to `vertices`. Empty means identity, so a pick result's `primitiveIndex` is
    /// already the vertex index.
    public var vertexIndices: [Int32] {
        didSet { geometryDidChange() }
    }

    /// Per-vertex colour RGBA, in the colour space ``vertexColorSpace`` names (sRGB display
    /// values like ``color`` by default).
    ///
    /// - Point-cloud bodies (`primitiveKind == .point`): one colour per point, parallel to
    ///   `vertices`. Always used when the count matches.
    /// - Mesh bodies: one colour per mesh vertex, parallel to the vertices of the shaded surface
    ///   (`vertexData.count / 6` for an interleaved body, `meshPositions.count / 3` for a
    ///   direct-mesh one). Interpolated across each triangle and applied according to
    ///   ``vertexColorMode``, which is ``VertexColorMode/ignored`` by default. Only the RGB channels
    ///   are read: opacity still comes from `color.w` or the material.
    ///
    /// Empty (the default), or any count that does not match, falls back to the body's `color` for
    /// every point or vertex. Assigning it takes a fresh ``generation``, so the renderers re-upload
    /// the body.
    public var vertexColors: [SIMD4<Float>] {
        didSet { geometryDidChange() }
    }

    /// How a mesh body's ``vertexColors`` combine with its base colour in the shaded pass.
    ///
    /// Defaults to ``VertexColorMode/ignored``, so setting `vertexColors` alone changes nothing
    /// about how a mesh draws. It has no effect on point-cloud bodies, and the shadow and pick
    /// passes ignore it. Read per frame, so changing it leaves ``generation`` as it was.
    public var vertexColorMode: VertexColorMode

    /// The colour space ``vertexColors`` are authored in, for mesh and point-cloud bodies alike.
    ///
    /// ``AuthoredColorSpace/sRGB`` (the default) takes them as display values, like ``color``.
    /// ``AuthoredColorSpace/linear`` takes them as linear light: lit surfaces use them as linear
    /// albedo (no sRGB decode), and `.unlit` surfaces and point clouds encode them to display
    /// values when drawn. With ``VertexColorMode/multiply`` a linear body combines the vertex
    /// colour with the decoded body colour in linear light. Read per frame, so changing it leaves
    /// ``generation`` as it was. It does not affect `color`, which is always an sRGB value.
    public var vertexColorSpace: AuthoredColorSpace

    /// Radius of each point sprite in world units, for point-cloud bodies.
    ///
    /// Projected to a screen-space pixel size at draw time, then clamped by the shader to
    /// between 1 px and 64 px (Apple's `[[point_size]]` limit), so points stop tracking the
    /// world-space radius once they hit either end of that range.
    public var pointRadius: Float

    /// What primitive the renderer should draw this body as. `.mesh`
    /// (default) walks `vertexData`/`indices`/`edges` exactly as before.
    /// `.point` switches to the point-cloud pass and ignores the mesh +
    /// edge buffers.
    public var primitiveKind: BodyPrimitiveKind

    /// Per-triangle highlight overlay, e.g. to tint the triangles of a selected face.
    ///
    /// Empty (the default) skips the highlight pass for this body entirely. When populated it
    /// needs exactly one entry per triangle (`count == indices.count / 3`); an array of any
    /// other length is ignored, so the body draws without highlights, and debug builds log the
    /// mismatch.
    ///
    /// Set entries to non-zero-alpha colors to highlight specific triangles
    /// (e.g., the triangles of a selected face). The renderer composites the
    /// style color over the base shading in a dedicated pass with `.lessEqual`
    /// depth test, so identical-position highlights never silhouette-flicker.
    ///
    /// Mutating this field on an existing body forces the renderer to upload
    /// a fresh per-triangle style buffer; the rest of the body's GPU state
    /// (vertex / index / edge / point buffers) is preserved.
    public var triangleStyles: [TriangleStyle] {
        didSet { triangleStylesGeneration = Self.nextGeneration() }
    }

    /// Changes whenever `triangleStyles` is assigned, so the renderer can re-upload just the
    /// style buffer for a body whose `generation` (and so geometry) is unchanged.
    private(set) var triangleStylesGeneration: UInt64

    /// Per-segment colour for the `edges` polylines, in the colour space `edgeColorSpace` names.
    ///
    /// Parallel to the flattened segments (`count == edgeSegmentCount`), in `edgeIndices` order.
    /// Empty, or any other count, leaves every segment in the body's usual edge colour, the rule
    /// `vertexColors` follows for points. Assigning it leaves `generation` alone and re-uploads
    /// only its own buffer, as `triangleStyles` does. See `docs/reference/ViewportBody.md`.
    public var edgeColors: [SIMD4<Float>] {
        didSet { edgeColorsGeneration = Self.nextGeneration() }
    }

    /// Changes whenever `edgeColors` is assigned, so the live renderer can re-upload just the
    /// colour buffer for a body whose `generation` (and so geometry) is unchanged.
    private(set) var edgeColorsGeneration: UInt64

    /// How `edgeColors` are interpreted: sRGB display values drawn as given (the default), or
    /// linear-light values converted to display encoding when drawn.
    ///
    /// Changing it leaves `generation` alone and uploads nothing; alpha is never converted.
    public var edgeColorSpace: AuthoredColorSpace

    /// The flattened `edges` segments that are drawn and picked, or `nil` (the default) for all.
    ///
    /// Clamped to the segments that exist; an empty range draws none. Assigning it leaves
    /// `generation` alone and uploads nothing. See `docs/reference/ViewportBody.md`.
    public var edgeDrawRange: Range<Int>?

    /// Base colour as sRGB (display) RGBA, used for shading when no `material` is set.
    ///
    /// Lit modes decode it to linear, light and tone map in linear, and encode back to sRGB;
    /// `.unlit` draws it as given.
    ///
    /// The alpha channel doubles as opacity: any value below 1 moves the body out of the
    /// opaque pass into the depth-sorted transparent one (issue #53).
    public var color: SIMD4<Float>

    /// Perceptual surface roughness, from 0 (mirror) to 1 (fully rough); defaults to 0.5.
    ///
    /// Ignored when `material` is set, since `PBRMaterial` carries its own roughness.
    public var roughness: Float

    /// Metalness, from 0 (dielectric) to 1 (metal); defaults to 0.
    ///
    /// Ignored when `material` is set, since `PBRMaterial` carries its own metallic factor.
    public var metallic: Float

    /// Full PBR material, superseding the simpler `color`/`roughness`/`metallic` triple.
    ///
    /// Setting it unlocks what those three cannot express: clearcoat, IOR-driven F0, and
    /// emission. Read it through `effectiveMaterial` rather than directly, so the fallback
    /// to the legacy fields stays in one place.
    public var material: PBRMaterial?

    /// Whether this body should be rendered.
    public var isVisible: Bool

    /// Whether this body is written to the pick buffer, and so can be picked at all (issue #63).
    ///
    /// When `false` the body is still drawn, just left out of the pick pass, so it never wins
    /// a pick over the geometry behind it. Intended for always-on-top reference bodies (datum
    /// and ground planes, overlays) that should not steal face, edge or vertex picks.
    public var isPickable: Bool

    /// Render-time layer. `.overlay` bodies are drawn always-on-top.
    public var renderLayer: RenderLayer

    /// Pick stream this body belongs to. `.widget` results route to
    /// `ViewportController.widgetPickResult` instead of `pickResult`.
    public var pickLayer: PickLayer

    /// Model matrix applied to this body alone, on top of the scene-wide model matrix.
    ///
    /// Multiplied in the vertex shader, so moving a body (during a manipulator drag, say)
    /// costs a uniform update rather than a re-upload of its vertex data.
    public var transform: simd_float4x4

    /// De-interleaved triangle positions for the direct-mesh path, stride 3 (`[px, py, pz, …]`).
    ///
    /// Part of the Option A spike. When non-empty alongside `meshNormals`, the renderer uploads
    /// these straight to GPU buffers and skips the interleaved `vertexData`, so geometry from a
    /// kernel that already holds separate position/normal arrays (e.g. OCCT's
    /// `Poly_Triangulation`, surfaced as `Mesh.metalBufferData()`) renders without a CPU
    /// interleave/repack. Empty for the normal interleaved path.
    public var meshPositions: [Float] {
        didSet { geometryDidChange() }
    }

    /// De-interleaved per-vertex normals for the direct-mesh path, stride 3.
    ///
    /// Parallel to `meshPositions`, and has to match it in length for the direct-mesh path to
    /// engage at all. See ``meshPositions``.
    public var meshNormals: [Float] {
        didSet { geometryDidChange() }
    }

    /// A dynamic heightfield surface this body draws instead of a mesh, or `nil` (the default).
    ///
    /// The field is a shared handle: ``Heightfield/replace(region:heights:attributes:ids:)`` edits
    /// it in place and every renderer drawing this body uploads just the changed tiles, so the body
    /// keeps its ``generation``. Assigning a different handle takes a fresh generation. A body with
    /// a heightfield draws and is bounded by the field alone; `color`, `material` and `transform`
    /// apply as for a mesh. See ``Heightfield``.
    public var heightfield: Heightfield? {
        get { inPlaceContent as? Heightfield }
        set { inPlaceContent = newValue }
    }

    /// Whether the renderer takes the direct-mesh path for this body instead of `vertexData`.
    ///
    /// True only when `meshPositions` is non-empty *and* `meshNormals` matches it in length, so
    /// a half-populated body silently falls back to the interleaved path rather than failing.
    /// See ``meshPositions``.
    public var usesDirectMesh: Bool {
        !meshPositions.isEmpty && meshNormals.count == meshPositions.count
    }

    public init(
        id: String,
        vertexData: [Float],
        indices: [UInt32],
        edges: [[SIMD3<Float>]],
        arcs: [ViewportArc] = [],
        faceIndices: [Int32] = [],
        edgeIndices: [Int32] = [],
        vertices: [SIMD3<Float>] = [],
        vertexIndices: [Int32] = [],
        vertexColors: [SIMD4<Float>] = [],
        vertexColorMode: VertexColorMode = .ignored,
        vertexColorSpace: AuthoredColorSpace = .sRGB,
        triangleStyles: [TriangleStyle] = [],
        edgeColors: [SIMD4<Float>] = [],
        edgeDrawRange: Range<Int>? = nil,
        edgeColorSpace: AuthoredColorSpace = .sRGB,
        color: SIMD4<Float>,
        roughness: Float = 0.5,
        metallic: Float = 0.0,
        material: PBRMaterial? = nil,
        pointRadius: Float = 0.05,
        primitiveKind: BodyPrimitiveKind = .mesh,
        isVisible: Bool = true,
        isPickable: Bool = true,
        renderLayer: RenderLayer = .geometry,
        pickLayer: PickLayer = .userGeometry,
        transform: simd_float4x4 = matrix_identity_float4x4,
        meshPositions: [Float] = [],
        meshNormals: [Float] = [],
        heightfield: Heightfield? = nil
    ) {
        let generation = Self.nextGeneration()
        self.generation = generation
        self.triangleStylesGeneration = generation
        self.edgeColorsGeneration = generation
        self.id = id
        self.vertexData = vertexData
        self.indices = indices
        self.meshPositions = meshPositions
        self.meshNormals = meshNormals
        self.inPlaceContent = heightfield
        self.edges = edges
        self.arcs = arcs
        self.faceIndices = faceIndices
        self.edgeIndices = edgeIndices
        self.vertices = vertices
        self.vertexIndices = vertexIndices
        self.vertexColors = vertexColors
        self.vertexColorMode = vertexColorMode
        self.vertexColorSpace = vertexColorSpace
        self.triangleStyles = triangleStyles
        self.edgeColors = edgeColors
        self.edgeDrawRange = edgeDrawRange
        self.edgeColorSpace = edgeColorSpace
        self.color = color
        self.roughness = roughness
        self.metallic = metallic
        self.material = material
        self.pointRadius = pointRadius
        self.primitiveKind = primitiveKind
        self.isVisible = isVisible
        self.isPickable = isPickable
        self.renderLayer = renderLayer
        self.pickLayer = pickLayer
        self.transform = transform
    }
}

// MARK: - Direct mesh (Option A spike)

extension ViewportBody {

    /// Builds a body from de-interleaved position/normal/index arrays, skipping the CPU repack.
    ///
    /// This is the shape a geometry kernel already produces (e.g. OCCT's `Mesh.vertexData`,
    /// `.normalData` and `.indices`), so nothing needs interleaving before upload: the renderer
    /// detects ``usesDirectMesh`` and uploads `positions`/`normals` to separate GPU buffers.
    ///
    /// `positions` and `normals` are stride-3 (`[x, y, z, …]`) and must be the same length.
    /// `vertices` (for vertex picking) is derived from `positions`; `boundingBox`, `SceneRaycast`
    /// and `worldHitPoint(ray:triangleIndex:)` read `meshPositions` directly.
    public static func directMesh(
        id: String,
        positions: [Float],
        normals: [Float],
        indices: [UInt32],
        color: SIMD4<Float>,
        faceIndices: [Int32] = [],
        edges: [[SIMD3<Float>]] = [],
        vertexColors: [SIMD4<Float>] = [],
        vertexColorMode: VertexColorMode = .ignored,
        vertexColorSpace: AuthoredColorSpace = .sRGB,
        material: PBRMaterial? = nil,
        transform: simd_float4x4 = matrix_identity_float4x4
    ) -> ViewportBody {
        // Derive SIMD3 vertices for vertex picking (cheap reshape, no normals).
        var verts: [SIMD3<Float>] = []
        verts.reserveCapacity(positions.count / 3)
        var i = 0
        while i + 2 < positions.count {
            verts.append(SIMD3(positions[i], positions[i + 1], positions[i + 2]))
            i += 3
        }
        return ViewportBody(
            id: id,
            vertexData: [],
            indices: indices,
            edges: edges,
            faceIndices: faceIndices,
            vertices: verts,
            vertexIndices: indices.map { Int32($0) },
            vertexColors: vertexColors,
            vertexColorMode: vertexColorMode,
            vertexColorSpace: vertexColorSpace,
            color: color,
            material: material,
            transform: transform,
            meshPositions: positions,
            meshNormals: normals
        )
    }
}

// MARK: - Effective material

extension ViewportBody {

    /// The material to shade this body with, resolving material-versus-legacy-fields in one place.
    ///
    /// Returns `material` when set, and otherwise synthesises a `PBRMaterial` from the legacy
    /// `color`/`roughness`/`metallic` fields, mapping `color.w` to opacity. Renderers should
    /// read this rather than either source directly.
    public var effectiveMaterial: PBRMaterial {
        if let material { return material }
        return PBRMaterial(
            baseColor: SIMD3<Float>(color.x, color.y, color.z),
            metallic: metallic,
            roughness: roughness,
            opacity: color.w
        )
    }
}

// MARK: - Bounding Box

extension ViewportBody {

    /// Computes the axis-aligned bounding box of everything the body draws.
    ///
    /// Covers the mesh positions the renderer draws (`meshPositions` when ``usesDirectMesh``,
    /// else `vertexData`, else `vertices` for point clouds), plus every point of every `edges`
    /// polyline and the full circle of every `arc` (conservative for partial arcs). Edges and
    /// arcs count because they are drawn too: leaving them out let the near clip plane, fitted to
    /// these bounds, cut off edges lying in front of the mesh, and gave edge-only bodies no
    /// bounds at all (issue #135). Used for clip-plane fitting, frustum culling, shadow framing, picking
    /// and `CameraState.fit(to:)`. Returns `nil` if the body has no points at all. A body with
    /// ``inPlaceContent`` is bounded by that content alone.
    public var boundingBox: BoundingBox? {
        if let inPlaceContent { return inPlaceContent.contentBounds }
        var bbMin = SIMD3<Float>(repeating: .infinity)
        var bbMax = SIMD3<Float>(repeating: -.infinity)
        var hasPoint = false
        func include(_ p: SIMD3<Float>) {
            bbMin = simd_min(bbMin, p)
            bbMax = simd_max(bbMax, p)
            hasPoint = true
        }

        // Mesh positions, from the same source the renderer draws: `meshPositions` for a
        // direct-mesh body (issue #167; a body built through `init` may leave `vertices` empty),
        // otherwise the stride-6 `vertexData`, otherwise `vertices` (point clouds).
        if usesDirectMesh {
            var i = 0
            while i + 2 < meshPositions.count {
                include(SIMD3<Float>(meshPositions[i], meshPositions[i + 1], meshPositions[i + 2]))
                i += 3
            }
        } else if vertexData.count >= 6 {
            let stride = 6
            for i in 0..<(vertexData.count / stride) {
                let base = i * stride
                include(SIMD3<Float>(vertexData[base], vertexData[base + 1], vertexData[base + 2]))
            }
        } else {
            vertices.forEach(include)
        }
        for polyline in edges {
            polyline.forEach(include)
        }
        for arc in arcs {
            // Conservative: the full circle's box, whose half-extent on each axis is
            // radius * sqrt(xAxis[i]^2 + yAxis[i]^2). A partial arc gets the same box.
            let axisSpread = arc.xAxis * arc.xAxis + arc.yAxis * arc.yAxis
            let halfExtent = arc.radius * axisSpread.squareRoot()
            include(arc.center - halfExtent)
            include(arc.center + halfExtent)
        }

        return hasPoint ? BoundingBox(min: bbMin, max: bbMax) : nil
    }
}
