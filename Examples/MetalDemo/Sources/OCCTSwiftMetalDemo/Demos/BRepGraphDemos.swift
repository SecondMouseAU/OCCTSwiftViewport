// BRepGraphDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/BRepGraph*.md: the graph view of a B-Rep. Topology queries, geometry held
// per node, editing, assemblies and attributes. The graph is drawn from what it reports.

import Foundation
import OCCTSwift
import simd

@MainActor
enum BRepGraphDemos {
    static let all: [Demo] = [
        Demo(.brepGraph, "topology", "Face Adjacency Graph", topology),
        Demo(.brepGraph, "geometry", "Geometry per Node", geometry),
        Demo(.brepGraph, "editing", "Graph Editing", editing),
        Demo(.brepGraph, "assembly", "Products, UIDs and Mesh Reps", assembly),
        Demo(.brepGraph, "attributes", "Attributes, History and References", attributes),
    ]

    private static func drilled(_ s: DemoScene) throws -> Shape {
        try s.require(
            Shape.box(width: 6, height: 5, depth: 3)?.subtracting(
                try s.require(Shape.cylinder(radius: 1.2, height: 8), "drill")), "drilled block")
    }

    private static func centre(of face: Int, in graph: BRepGraph) -> SIMD3<Double>? {
        guard let grid = graph.sampleFaceUVGrid(faceIndex: face, uSamples: 3, vSamples: 3) else {
            return nil
        }
        return grid.positions.reduce(.zero, +) / Double(max(1, grid.positions.count))
    }

    private static func topology(_ s: DemoScene) throws {
        let shape = try drilled(s)
        let graph = try s.require(BRepGraph(shape: shape, parallel: false), "graph")
        try s.add(shape, Paint.translucent(Paint.steel, 0.35), "drilled block")

        // The dual graph: one node per face, one link per shared edge, pushed out for visibility.
        var centres: [Int: SIMD3<Double>] = [:]
        for face in 0..<graph.faceCount {
            let c = try s.require(centre(of: face, in: graph), "centre of face \(face)")
            centres[face] = c * 1.6
            s.marker(c * 1.6, Paint.series(face), radius: 0.3)
        }
        var links = 0
        for a in 0..<graph.faceCount {
            for b in graph.adjacentFaces(of: a) where b > a {
                try s.line([centres[a]!, centres[b]!], Paint.white, "adjacency")
                links += 1
                s.expect(!graph.sharedEdges(between: a, and: b).isEmpty, "a shared edge")
            }
        }
        var boundary = 0, manifold = 0, degenerated = 0
        for edge in 0..<graph.edgeCount {
            if graph.isBoundaryEdge(edge) { boundary += 1 }
            if graph.isManifoldEdge(edge) { manifold += 1 }
            if graph.isEdgeDegenerated(edge) { degenerated += 1 }
        }
        let outer = graph.outerWire(of: 0)
        let found = try s.require(
            graph.findNode(for: try s.require(shape.subShapes(ofType: .face).first, "face")), "node")
        s.expect(graph.hasNode(for: shape), "the root shape in the graph")
        let around =
            "faces of edge 0: \(graph.faces(of: 0)) (\(graph.faceCount(of: 0))), edges beside it "
            + "\(graph.adjacentEdges(of: 0).count), wires \(graph.edgeWires(0)), coedges "
            + "\(graph.edgeCoEdges(0)), of face 0 \(String(describing: graph.edgeFindCoEdge(edgeIndex: 0, faceIndex: 0))), "
            + "edges at vertex 0: \(graph.edges(of: 0))"
        let stats = graph.stats
        let counts: [String] = [
            "\(graph.nodeCount) nodes: \(graph.solidCount) solid, \(graph.shellCount) shell",
            "\(graph.faceCount) faces (\(graph.activeFaceCount) active), \(graph.wireCount) wires",
            "\(graph.edgeCount) edges (\(graph.activeEdgeCount) active)",
            "\(graph.vertexCount) vertices (\(graph.activeVertexCount) active)",
            "\(graph.coedgeCount) coedges, \(graph.compoundCount) compounds",
            "\(graph.compSolidCount) compsolids",
        ]
        let parents =
            "children \(graph.childCount(rootKind: .solid, rootIndex: 0, targetKind: .face)) "
            + "\(graph.childIndices(rootKind: .solid, rootIndex: 0, targetKind: .face).count), "
            + "parents of face 0 \(graph.parentCount(nodeKind: .face, nodeIndex: 0)), shells "
            + "\(graph.faceShells(0)) (\(graph.faceShellCount(0))), solids of shell "
            + "\(graph.shellSolids(0)) (\(graph.shellSolidCount(0))), wire faces "
            + "\(graph.wireFaces(0)) (\(graph.wireFaceCount(0))), coedges in wire "
            + "\(graph.wireCoEdgeCount(0)), face wires \(graph.faceWireCount(0))"
        // The graph does not range-check these, so compound and compsolid queries are made only
        // where the graph holds one (see the editing demo).
        let ownership = [
            graph.faceCompoundCount(0), graph.shellCompoundCount(0), graph.solidCompoundCount(0),
            graph.solidCompSolidCount(0), graph.faceVertexRefCount(0),
        ]
        s.note(
            (counts + [
                "stats \(stats.faces) faces \(stats.edges) edges \(stats.totalNodes) total",
                "\(links) adjacencies, \(boundary) boundary, \(manifold) manifold, \(degenerated) degenerate",
                "outer wire \(outer), found \(found.kind) \(found.index)", around, parents,
                "compound counts \(ownership)",
                "same domain \(graph.sameDomainFaces(of: 0).count), roots "
                    + graph.rootNodes.map { "\($0.kind) \($0.index)" }.joined(separator: ", "),
                "\(stats.vertices) vertices and \(stats.wires) wires on \(stats.surfaces) surfaces, "
                    + "\(stats.curves3D) 3D and \(stats.curves2D) 2D curves",
                "coedge 0: edge \(graph.coedgeEdge(0)), face \(graph.coedgeFace(0)), seam "
                    + "\(String(describing: graph.coedgeSeamPair(0)))",
            ]).joined(separator: "; "))
    }

