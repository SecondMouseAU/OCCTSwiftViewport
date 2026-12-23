// SameValueRedrawTests.swift
// OCCTSwiftViewport Tests
//
// Issue #337: the live renderer compares the controller's published settings by value, so a
// host that writes a setting the value it already has, on every mouse move for example, draws
// no frame and keeps the TAA history. The other half, that a different value does draw, is
// `DrawOnChangeTests.controllerChange`, over the same list of properties.

import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

extension SettingsPictureState {
    /// The names of the fields that differ between this value and `other`.
    func fields(differingFrom other: SettingsPictureState) -> [String] {
        let mine = Mirror(reflecting: self).children
        let theirs = Mirror(reflecting: other).children
        return zip(mine, theirs).compactMap { pair -> String? in
            String(reflecting: pair.0.value) == String(reflecting: pair.1.value)
                ? nil : pair.0.label
        }
    }
}

extension ControllerChange {
    /// Writes the property the value it already has.
    @MainActor
    func rewrite(_ viewport: DrawingViewport) async {
        let controller = viewport.controller
        switch self {
        case .cameraState, .isAnimating: controller.animateTo(controller.cameraState, duration: 0)
        case .displayMode: controller.displayMode = controller.displayMode
        case .xrayOpacity: controller.xrayOpacity = controller.xrayOpacity
        case .showViewCube: controller.showViewCube = controller.showViewCube
        case .showAxes: controller.showAxes = controller.showAxes
        case .showGrid: controller.showGrid = controller.showGrid
        case .showOrientationGnomon:
            controller.showOrientationGnomon = controller.showOrientationGnomon
        case .showScaleBar: controller.showScaleBar = controller.showScaleBar
        case .lightingConfiguration:
            controller.lightingConfiguration = controller.lightingConfiguration
        case .selectionTint: controller.selectionTint = controller.selectionTint
        case .hoverTint: controller.hoverTint = controller.hoverTint
        case .selectionOutline: controller.selectionOutline = controller.selectionOutline
        case .hoverOutline: controller.hoverOutline = controller.hoverOutline
        case .backgroundColor: controller.backgroundColor = controller.backgroundColor
        case .darkModeBackgroundColor:
            controller.darkModeBackgroundColor = controller.darkModeBackgroundColor
        case .pickResult: controller.handlePick(result: nil)
        case .widgetPickResult: controller.clearWidgetPick()
        case .selectedBodyIDs: controller.selectedBodyIDs = controller.selectedBodyIDs
        case .hoveredBodyID: controller.hoveredBodyID = controller.hoveredBodyID
        case .lastPickNDC: controller.handlePick(result: nil, ndc: controller.lastPickNDC)
        case .edgeIntensity: controller.edgeIntensity = controller.edgeIntensity
        case .edgeLineConfiguration:
            controller.edgeLineConfiguration = controller.edgeLineConfiguration
        case .clipPlanes: controller.clipPlanes = controller.clipPlanes
        case .measurements: controller.measurements = controller.measurements
        case .measurementMode: controller.measurementMode = controller.measurementMode
        case .pendingMeasurementPoints: controller.cancelPendingMeasurement()
        case .enableDepthOfField: controller.enableDepthOfField = controller.enableDepthOfField
        case .dofAperture: controller.dofAperture = controller.dofAperture
        case .dofFocalDistance: controller.dofFocalDistance = controller.dofFocalDistance
        case .dofMaxBlurRadius: controller.dofMaxBlurRadius = controller.dofMaxBlurRadius
        case .enableSilhouettes: controller.enableSilhouettes = controller.enableSilhouettes
        case .silhouetteThickness: controller.silhouetteThickness = controller.silhouetteThickness
        case .silhouetteIntensity: controller.silhouetteIntensity = controller.silhouetteIntensity
        case .debugDisableCurvature:
            controller.debugDisableCurvature = controller.debugDisableCurvature
        case .debugDisableTessellation:
            controller.debugDisableTessellation = controller.debugDisableTessellation
        case .enableTAA: controller.enableTAA = controller.enableTAA
        case .taaBlendFactor: controller.taaBlendFactor = controller.taaBlendFactor
        case .enableProgressiveAccumulation:
            controller.enableProgressiveAccumulation = controller.enableProgressiveAccumulation
        case .pickableKinds: controller.pickableKinds = controller.pickableKinds
        case .pickFollowsDisplayMode:
            controller.pickFollowsDisplayMode = controller.pickFollowsDisplayMode
        case .pickRadius: controller.pickRadius = controller.pickRadius
        case .gridSize: controller.gridSize = controller.gridSize
        case .gridBaseSpacing: controller.gridBaseSpacing = controller.gridBaseSpacing
        case .gridSubdivisions: controller.gridSubdivisions = controller.gridSubdivisions
        case .gridStyle: controller.gridStyle = controller.gridStyle
        case .axisLength: controller.axisLength = controller.axisLength
        case .axisRadius: controller.axisRadius = controller.axisRadius
        case .axisStyle: controller.axisStyle = controller.axisStyle
        case .renderingQuality: controller.renderingQuality = controller.renderingQuality
        case .tessellationMaxFactor:
            controller.tessellationMaxFactor = controller.tessellationMaxFactor
        case .adaptiveTessellation:
            controller.adaptiveTessellation = controller.adaptiveTessellation
        case .uniformTessellationFactor:
            controller.uniformTessellationFactor = controller.uniformTessellationFactor
        case .lowPowerModeResponse:
            controller.lowPowerModeResponse = controller.lowPowerModeResponse
        case .isLowPowerModeEnabled:
            await viewport.power.setLowPower(controller.isLowPowerModeEnabled)
        case .drawsOnlyOnChanges: controller.drawsOnlyOnChanges = controller.drawsOnlyOnChanges
        }
    }
}

