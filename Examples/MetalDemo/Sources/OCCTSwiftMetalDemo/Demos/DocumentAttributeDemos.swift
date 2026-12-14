// DocumentAttributeDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document-OCAF-Attributes.md: stored arrays and lists, transactions and
// functions, the elementary evaluators, standalone transformations and the shape fixers on
// that page.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentAttributeDemos {
    static let all: [Demo] = [
        Demo(.documentAttributes, "arrays", "Stored Arrays and Lists", arrays),
        Demo(.documentAttributes, "transactions", "Transactions and Functions", transactions),
        Demo(.documentAttributes, "elementary", "Elementary Evaluators", elementary),
        Demo(.documentAttributes, "transforms", "Stored Transformations", transforms),
        Demo(.documentAttributes, "fixers", "Shell and Solid Fixers", fixers),
    ]

    private static func arrays(_ s: DemoScene) throws {
        let document = try s.require(Document.create(), "document")
        var good: [Bool] = []

        good.append(document.setBooleanArray(tag: 1, values: [true, false, true]))
        good.append(document.hasBooleanArray(tag: 1))
        good.append(document.booleanArray(tag: 1) == [true, false, true])
        good.append(document.setBooleanList(tag: 2, values: [false]))
        good.append(document.booleanListAppend(tag: 2, value: true))
        good.append(document.hasBooleanList(tag: 2))
        good.append(document.booleanList(tag: 2)?.count == 2)
        good.append(document.booleanListClear(tag: 2))
        good.append(document.setByteArray(tag: 3, values: [1, 2, 250]))
        good.append(document.hasByteArray(tag: 3))
        good.append(document.byteArray(tag: 3) == [1, 2, 250])

        good.append(document.setIntegerList(tag: 4, values: [3, 1, 4, 1]))
        good.append(document.integerListAppend(tag: 4, value: 5))
        good.append(document.hasIntegerList(tag: 4))
        let integers = try s.require(document.integerList(tag: 4), "integer list")
        good.append(document.integerListClear(tag: 4))
        good.append(document.setRealList(tag: 5, values: [2.5, 4, 1.5]))
        good.append(document.realListAppend(tag: 5, value: 3))
        good.append(document.hasRealList(tag: 5))
        let reals = try s.require(document.realList(tag: 5), "real list")
        good.append(document.realListClear(tag: 5))

        good.append(document.setExtStringArray(tag: 6, values: ["alpha", "beta"]))
        good.append(document.hasExtStringArray(tag: 6))
        good.append(document.extStringArrayLength(tag: 6) == 2)
        good.append(document.extStringArrayValue(tag: 6, index: 1) != nil)
        good.append(document.setExtStringList(tag: 7, values: ["one"]))
        good.append(document.extStringListAppend(tag: 7, value: "two"))
        good.append(document.hasExtStringList(tag: 7))
        good.append(document.extStringListCount(tag: 7) == 2)
        good.append(document.extStringListValue(tag: 7, index: 0) != nil)
        good.append(document.extStringListClear(tag: 7))

        good.append(document.setReferenceArray(tag: 8, refTags: [1, 2, 3]))
        good.append(document.hasReferenceArray(tag: 8))
        good.append(document.referenceArray(tag: 8)?.count == 3)
        good.append(document.setReferenceList(tag: 9, refTags: [1]))
        good.append(document.referenceListAppend(tag: 9, refTag: 2))
        good.append(document.hasReferenceList(tag: 9))
        good.append(document.referenceList(tag: 9)?.count == 2)
        good.append(document.referenceListClear(tag: 9))

        good.append(document.setRelation(tag: 10, relation: "height = width / 2"))
        good.append(document.hasRelation(tag: 10))
        good.append(document.relation(tag: 10) != nil)
        good.append(document.setTick(tag: 11))
        good.append(document.hasTick(tag: 11))
        good.append(document.removeTick(tag: 11))
        good.append(document.setCurrentLabel(tag: 12))
        good.append(document.hasCurrentLabel())
        let current = document.currentLabel()

        let guid = "12345678-1234-1234-1234-123456789012"
        good.append(document.setUAttribute(tag: 13, guid: guid))
        good.append(document.hasUAttribute(tag: 13, guid: guid))
        let stored = document.uAttributeID(tag: 13, guid: guid)

        good.append(document.setIntPackedMap(tag: 14))
        good.append(document.intPackedMapIsEmpty(tag: 14))
        good.append(document.intPackedMapSetValues(tag: 14, values: [2, 3, 5, 7]))
        good.append(document.intPackedMapAdd(tag: 14, value: 11))
        good.append(document.intPackedMapRemove(tag: 14, value: 2))
        good.append(document.intPackedMapContains(tag: 14, value: 11))
        let primes = document.intPackedMapValues(tag: 14).sorted()
        let count = document.intPackedMapCount(tag: 14)
        good.append(document.intPackedMapClear(tag: 14))

        good.append(document.setNoteBook(tag: 15))
        good.append(document.noteBookExists(tag: 15))
        let real = document.noteBookAppendReal(tag: 15, value: 2.5)
        let integer = document.noteBookAppendInteger(tag: 15, value: 7)

        try s.bars(integers.map(Double.init), Paint.blue, at: .zero, "integer list")
        try s.bars(reals, Paint.orange, at: SIMD3(0, 4, 0), "real list")
        try s.bars(primes.map(Double.init), Paint.green, at: SIMD3(0, 8, 0), "packed map")
        let failed = good.indices.filter { !good[$0] }
        s.expect(failed.isEmpty, "every store and read, not \(failed)")
        s.note(
            "\(good.count) stores and reads; integers \(integers), reals \(reals), packed map "
                + "\(count) values \(primes); current label \(current.map(String.init) ?? "?"), "
                + "attribute \(stored ?? "?"), note book entries \(real.map(String.init) ?? "?") "
                + "and \(integer.map(String.init) ?? "?")")
    }

    private static func transactions(_ s: DemoScene) throws {
        let (document, assembly, plate, pin) = try DocumentAssemblyDemos.build(s)
        let node = try s.require(document.node(at: plate), "plate node")
        let shape = try s.require(node.shape, "plate shape")
        try s.add(shape, Paint.blue, "plate")

        document.setUndoLimit(10)
        let number = document.openNamedTransaction("rename")
        _ = node.setName("renamed")
        let during = document.transactionNumber
        let delta = try s.require(document.commitWithDelta(), "delta")
        delta.setName("rename")
        let deltaText =
            "\(delta.name ?? "?") \(delta.attributeDeltaCount) attribute deltas, empty "
            + "\(delta.isEmpty), times \(delta.beginTime) to \(delta.endTime)"

        // Nothing in Swift adds an alert to a report, so this one stays empty.
        let report = try s.require(Report(), "report")
        report.limit = 8
        let text = report.dump() + report.dump(gravity: .info)
        report.clear(gravity: .info)
        report.clear()

        let guid = "9e1d8b70-0000-4000-8000-000000000001"
        s.expect(document.newFunction(labelId: assembly, guid: guid), "a function")
        s.expect(
            document.setFunctionExecStatus(labelId: assembly, status: .succeeded), "a status")
        let status = document.functionExecStatus(labelId: assembly)
        let hasDriver = FunctionDriverTable.hasDriver(guid: guid)
        FunctionDriverTable.clear()
        s.expect(document.setFunctionScope(), "a function scope")
        // newFunction has already put it in the scope, so adding it again reports false.
        let added = document.functionScopeAdd(labelId: assembly)
        let scoped = document.functionScopeHas(labelId: assembly)
        s.expect(scoped, "a scoped function")
        let scopeCount = document.functionScopeCount
        let free = document.functionScopeFreeID
        _ = document.functionScopeRemove(labelId: assembly)
        _ = document.functionScopeRemoveAll()

        s.expect(document.setDimTol(
            labelId: pin, kind: 1, values: [0.05, 0.1], name: "diameter", description: "bore"),
            "a dimension tolerance")
        let kind = document.dimTolKind(labelId: pin)
        let values = document.dimTolValues(labelId: pin) ?? []
        let named = "\(document.dimTolName(labelId: pin) ?? "?") "
            + "(\(document.dimTolDescription(labelId: pin) ?? "?"))"

        s.expect(document.setPlacement(labelId: pin), "a placement")
        let placed = document.hasPlacement(labelId: pin)
        s.expect(
            document.setPresentation(labelId: plate, driverGUID: guid), "a presentation")
        _ = document.presentationSetDisplayed(labelId: plate, displayed: true)
        _ = document.presentationSetColor(labelId: plate, colorIndex: 3)
        _ = document.presentationSetTransparency(labelId: plate, value: 0.3)
        _ = document.presentationSetWidth(labelId: plate, width: 2)
        _ = document.presentationSetMode(labelId: plate, mode: 1)
        let shown =
            "displayed \(document.presentationIsDisplayed(labelId: plate)), colour "
            + "\(document.presentationGetColor(labelId: plate) ?? -1), transparency "
            + "\(s.num(document.presentationGetTransparency(labelId: plate), "transparency")), "
            + "width \(s.num(document.presentationGetWidth(labelId: plate), "width")), mode "
            + "\(document.presentationGetMode(labelId: plate) ?? -1), has "
            + "\(document.hasPresentation(labelId: plate))"
        document.unsetPresentation(labelId: plate)

        let naming = try s.require(document.createLabel(), "naming label")
        _ = document.recordNaming(on: naming, evolution: .primitive, newShape: shape)
        let empty = document.namingIsEmpty(on: naming)
        _ = document.setNamingVersion(on: naming, version: 2)
        let version = document.namingVersion(on: naming)
        let original = document.namingOriginalShape(on: naming) != nil
        let has = document.namingHasLabel(shape: shape)
        let found = document.namingFindLabel(shape: shape) != nil
        let until = document.namingValidUntil(shape: shape)
        let sameCount = document.sameShapeCount(shape: shape)
        let labels = document.sameShapeLabels(shape: shape).count
        _ = document.namingScopeValid(labelId: naming.labelId)
        _ = document.namingScopeValidChildren(labelId: naming.labelId)
        let valid = document.namingScopeIsValid(labelId: naming.labelId)
        let validCount = document.namingScopeValidCount
        _ = document.namingScopeUnvalid(labelId: naming.labelId)
        document.namingScopeClear()

        let target = try s.require(document.createLabel(), "link target")
        _ = document.xlinkCopy(targetLabelId: target.labelId, sourceLabelId: plate)
        _ = document.xlinkCopyWithLink(targetLabelId: target.labelId, sourceLabelId: pin)
        let filter = try s.require(IDFilter(ignoreAll: true), "filter")
        filter.keep(guid)
        let kept = filter.isKept(guid)
        filter.ignore(guid)
        let ignored = filter.isIgnored(guid)

        // The stored tolerance values, and the labels all of the above made.
        try s.bars(values, Paint.orange, at: SIMD3(5, 0, 0), height: 3, "tolerance values")
        let main = try s.require(document.mainLabel, "main label")
        try s.add(labelTree: main, at: SIMD2(-3, -4), spacing: 0.7)

        s.note(
            "transaction \(number) (\(during) open), \(deltaText); empty report dumps "
                + "\(text.count) characters; function status \(status.map { "\($0)" } ?? "?"), driver "
                + "\(hasDriver), scoped \(scoped) of \(scopeCount) (added again \(added)), free id \(free); dimtol "
                + "\(kind.map(String.init) ?? "?") \(values) \(named); placed \(placed); \(shown); "
                + "naming empty \(empty) version \(version) original \(original) has \(has) found "
                + "\(found) until \(until) same \(sameCount)/\(labels) valid \(valid) of "
                + "\(validCount); self contained \(document.isSelfContained(labelId: plate)); "
                + "attributes \(document.attributeCount(labelId: plate)), empty data set "
                + "\(document.dataSetIsEmpty(labelId: plate)), children \(document.childNodeCount(tag: 1)), "
                + "by id \(document.childIDCount(labelId: assembly, guid: guid)), items "
                + "\(document.assemblyItemCount() ?? -1); filter ignore all \(filter.isIgnoreAll) "
                + "kept \(kept) ignored \(ignored)")
    }

    private static func elementary(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        func ring(_ i: Int) -> Double { Double(i) / 36 * 2 * .pi }
        try s.line(
            (0...10).map {
                ElCLib.valueOnLine(u: Double($0) - 5, origin: SIMD3(0, -4, 0), direction: SIMD3(1, 0, 0))
            }, Paint.white, "line points")
        try s.line(
            (0...36).map { ElCLib.valueOnCircle(u: ring($0), center: .zero, normal: z, radius: 2) },
            Paint.blue, "circle points")
        try s.line(
            (0...36).map {
                ElCLib.valueOnEllipse(
                    u: ring($0), center: .zero, normal: z, majorRadius: 4, minorRadius: 2.5)
            }, Paint.orange, "ellipse points")
        var spheres: [SIMD3<Double>] = []
        var others: [SIMD3<Double>] = []
        var torus: [SIMD3<Double>] = []
        for i in 0..<24 {
            for j in -5...5 {
                let u = Double(i) / 24 * 2 * .pi
                let v = Double(j) / 5 * 1.4
                spheres.append(
                    ElSLib.valueOnSphere(u: u, v: v, origin: SIMD3(8, 0, 0), axis: z, radius: 2))
                torus.append(
                    ElSLib.valueOnTorus(
                        u: u, v: v * 2, origin: SIMD3(14, 0, 0), axis: z, majorRadius: 2,
                        minorRadius: 0.6))
                if j % 2 == 0 {
                    others.append(
                        ElSLib.valueOnPlane(
                            u: Double(i % 6) - 3, v: Double(j) / 2, origin: SIMD3(-9, 0, 0),
                            normal: z))
                    others.append(
                        ElSLib.valueOnCylinder(
                            u: u, v: Double(j) / 3, origin: SIMD3(0, 8, 0), axis: z, radius: 2))
                    others.append(
                        ElSLib.valueOnCone(
                            u: u, v: Double(j + 5) / 4, origin: SIMD3(8, 8, 0), axis: z,
                            refRadius: 1, semiAngle: 0.4))
                }
            }
        }
        try s.points(spheres, Paint.green, radius: 0.16, "sphere points")
        try s.points(torus, Paint.purple, radius: 0.12, "torus points")
        try s.points(others, Paint.cyan, radius: 0.16, "plane, cylinder and cone points")

        let tangent = ElCLib.d1OnCircle(u: 0.5, center: .zero, normal: z, radius: 2)
        try s.arrow(tangent.point, tangent.point + tangent.tangent, Paint.yellow)
        let onLine = ElCLib.d1OnLine(u: 3, origin: SIMD3(0, -4, 0), direction: SIMD3(1, 0, 0))
        s.marker(onLine.point, Paint.red, radius: 0.2)
        let normal = ElSLib.d1OnSphere(
            u: 0.5, v: 0.5, origin: SIMD3(8, 0, 0), axis: z, radius: 2)
        try s.arrow(normal.point, normal.point + normal.dU, Paint.yellow)
        try s.arrow(normal.point, normal.point + normal.dV, Paint.yellow)

        let line = ElCLib.parameterOnLine(
            origin: SIMD3(0, -4, 0), direction: SIMD3(1, 0, 0), point: onLine.point)
        let angle = ElCLib.parameterOnCircle(
            center: .zero, normal: z, radius: 2, point: tangent.point)
        let uv = ElSLib.parametersOnSphere(
            origin: SIMD3(8, 0, 0), axis: z, radius: 2, point: normal.point)
        s.expect(abs(line - 3) < 1e-9 && abs(uv.u - 0.5) < 1e-9, "parameters that come back")
        s.note(
            "parameter on the line \(s.num(line, "line")), on the circle \(s.num(angle, "angle")), "
                + "on the sphere (\(s.num(uv.u, "u")), \(s.num(uv.v, "v"))); 7 in [0, 2pi) is "
                + "\(s.num(ElCLib.inPeriod(u: 7, uFirst: 0, uLast: 2 * .pi), "period"))")
    }

    private static func transforms(_ s: DemoScene) throws {
        let points: [SIMD3<Double>] = [
            SIMD3(1, 0, 0), SIMD3(3, 0, 0), SIMD3(3, 1, 0), SIMD3(2, 1, 0), SIMD3(2, 2, 0),
            SIMD3(1, 2, 0), SIMD3(1, 0, 0),
        ]
        try s.line(points, Paint.white, "shape")
        func apply(_ t: GeomTransformation, _ color: SIMD4<Float>, _ what: String) throws {
            try s.line(
                points.map {
                    let q = t.apply(x: $0.x, y: $0.y, z: $0.z)
                    return SIMD3(q.x, q.y, q.z)
                }, color, what)
        }
        func make() throws -> GeomTransformation {
            try s.require(GeomTransformation(), "transformation")
        }
        let move = try make()
        move.setTranslation(dx: 0, dy: 4, dz: 0)
        try apply(move, Paint.blue, "translation")
        let turn = try make()
        turn.setRotation(originX: 0, originY: 0, originZ: 0, dirX: 0, dirY: 0, dirZ: 1, angle: 2)
        try apply(turn, Paint.green, "rotation")
        let grow = try make()
        grow.setScale(centerX: 0, centerY: 0, centerZ: 0, factor: 2)
        try apply(grow, Paint.orange, "scale")
        let point = try make()
        point.setMirrorPoint(x: 0, y: -1, z: 0)
        try apply(point, Paint.red, "point mirror")
        let axis = try make()
        axis.setMirrorAxis(originX: 0, originY: 0, originZ: 0, dirX: 0, dirY: 1, dirZ: 0)
        try apply(axis, Paint.purple, "axis mirror")
        let chain = try s.require(move.multiplied(by: turn), "composition")
        try apply(chain, Paint.cyan, "composition")
        let back = try s.require(move.inverted(), "inverse")
        try apply(back, Paint.grey, "inverse translation")

        let circle = try s.require(
            Curve3D.circle(center: SIMD3(10, 0, 0), normal: SIMD3(0, 0, 1), radius: 2), "circle")
        let offset = try s.require(
            Curve3D.offset(basis: circle, offset: 0.7, dirX: 0, dirY: 0, dirZ: 1), "offset curve")
        try s.add(circle, Paint.white, "basis circle")
        try s.add(offset, Paint.yellow, "offset circle")
        let plane = try s.require(
            Surface.plane(origin: SIMD3(10, 5, 0), normal: SIMD3(0, 0, 1)), "plane")
        let patch = Surface.rectangularTrimmed(basis: plane, u1: -2, u2: 2, v1: -1, v2: 1)
        try s.add(patch, Paint.magenta, "trimmed surface")
        let cylinder = try s.require(
            Surface.cylinder(origin: SIMD3(16, 0, 0), axis: SIMD3(0, 0, 1), radius: 1.5),
            "cylinder")
        try s.add(
            Surface.trimmedInU(basis: cylinder, param1: 0, param2: 4).flatMap {
                Surface.trimmedInV(basis: $0, param1: 0, param2: 3)
            }, Paint.cyan, "cylinder trimmed in u then v")

        let up = coordinateSystemUpDirection(.yUp)
        let converted = convertCoordinateSystem(
            x: 1000, y: 2000, z: 3000, from: .yUp, inputUnit: 0.001, to: .zUp, outputUnit: 1)
        s.note(
            "scale \(grow.scaleFactor), mirror negative \(point.isNegative), matrix value "
                + "\(s.num(turn.value(row: 1, col: 1), "matrix")); offset "
                + "\(offset.offsetValue) along \(offset.offsetDirection.map { "\($0)" } ?? "?"); "
                + "y-up is \(up), 1000, 2000, 3000 mm converts to \(converted)")
    }

    private static func fixers(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let shell = try s.require(box.subShapes(ofType: .shell).first, "shell")
        try s.add(box.fixSolid(), Paint.blue, "fixed solid")
        try s.add(shell.solidFromShellFixed(), Paint.green, at: SIMD3(3, 0, 0), "solid from shell")
        try s.add(box.fixEdgeConnect(), Paint.orange, at: SIMD3(6, 0, 0), "edge connected")
        let copy = try s.require(box.translatorCopy(), "translator copy")
        try s.add(copy, Paint.purple, at: SIMD3(9, 0, 0), "copy")
        let contiguous = box.findContigousEdges()
        let analysis = shell.analyzeShell()

        let face = try s.require(box.subShapes(ofType: .face).first, "face")
        let surface = face.recognizeCanonicalSurface()
        let disc = try s.require(Wire.circle(radius: 1), "circle")
        let ring = try s.require(Shape.fromWire(disc), "circle shape")
        let curve = ring.recognizeCanonicalCurve()
        try s.add(disc, Paint.yellow, at: SIMD3(0, 4, 0), "circle")

        let a = try s.require(Shape.vertex(at: SIMD3(0, 0, 0)), "vertex")
        let b = try s.require(Shape.vertex(at: SIMD3(0, 0, 1e-9)), "near vertex")
        let vertices = IntTools.computeVV(a, b)
        let range = IntTools.computeIntRange(tol1: 1e-3, tol2: 1e-3, angle: 0.1)
        let middle = IntTools.intermediatePoint(first: 0, last: 10)
        let aligned = IntTools.isDirsCoinside(
            dx1: 0, dy1: 0, dz1: 1, dx2: 0, dy2: 0, dz2: 1)
        let loose = IntTools.isDirsCoinside(
            dx1: 0, dy1: 0, dz1: 1, dx2: 0, dy2: 0.01, dz2: 1, tolerance: 0.1)
        s.note(
            "\(contiguous.contigousEdgeCount) contiguous edges, "
                + "\(contiguous.degeneratedShapeCount) degenerated; shell free edges "
                + "\(analysis.freeEdgeCount), bad \(analysis.hasBadEdges); copy same "
                + "\(copy.isSame(as: box)); face is \(surface.type), edge is \(curve.type); "
                + "vertex intersection \(vertices), range \(s.num(range, "range", digits: 4)), "
                + "middle \(s.num(middle, "middle")), directions \(aligned) \(loose)")
    }
}