    private static func geometry(_ s: DemoScene) throws {
        let shape = try s.require(Shape.cylinder(radius: 2, height: 4), "cylinder")
        let graph = try s.require(BRepGraph(shape: shape, parallel: false), "graph")
        for vertex in 0..<graph.vertexCount {
            let p = graph.vertexPoint(vertex)
            s.marker(SIMD3(p.x, p.y, p.z), Paint.red, radius: 0.22)
        }
        for edge in 0..<graph.edgeCount where graph.edgeHasCurve(edge) {
            try s.line(
                graph.sampleEdgeCurve(edgeIndex: edge, count: 48), Paint.series(edge), "edge curve")
        }
        var samples = 0
        for face in 0..<graph.faceCount {
            let grid = try s.require(
                graph.sampleFaceUVGrid(faceIndex: face, uSamples: 9, vSamples: 5), "face grid")
            samples += grid.positions.count
            try s.points(grid.positions, Paint.white, radius: 0.06, "surface samples")
            for (i, p) in grid.positions.enumerated() where i % 7 == 0 {
                try s.arrow(p, p + grid.normals[i] * 0.8, Paint.cyan)
            }
        }
        let edgeFacts: [String] = (0..<graph.edgeCount).map { edge in
            let range = graph.edgeRange(edge)
            return "edge \(edge) \(s.num(range.first, "first"))...\(s.num(range.last, "last")) "
                + "tol \(graph.edgeTolerance(edge)) same "
                + "\(graph.isEdgeSameParameter(edge)) \(graph.isEdgeSameRange(edge)) "
                + "closed \(graph.isEdgeClosed(edge)) \(graph.isEdgeClosedOnFace(edgeIndex: edge, faceIndex: 0)) "
                + "continuity \(graph.edgeMaxContinuity(edge)) from "
                + "\(String(describing: graph.edgeStartVertex(edge))) to "
                + "\(String(describing: graph.edgeEndVertex(edge)))"
        }
        let coedge = graph.coedgeRange(0)
        let faceFacts =
            "face tol \(graph.faceTolerance(0)), surface \(graph.faceHasSurface(0)), natural "
            + "\(graph.isFaceNaturalRestriction(0)), triangulated \(graph.faceHasTriangulation(0))"
        let pieces = [
            graph.shape(nodeKind: .face, nodeIndex: 0), graph.shape(nodeKind: .edge, nodeIndex: 0),
        ]
        for (i, piece) in pieces.enumerated() {
            try s.add(piece, Paint.series(i + 1), at: SIMD3(6, 0, 0), "rebuilt node")
        }
        let representations = [graph.surfaceCount, graph.curve3DCount, graph.curve2DCount]
        let active = [
            graph.activeSurfaceCount, graph.activeCurve3DCount, graph.activeCurve2DCount,
        ]
        s.note(
            (edgeFacts + [
                faceFacts, "\(samples) surface samples",
                "vertex tolerance \(graph.vertexTolerance(0)), wire closed \(graph.isWireClosed(0))",
                "coedge 0 range \(s.num(coedge.first, "first"))...\(s.num(coedge.last, "last")) pcurve "
                    + "\(graph.coedgeHasPCurve(0))",
                "surfaces and curves \(representations) active \(active)",
            ]).joined(separator: "; "))
    }

