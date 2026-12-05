// LivePickSettingsTests.swift
// OCCTSwiftViewport Tests
//
// `ViewportController.pickableKinds`, `pickFollowsDisplayMode` and `pickRadius` (issue #274): the
// pick settings a host can change after the controller exists. The reference for every case is a
// controller created with the setting in its configuration, which is how the setting worked
// before: a live change must pick exactly as that one does, pixel for pixel, and changing back
// must pick as the controller did at the start. `PickParityRig` supplies the scene, the live
// renderer and the headless one, so the live and the offscreen pick are compared too.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

private let allKinds = Set(PrimitiveKind.allCases)

/// Two boxes with edges and corner vertices, side by side.
private func boxScene() -> [ViewportBody] {
    [pickableBox("a", at: SIMD3(-1, 0, 0)), pickableBox("b", at: SIMD3(1, 0.1, 0.3))]
}

/// The live pick of every second pixel of the frame, row by row.
@MainActor
private func snapshot(_ rig: PickParityRig, step: Int = 2) async -> [PickResult?] {
    var results: [PickResult?] = []
    for y in stride(from: 1, to: PickParityRig.size, by: step) {
        for x in stride(from: 1, to: PickParityRig.size, by: step) {
            results.append(await rig.livePick(SIMD2(x, y)))
        }
    }
    return results
}

private func kinds(of snapshot: [PickResult?]) -> Set<PrimitiveKind> {
    Set(snapshot.compactMap { $0?.kind })
}

@MainActor
@Suite("Pick settings change on a live controller (#274)")
struct LivePickSettingsTests {

    // MARK: pickableKinds

    @Test("A face-only kind set picks the face under an edge band; all kinds picks the edge again")
    func kindsChangeLive() async throws {
        let rig = try PickParityRig(bodies: boxScene(), displayMode: .shadedWithEdges)
        let all = await snapshot(rig)
        #expect(kinds(of: all).isSuperset(of: [.face, .edge]), "\(kinds(of: all))")
        let edgePixels = all.indices.filter { all[$0]?.kind == .edge }
        #expect(edgePixels.count > 20, "only \(edgePixels.count) edge pixels: vacuous")

        rig.controller.pickableKinds = [.face]
        // The pick texture is rewritten by each frame, so the change is read from the next one.
        #expect(rig.redraw())
        let faceOnly = await snapshot(rig)
        #expect(kinds(of: faceOnly) == [.face], "\(kinds(of: faceOnly))")
        // A pixel that was on an edge band is the face under it, or a miss where there is none.
        #expect(edgePixels.allSatisfy { faceOnly[$0] == nil || faceOnly[$0]?.kind == .face })
        let facePixels = edgePixels.filter { faceOnly[$0]?.kind == .face }
        #expect(
            facePixels.count > edgePixels.count / 2, "\(facePixels.count) of \(edgePixels.count)")

        // The same as a controller created with the set.
        let created = try PickParityRig(
            bodies: boxScene(), displayMode: .shadedWithEdges, pickableKinds: [.face])
        #expect(await snapshot(created) == faceOnly)

        // The headless pick follows the live one through `OffscreenRenderOptions(matching:)`.
        let comparison = await rig.compare(step: 2, options: rig.currentOptions())
        rig.expectParity(comparison)
        #expect(comparison.kinds == [.face], "\(comparison.kinds)")