@MainActor
@Suite("A setting written its current value draws nothing (#337)")
struct SameValueRedrawTests {

    @Test(
        "Each published property written its current value draws no frame and keeps TAA",
        arguments: ControllerChange.allCases)
    func sameValue(change: ControllerChange) async throws {
        var config = DrawingViewport.configuration()
        config.enableTAA = true
        let viewport = try DrawingViewport(config)
        let controller = viewport.controller
        controller.enableProgressiveAccumulation = true
        for _ in 0..<5 { viewport.tick() }
        #expect(viewport.renderer.taaFrameIndex == 5)
        await change.rewrite(viewport)
        #expect(viewport.tick(), "the accumulation stopped")
        #expect(viewport.renderer.taaFrameIndex == 6, "\(change) restarted TAA")

        controller.enableTAA = false
        viewport.settle()
        let revision = controller.redrawSignal.revision
        await change.rewrite(viewport)
        #expect(!viewport.tick(), "\(change) drew a frame")
        #expect(controller.redrawSignal.revision == revision)
    }

    @Test("The values compared are the published properties, less the pick results")
    func everyPublishedPropertyIsCompared() {
        let controller = ViewportController()
        let published = Mirror(reflecting: controller).children.compactMap { child -> String? in
            guard "\(type(of: child.value))".hasPrefix("Published<"), let label = child.label
            else { return nil }
            return String(label.drop { $0 == "_" })
        }
        #expect(published.count > 50, "the controller's published properties were not found")
        let compared = Mirror(reflecting: SettingsPictureState(controller)).children
            .compactMap(\.label)
        let drawn = ControllerChange.allCases.filter(\.asksForAFrame).map(\.rawValue)
        #expect(Set(compared) == Set(drawn))
        #expect(
            Set(published).subtracting(compared) == [
                "pickResult", "widgetPickResult", "lastPickNDC",
            ])
    }

    @Test("animateTo the current camera, with no duration, draws no frame")
    func animateToCurrentState() throws {
        let viewport = try DrawingViewport.settled()
        let controller = viewport.controller
        for _ in 0..<3 {
            controller.animateTo(controller.cameraState, duration: 0)
            #expect(!viewport.tick())
        }
        // The same call with another camera is drawn.
        var target = controller.cameraState
        target.distance += 2
        controller.animateTo(target, duration: 0)
        #expect(viewport.tick())
        #expect(!viewport.tick())
    }

    @Test("A host that writes the hover and the selection on every mouse move draws one frame")
    func repeatedHover() throws {
        let viewport = try DrawingViewport.settled()
        let controller = viewport.controller
        var frames = 0
        for _ in 0..<50 {
            controller.hoveredBodyID = "sphere"
            controller.selectedBodyIDs = ["box"]
            if viewport.tick() { frames += 1 }
        }
        #expect(frames == 1)
        controller.hoveredBodyID = nil
        #expect(viewport.tick())
    }

    @Test("A value written back after a change is drawn again")
    func changedAndBack() throws {
        let viewport = try DrawingViewport.settled()
        let controller = viewport.controller
        let mode = controller.displayMode
        controller.displayMode = .wireframe
        #expect(viewport.tick())
        controller.displayMode = mode
        #expect(viewport.tick())
        // Changed and put back between two refreshes, the picture is the one on screen.
        controller.displayMode = .wireframe
        controller.displayMode = mode
        #expect(!viewport.tick())
    }

    @Test("An environment map is compared by its storage, and one field of a light by value")
    func lighting() {
        var lighting = LightingConfiguration.threePoint
        let map = Data(repeating: 7, count: 1 << 16)
        lighting.environmentMapData = map
        #expect(LightingPictureState(lighting) == LightingPictureState(lighting))
        var other = lighting
        other.environmentMapData = Data(repeating: 8, count: 1 << 16)
        #expect(LightingPictureState(lighting) != LightingPictureState(other))
        other.environmentMapData = nil
        #expect(LightingPictureState(lighting) != LightingPictureState(other))
        other = lighting
        other.fillLight.color.y = 0.25
        #expect(LightingPictureState(lighting) != LightingPictureState(other))
        other = lighting
        other.environmentMapURL = URL(fileURLWithPath: "/map.hdr")
        #expect(LightingPictureState(lighting) != LightingPictureState(other))
    }
}