    private static func editing(_ s: DemoScene) throws {
        let shape = try s.require(Shape.box(width: 4, height: 4, depth: 4), "box")
        let graph = try s.require(BRepGraph(shape: shape, parallel: false), "graph")

        graph.beginDeferredInvalidation()
        let deferred = graph.isDeferredMode
        // Split edge 0 at the middle of its curve.
        let range = graph.edgeRange(0)
        let middle = graph.sampleEdgeCurve(edgeIndex: 0, count: 3)[1]
        let vertex = try s.require(
            graph.addVertex(x: middle.x, y: middle.y, z: middle.z, tolerance: 1e-6), "new vertex")
        let split = try s.require(
            graph.splitEdge(
                edgeIndex: 0, vertexIndex: vertex, param: (range.first + range.last) / 2),
            "split edge")
        graph.endDeferredInvalidation()
        graph.commitMutation()
        for (i, edge) in [split.subA, split.subB].enumerated() {
            try s.line(
                graph.sampleEdgeCurve(edgeIndex: edge, count: 8), Paint.series(i), "split half")
        }
        s.marker(middle, Paint.red, radius: 0.25)
        try s.add(shape, Paint.translucent(Paint.steel), "box")
        let valid = graph.validateMutation()

        let shell = try s.require(graph.addShell(), "shell")
        let solid = try s.require(graph.addSolid(), "solid")
        _ = graph.addFaceToShell(shellIndex: shell, faceIndex: 0, orientation: 0)
        _ = graph.addShellToSolid(solidIndex: solid, shellIndex: shell, orientation: 0)
        let compound = graph.addCompound(children: [(kind: .solid, index: solid)])
        let compSolid = graph.addCompSolid(solidIndices: [solid])
        let closed = graph.isShellClosed(0)
        graph.setShellIsClosed(shell, isClosed: false)
        let grouped = [
            graph.compoundParentCount(0), graph.compoundChildCount(0),
            graph.compSolidSolidCount(0), graph.compSolidCompoundCount(0),
        ]

        let copy = try s.require(graph.copy(copyGeometry: true), "copy")
        let moved = try s.require(
            graph.translated(dx: 6, dy: 0, dz: 0, copyGeometry: true), "translated graph")
        try s.add(
            moved.shape(nodeKind: .solid, nodeIndex: 0), Paint.blue, "translated graph's solid")
        let one = try s.require(graph.copyFace(0, copyGeometry: true), "copied face")
        try s.add(
            one.shape(nodeKind: .face, nodeIndex: 0), Paint.orange, at: SIMD3(0, 6, 0),
            "copied face")

        let before = graph.faceCount
        graph.appendFlattenedShape(
            try s.require(Shape.sphere(radius: 1.5), "ball"), parallel: false)
        graph.appendFullShape(
            try s.require(Shape.cylinder(radius: 1, height: 3), "pin"), parallel: false)
        for face in before..<graph.faceCount {
            try s.add(
                graph.shape(nodeKind: .face, nodeIndex: face), Paint.green, at: SIMD3(6, 7, 0),
                "appended face")
        }

        graph.setVertexPoint(vertex, x: middle.x, y: middle.y, z: middle.z + 0.01)
        graph.setVertexTolerance(vertex, tolerance: 0.02)
        graph.setEdgeTolerance(split.subA, tolerance: 1e-5)
        graph.setEdgeParamRange(split.subA, first: range.first, last: (range.first + range.last) / 2)
        graph.setEdgeSameParameter(split.subA, sameParameter: true)
        graph.setEdgeSameRange(split.subA, sameRange: true)
        graph.setEdgeDegenerate(split.subA, degenerate: false)
        graph.setEdgeIsClosed(split.subA, isClosed: false)
        graph.setWireIsClosed(0, isClosed: true)
        graph.setFaceTolerance(0, tolerance: 1e-6)
        graph.setFaceNaturalRestriction(0, naturalRestriction: false)
        let regular = graph.setEdgeRegularity(1, face1: 0, face2: 2, continuity: 0)

        graph.removeSubgraph(nodeKind: .compound, nodeIndex: compound ?? 0)
        graph.removeNode(nodeKind: .solid, nodeIndex: solid)
        let removed = graph.isRemoved(nodeKind: .solid, nodeIndex: solid)
        let dedup = graph.deduplicate()
        let compacted = graph.compact()
        let check = graph.validate()
        s.note(
            [
                "deferred \(deferred), split into \(split.subA) and \(split.subB), valid \(valid)",
                "added shell \(shell), solid \(solid), compound \(String(describing: compound)), "
                    + "compsolid \(String(describing: compSolid)), shell closed \(closed)",
                "compound parents and children, compsolid solids and compounds \(grouped)",
                "copy \(copy.faceCount) faces, regularity \(regular), removed \(removed)",
                "dedup \(dedup.canonicalSurfaces) surfaces \(dedup.canonicalCurves) curves, "
                    + "\(dedup.surfaceRewrites) \(dedup.curveRewrites) rewrites",
                "compact removed \(compacted.removedVertices) vertices \(compacted.removedEdges) "
                    + "edges \(compacted.removedFaces) faces, \(compacted.nodesAfter) nodes",
                "valid \(check.isValid) \(graph.isValid), \(check.errorCount) errors "
                    + "\(check.warningCount) warnings",
            ].joined(separator: "; "))
    }