        rig.controller.pickableKinds = allKinds
        #expect(rig.redraw())
        #expect(await snapshot(rig) == all)
    }

    @Test("A kind set is read from the next frame; the neighbourhood choice already uses it")
    func kindsApplyFromTheNextFrame() async throws {
        let rig = try PickParityRig(bodies: boxScene(), displayMode: .shadedWithEdges)
        let all = await snapshot(rig)
        let edgePixels = all.indices.filter { all[$0]?.kind == .edge }
        #expect(!edgePixels.isEmpty)

        // No frame in between: the exact pick reads the texture of the last frame.
        rig.controller.pickableKinds = [.face]
        #expect(await snapshot(rig) == all)

        // A neighbourhood pick filters by the set at the pick, so it never returns an edge, though
        // the texture it reads still has edge pixels.
        rig.controller.pickRadius = 3
        let near = await snapshot(rig)
        #expect(!kinds(of: near).contains(.edge) && !kinds(of: near).contains(.vertex))
        #expect(kinds(of: near).contains(.face))
    }

    @Test("Each kind subset picked live equals the same subset set at creation")
    func everySubset() async throws {
        let rig = try PickParityRig(bodies: boxScene(), displayMode: .shadedWithEdges)
        let masks: [Set<PrimitiveKind>] = [
            [], [.edge], [.vertex], [.face, .vertex], [.edge, .vertex],
        ]
        for mask in masks {
            rig.controller.pickableKinds = mask
            #expect(rig.redraw())
            let live = await snapshot(rig, step: 3)
            let created = try PickParityRig(
                bodies: boxScene(), displayMode: .shadedWithEdges, pickableKinds: mask)
            #expect(live == (await snapshot(created, step: 3)), "\(mask)")
            #expect(kinds(of: live).isSubset(of: mask), "\(mask): \(kinds(of: live))")
        }
    }

    // MARK: pickFollowsDisplayMode

    @Test("followsDisplayMode off picks the edges .shaded hides; back on, it does not")
    func followsDisplayModeChangesLive() async throws {
        let rig = try PickParityRig(bodies: boxScene(), displayMode: .shaded)
        let following = await snapshot(rig)
        #expect(!kinds(of: following).contains(.edge), "\(kinds(of: following))")

        rig.controller.pickFollowsDisplayMode = false
        #expect(rig.redraw())
        let free = await snapshot(rig)
        #expect(kinds(of: free).isSuperset(of: [.face, .edge]), "\(kinds(of: free))")
        let created = try PickParityRig(
            bodies: boxScene(), displayMode: .shaded, followsDisplayMode: false)
        #expect(await snapshot(created) == free)
        let comparison = await rig.compare(step: 2, options: rig.currentOptions())
        rig.expectParity(comparison)
        #expect(comparison.kinds.contains(.edge))

        rig.controller.pickFollowsDisplayMode = true
        #expect(rig.redraw())
        #expect(await snapshot(rig) == following)
    }

    @Test("A followsDisplayMode change reaches the arcs the frame samples for the pick")
    func followsDisplayModeReachesArcSampling() async throws {
        // The box has arcs and no edge indices: its only edges are the arcs, which `.shaded` does
        // not draw. They are sampled for the pick (`PickStampRules.samplesHiddenArcs`) only with
        // the setting off, so a pick finds them only if the new value reached the sampling.
        let scene = [pickableArcBox("ring")]
        let rig = try PickParityRig(bodies: scene, displayMode: .shaded)
        let following = await snapshot(rig)
        #expect(!kinds(of: following).contains(.edge), "\(kinds(of: following))")

        rig.controller.pickFollowsDisplayMode = false
        #expect(rig.redraw())
        let free = await snapshot(rig)
        let arcPixels = free.compactMap { $0 }.filter { $0.kind == .edge }
        #expect(arcPixels.count > 5, "\(arcPixels.count) arc pixels: arcs were not sampled")
        #expect(Set(arcPixels.map(\.bodyID)) == ["ring"])
        let created = try PickParityRig(
            bodies: scene, displayMode: .shaded, followsDisplayMode: false)
        #expect(await snapshot(created) == free)
        rig.expectParity(
            await rig.compare(step: 2, options: rig.currentOptions()), minimumHits: 20)

        // Turned back on, the frame stops sampling them.
        rig.controller.pickFollowsDisplayMode = true
        #expect(rig.redraw())
        #expect(await snapshot(rig) == following)
    }

    // MARK: pickRadius

    @Test("pickRadius is read at the pick: the next pick uses it, with no frame in between")
    func pickRadiusChangesLive() async throws {
        let rig = try PickParityRig(bodies: boxScene(), displayMode: .shadedWithEdges)
        let exact = await snapshot(rig)

        rig.controller.pickRadius = 3
        let wide = await snapshot(rig)
        #expect(wide != exact)
        #expect(kinds(of: wide).isSuperset(of: [.face, .edge, .vertex]), "\(kinds(of: wide))")
        #expect(wide.compactMap { $0 }.count > exact.compactMap { $0 }.count)
        let created = try PickParityRig(
            bodies: boxScene(), displayMode: .shadedWithEdges, pickRadius: 3)
        #expect(await snapshot(created) == wide)
        let comparison = await rig.compare(step: 2, options: rig.currentOptions())
        rig.expectParity(comparison)
        #expect(comparison.kinds.contains(.vertex))

        rig.controller.pickRadius = 0
        #expect(await snapshot(rig) == exact)
    }

    @Test("pickRadius clamps to 0...32 on set, as PickingConfiguration does")
    func pickRadiusClamps() {
        let controller = ViewportController()
        controller.pickRadius = 100
        #expect(controller.pickRadius == 32)
        controller.pickRadius = -4
        #expect(controller.pickRadius == 0)
        controller.pickRadius = 7
        #expect(controller.pickRadius == 7)

        var config = ViewportConfiguration()
        config.pickingConfiguration.pickRadius = 50  // the field is public: set after init
        #expect(ViewportController(configuration: config).pickRadius == 32)
    }

    // MARK: Plumbing

    @Test("The controller starts from its configuration, which stays as it was created")
    func seededFromConfiguration() {
        let defaults = ViewportController()
        #expect(defaults.pickableKinds == allKinds)
        #expect(defaults.pickFollowsDisplayMode)
        #expect(defaults.pickRadius == 0)

        var config = ViewportConfiguration()
        config.pickingConfiguration = PickingConfiguration(
            isEnabled: true, pickRadius: 5, followsDisplayMode: false, pickableKinds: [.edge])
        let controller = ViewportController(configuration: config)
        #expect(controller.pickableKinds == [.edge])
        #expect(!controller.pickFollowsDisplayMode)
        #expect(controller.pickRadius == 5)

        controller.pickableKinds = [.face, .vertex]
        controller.pickFollowsDisplayMode = true
        controller.pickRadius = 2
        #expect(controller.configuration.pickingConfiguration.pickableKinds == [.edge])
        #expect(!controller.configuration.pickingConfiguration.followsDisplayMode)
        #expect(controller.configuration.pickingConfiguration.pickRadius == 5)
        #expect(controller.configuration.pickingConfiguration.isEnabled)
    }

    @Test("OffscreenRenderOptions(matching:) copies the live values, not the creation-time ones")
    func matchingCopiesLiveValues() {
        var config = ViewportConfiguration()
        config.pickingConfiguration = PickingConfiguration(
            isEnabled: true, pickRadius: 5, followsDisplayMode: false, pickableKinds: [.edge])
        let controller = ViewportController(configuration: config)
        var options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(options.pickRadius == 5 && !options.pickFollowsDisplayMode)
        #expect(options.pickableKinds == [.edge])

        controller.pickableKinds = [.face]
        controller.pickFollowsDisplayMode = true
        controller.pickRadius = 9
        options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(options.pickRadius == 9 && options.pickFollowsDisplayMode)
        #expect(options.pickableKinds == [.face])
    }

    @Test("A controller whose pick settings are changed and put back picks as it did")
    func changedAndRestored() async throws {
        let rig = try PickParityRig(
            bodies: boxScene() + [pickableArcBox("ring", at: SIMD3(0, 2, 0))])
        let before = await snapshot(rig)
        let frameBefore = rig.live.renderHeadlessBGRA(
            width: PickParityRig.size, height: PickParityRig.size,
            backgroundColor: SIMD4(0, 0, 0, 1), frameCount: 1)

        rig.controller.pickableKinds = [.vertex]
        rig.controller.pickFollowsDisplayMode = false
        rig.controller.pickRadius = 4
        #expect(rig.redraw())
        #expect(await snapshot(rig) != before)

        rig.controller.pickableKinds = allKinds
        rig.controller.pickFollowsDisplayMode = true
        rig.controller.pickRadius = 0
        let frameAfter = rig.live.renderHeadlessBGRA(
            width: PickParityRig.size, height: PickParityRig.size,
            backgroundColor: SIMD4(0, 0, 0, 1), frameCount: 1)
        #expect(await snapshot(rig) == before)
        // Nothing is drawn differently by the pick settings.
        #expect(frameBefore != nil && frameBefore == frameAfter)
    }
}