    private static func assembly(_ s: DemoScene) throws {
        let shape = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let graph = try s.require(BRepGraph(shape: shape, parallel: false), "graph")
        let part = try s.require(
            graph.linkProductToTopology(
                shapeRootKind: Int(BRepGraph.NodeKind.solid.rawValue), shapeRootIndex: 0,
                placement: nil), "part product")
        let root = try s.require(graph.createEmptyProduct(), "root product")
        var placements: [(occurrenceIndex: Int, occurrenceRefIndex: Int)] = []
        for i in 0..<4 {
            var matrix = BRepGraph.identityLocationMatrix
            matrix[3] = Double(i) * 3.5
            matrix[11] = Double(i)
            let link = try s.require(
                graph.linkProducts(
                    parentProductIndex: root, referencedProductIndex: part, placement: matrix),
                "occurrence")
            placements.append(link)
        }
        // Draw what the graph says is where.
        for (i, link) in placements.enumerated() {
            let matrix = try s.require(
                graph.occurrenceRefLocalLocation(link.occurrenceRefIndex), "placement")
            try s.add(shape.located(matrix: matrix), Paint.series(i), "occurrence \(i)")
        }
        let kinds = [graph.productIsAssembly(root), graph.productIsPart(part)]
        let facts =
            "\(graph.productCount) products, \(graph.rootProductCount) roots "
            + "\(graph.rootProductIndices), \(graph.occurrenceCount) occurrences, root holds "
            + "\(graph.productComponentCount(root)), first link is product "
            + "\(graph.occurrenceProduct(placements[0].occurrenceIndex)) in "
            + "\(graph.occurrenceParentProduct(placements[0].occurrenceIndex)), shape root "
            + "\(String(describing: graph.productShapeRoot(part)))"
        let occurrences = graph.occurrences(
            ofNode: BRepGraph.NodeRef(kind: .solid, index: 0),
            from: BRepGraph.NodeRef(kind: .product, index: root))
        let byShape = graph.occurrences(
            of: shape, from: BRepGraph.NodeRef(kind: .product, index: root))

        let uid = try s.require(graph.uid(ofNodeKind: 2, index: 0), "UID")
        let back = try s.require(graph.node(forUID: uid), "node for UID")
        let refUID = try s.require(graph.uid(ofRefKind: 1, index: 0), "ref UID")
        let itemUID = try s.require(graph.itemUID(ofNodeKind: 2, index: 1), "item UID")
        let identities =
            "uid \(uid.isValid) (kind \(uid.kind), count \(uid.counter)) -> \(back.kind) "
            + "\(back.index), contains \(graph.contains(uid: uid)) "
            + "\(graph.contains(uid: refUID)) \(graph.contains(uid: itemUID)), ref "
            + "\(String(describing: graph.ref(forUID: refUID))), item "
            + "\(String(describing: graph.item(forUID: itemUID))), instance \(graph.instanceID != 0)"

        let refs = [
            graph.shellRefCount, graph.faceRefCount, graph.wireRefCount, graph.coedgeRefCount,
            graph.vertexRefCount, graph.solidRefCount, graph.childRefCount,
            graph.occurrenceRefCount,
        ]
        let child =
            "ref 0: \(String(describing: graph.refChildNodeKind(.face, refIndex: 0))) "
            + "\(graph.refChildNodeIndex(.face, refIndex: 0)), removed "
            + "\(graph.isRefRemoved(.face, refIndex: 0)), orientation "
            + "\(graph.refOrientation(.face, refIndex: 0)), occurrence ref "
            + "\(String(describing: graph.findOccurrenceRefIndex(for: 0))), child location "
            + "\(String(describing: graph.childRefLocalLocation(0)?.count))"

        let triangulation = try s.require(
            Triangulation.create(
                nodes: [SIMD3(0, 0, 5), SIMD3(2, 0, 5), SIMD3(0, 2, 5)], triangles: [0, 1, 2]),
            "triangulation")
        let triangles = try s.require(graph.createTriangulationRep(triangulation), "tri rep")
        let polygon = try s.require(
            Polygon3D.create(points: [SIMD3(0, 0, 0), SIMD3(2, 0, 0)]), "polygon")
        let polygonRep = try s.require(graph.createPolygon3DRep(polygon), "polygon rep")
        let onTriangles = try s.require(
            PolygonOnTriangulation.create(nodeIndices: [1, 2]), "polygon on triangulation")
        let onTriangleRep = graph.createPolygonOnTriRep(onTriangles, triRepId: triangles)
        graph.appendCachedTriangulation(faceIndex: 0, triRepId: triangles)
        graph.setCachedActiveIndex(faceIndex: 0, activeIndex: 0)
        graph.setCachedPolygon3D(edgeIndex: 0, polyRepId: polygonRep)
        if let onTriangleRep {
            graph.appendCachedPolygonOnTri(coedgeIndex: 0, polyRepId: onTriangleRep)
        }
        let flat = try s.require(
            Polygon2D.create(points: [SIMD2(0, 0), SIMD2(1, 0)]), "2D polygon")
        graph.setCachedPolygon2D(coedgeIndex: 0, poly2DRepId: 0)
        graph.repSetPolygon3D(polygonRep, polygon: polygon)
        graph.repSetTriangulation(triangles, triangulation: triangulation)
        graph.repSetPolygon2D(0, polygon: flat)
        if let onTriangleRep { graph.repSetPolygonOnTri(onTriangleRep, polygon: onTriangles) }
        let cache: [String] = [
            "reps: \(graph.triangulationCount) triangulations (\(graph.activeTriangulationCount))",
            "\(graph.polygon3DCount) 3D polygons (\(graph.activePolygon3DCount))",
            "\(graph.polygon2DCount) 2D (\(graph.activePolygon2DCount))",
            "\(graph.polygonOnTriCount) on triangles (\(graph.activePolygonOnTriCount))",
            "face mesh \(graph.cachedFaceMeshIsPresent(0)) \(graph.cachedFaceMeshTriRepCount(0)) "
                + "active \(graph.cachedFaceMeshActiveIndex(0)) gen "
                + "\(graph.cachedFaceMeshStoredOwnGen(0)) id "
                + "\(String(describing: graph.cachedFaceMeshTriRepId(0, repIndex: 0)))",
            "edge mesh \(graph.cachedEdgeMeshIsPresent(0)) "
                + "\(String(describing: graph.cachedEdgeMeshPolygon3DRepId(0))) "
                + "\(graph.cachedEdgeMeshStoredOwnGen(0))",
            "coedge mesh \(graph.cachedCoEdgeMeshIsPresent(0)) "
                + "\(String(describing: graph.cachedCoEdgeMeshPolygon2DRepId(0))) "
                + "\(graph.cachedCoEdgeMeshPolygonOnTriRepCount(0)) "
                + "\(String(describing: graph.cachedCoEdgeMeshPolygonOnTriRepId(0, repIndex: 0))) "
                + "\(graph.cachedCoEdgeMeshStoredOwnGen(0))",
            "active face rep \(String(describing: graph.meshFaceActiveTriangulationRepId(0)))",
            "edge rep \(String(describing: graph.meshEdgePolygon3DRepId(0)))",
            "coedge has mesh \(graph.meshCoEdgeHasMesh(0))",
            "edge has polygon \(graph.edgeHasPolygon3D(0))",
        ]
        graph.clearFaceMesh(faceIndex: 0)
        graph.clearEdgePolygon3D(edgeIndex: 0)
        _ = graph.productRemoveOccurrence(root, occurrenceRefIndex: placements[3].occurrenceRefIndex)
        _ = graph.productRemoveShapeRoot(root)
        s.note(
            ([
                facts, "assembly and part \(kinds)",
                "\(occurrences.count) occurrences by node, \(byShape.count) by shape", identities,
                "refs \(refs)", child,
            ] + cache).joined(separator: "; "))
    }

    private static func attributes(_ s: DemoScene) throws {
        let shape = try drilled(s)
        let graph = try s.require(BRepGraph(shape: shape, parallel: false), "graph")
        let highest = (0..<graph.faceCount).max {
            (centre(of: $0, in: graph)?.z ?? 0) < (centre(of: $1, in: graph)?.z ?? 0)
        }
        let top = BRepGraph.NodeRef(kind: .face, index: try s.require(highest, "top face"))
        graph.setAttribute("role", .string("datum"), for: top)
        graph.setAttribute("seen", .bool(true), for: top)
        graph.setAttribute("count", .int(3), for: top)
        graph.setAttribute("flatness", .double(0.01), for: top)
        graph.setAttribute("triangles", .ints([1, 2, 3]), for: top)
        graph.setAttribute("fit", .doubles([0.5, 1.5]), for: top)
        graph.setAttribute("role", .string("hole"), for: BRepGraph.NodeRef(kind: .face, index: 6))

        let snapshot = try graph.snapshot()
        let encoded = try GraphSnapshot.canonicalEncoder().encode(snapshot)
        let restored = try BRepGraph(snapshot: snapshot)
        let role = try s.require(restored.attribute("role", for: top), "restored attribute")
        let values = [
            restored.attribute("role", for: top)?.stringValue,
            restored.attribute("seen", for: top)?.boolValue.map { "\($0)" },
            restored.attribute("count", for: top)?.intValue.map { "\($0)" },
            restored.attribute("flatness", for: top)?.doubleValue.map { "\($0)" },
            restored.attribute("triangles", for: top)?.intsValue.map { "\($0)" },
            restored.attribute("fit", for: top)?.doublesValue.map { "\($0)" },
        ]
        // Draw the restored graph's faces, the attributed ones in their own colour.
        for face in 0..<restored.faceCount {
            let node = BRepGraph.NodeRef(kind: .face, index: face)
            let tagged = restored.attribute("role", for: node)?.stringValue
            try s.add(
                restored.shape(nodeKind: .face, nodeIndex: face),
                tagged == "datum" ? Paint.green : tagged == "hole" ? Paint.red : Paint.steel,
                "restored face \(face)")
        }
        var store = graph.attributes
        store.set("extra", .int(1), for: top)
        let annotated = store.annotatedNodeCount
        store.clear("extra", for: top)
        store.removeAll(for: top)
        let kept = store.value("role", for: BRepGraph.NodeRef(kind: .face, index: 6)) != nil

        graph.recordHistory(
            operationName: "split", original: top,
            replacements: [
                BRepGraph.NodeRef(kind: .face, index: 1), BRepGraph.NodeRef(kind: .face, index: 2),
            ])
        let derived = graph.findDerived(of: top)
        let original = graph.findOriginal(of: BRepGraph.NodeRef(kind: .face, index: 1))
        let records = graph.historyRecords
        let recipe = TopologyRef.createdBy(
            operationName: "split", kind: .face, occurrence: 1, leafOccurrence: nil)
        let references: [TopologyRef] = [
            .literal(top), recipe,
            .containedIn(
                parent: .literal(BRepGraph.NodeRef(kind: .solid, index: 0)), kind: .face,
                occurrence: 2),
            .splitOf(original: .literal(top), occurrence: 0),
        ]
        let resolved = references.map { reference -> String in
            switch graph.resolve(reference) {
            case .success(let node): return "\(node.kind) \(node.index)"
            case .failure(let error): return "\(error)".prefix(40) + ""
            }
        }
        let history =
            "history \(graph.historyRecordCount) enabled \(graph.isHistoryEnabled), "
            + "\(records.first?.operationName ?? "?") #\(records.first?.sequenceNumber ?? -1) maps "
            + "\(records.first?.mapping.count ?? 0), derived \(derived.count) "
            + "(\(graph.findDerivedOrSelf(of: top).count) with self, "
            + "\(graph.currentForms(of: top).count) current), original \(original.index) "
            + "valid \(original.isValid), has record \(graph.hasHistoryRecord(for: top)), deleted "
            + "\(graph.historyIsDeleted(top)) \(graph.historyDeletedNodes.count), first "
            + "\(String(describing: graph.historyRecord(at: 0)?.operationName))"
        graph.clearHistory()
        s.note(
            [
                "snapshot format \(snapshot.formatVersion) of \(encoded.count) bytes",
                "role \(String(describing: role.stringValue)), values \(values.compactMap { $0 })",
                "annotated \(annotated), kept \(kept), store \(graph.attributes.annotatedNodeCount)",
                history, "resolved \(resolved)",
            ].joined(separator: "; "))
    }
}
