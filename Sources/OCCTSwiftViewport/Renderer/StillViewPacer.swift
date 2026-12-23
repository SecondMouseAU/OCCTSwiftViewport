// StillViewPacer.swift
// OCCTSwiftViewport
//
// Stops a still view's timer (#343). A view that draws only on changes still asked "has the
// picture changed?" at every refresh, up to 120 times a second. After a short still period this
// pauses the view and asks the same question far less often: at once when something announces a
// change, and a few times a second for what announces nothing. Design and the list of what wakes
// the view: `docs/reference/Views.md#a-still-view`.

import Combine
import Foundation
import MetalKit

/// Pauses the `MTKView` of a `MetalViewportView` while its picture is still, and wakes it.
///
/// Asleep, the view's own timer is paused and nothing is drawn. The question the renderer asked
/// at each refresh (`ViewportRenderer.frameIsDue(in:)`) is asked again when a change is
/// announced and every `checkInterval` otherwise, and the first time a frame is due the view
/// draws it and runs again. An announcement only asks the question, so one that changes no
/// value draws nothing (#337).
@MainActor
final class StillViewPacer {
    /// How long a running view must have drawn nothing before it is paused.
    static let stillPeriod: TimeInterval = 0.5
    /// The longest a change that announces nothing waits to be seen: the time between two
    /// checks of a paused view, leeway included.
    static let checkInterval: TimeInterval = 0.25
    /// How much of `checkInterval` the system may move a check by, to share a wake-up.
    static let checkLeeway: TimeInterval = 0.05

    private weak var renderer: ViewportRenderer?
    private weak var controller: ViewportController?
    /// The view this may pause, the one `MetalViewportView` made, and never a host's own.
    private weak var view: MTKView?
    private var settingsChanges: AnyCancellable?
    private var timer: DispatchSourceTimer?
    private var checkIsScheduled = false
    /// Whether the controller has published a change since its settings last matched.
    ///
    /// While it has not, a check leaves the settings unread.
    private var settingsMayHaveChanged = true
    /// Whether the signal and the bodies' shared contents hold a waker of this view's, and
    /// which contents do.
    private var isListening = false
    private var contentsListenedTo: [any InPlaceBodyContent] = []
    private var lastActivity: TimeInterval

    /// Whether the view is paused.
    private(set) var isAsleep = false
    /// Times the question was asked of a paused view, and how many of those left the settings
    /// unread; for tests.
    private(set) var checksWhileAsleep = 0
    private(set) var checksWithoutSettings = 0
    /// The clock, in seconds; a test's own to move time by hand.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime } {
        didSet { lastActivity = now() }
    }
    /// Whether a paused view checks on a timer; a test turns it off to make every check itself.
    var checksOnTimer = true
    /// Whether a frame drawn in `view` could be seen; a test's own for a view in no window.
    var canShow: @MainActor (MTKView) -> Bool = StillViewPacer.isOnScreen

    /// Whether `view` is in a window, and on iOS and visionOS in a scene in the foreground.
    static func isOnScreen(_ view: MTKView) -> Bool {
        #if os(macOS)
            return view.window != nil
        #else
            guard let state = view.window?.windowScene?.activationState else { return false }
            return state == .foregroundActive || state == .foregroundInactive
        #endif
    }

    init() {
        lastActivity = ProcessInfo.processInfo.systemUptime
    }

    /// Lets this pause `view`, which `renderer` draws for `controller`.
    func attach(view: MTKView, renderer: ViewportRenderer, controller: ViewportController?) {
        if isAsleep { wakeUp(drawing: false) }
        self.view = view
        self.renderer = renderer
        self.controller = controller
        lastActivity = now()
        // Sent before the value is stored, so the check is put off until it has been.
        settingsMayHaveChanged = true
        settingsChanges = controller?.objectWillChange.sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settingsMayHaveChanged = true
                self?.requestCheck()
            }
        }
    }

    /// A frame was drawn, or tried: the view is not still.
    ///
    /// Something other than this can draw a paused view (a refresh its timer had already sent),
    /// and it then runs again as it does after any other frame.
    func viewDrew() {
        if isAsleep { wakeUp(drawing: false) }
        lastActivity = now()
    }

    /// A refresh of `view` found nothing to draw.
    func viewWasStill(_ view: MTKView) {
        guard view === self.view, !isAsleep, now() - lastActivity >= Self.stillPeriod,
            canShow(view)
        else { return }
        fallAsleep(view)
    }

    /// Asks a paused view whether a frame is due, once the caller has finished its change.
    ///
    /// Cheap to call on every change: a running view ignores it, and a paused one asks once
    /// however many calls come before it does.
    func requestCheck() {
        guard isAsleep, !checkIsScheduled else { return }
        checkIsScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.checkIsScheduled = false
                self?.check()
            }
        }
    }

    /// Asks a paused view whether a frame is due, and wakes it if one is.
    func check() {
        guard isAsleep else { return }
        // Out of its window or in the background a view is left to its own timer, which the
        // system stops there, as it was before this existed: nothing is drawn or checked.
        guard let view, let renderer, canShow(view) else {
            wakeUp(drawing: false)
            return
        }
        checksWhileAsleep += 1
        // Every setting compared is a published property, and a paused view's settings are the
        // ones drawn, so they are read again only once the controller has published a change.
        // Cleared before the question is asked, so a change published during it is kept.
        let comparingSettings = settingsMayHaveChanged
        settingsMayHaveChanged = false
        if !comparingSettings { checksWithoutSettings += 1 }
        // Read before the question is asked, so a change made during it wakes the view.
        let heard = isListening ? nil : Heard(controller?.redrawSignal, renderer.inPlaceContents)
        if renderer.frameIsDue(in: view, comparingSettings: comparingSettings) {
            wakeUp(drawing: true)
        } else if let heard {
            listen(from: heard)
        }
    }

    /// The counts and versions that announce a change, as they stood when read.
    private struct Heard {
        var signal: RedrawSignal?
        var revision: UInt64
        var presentation: UInt64
        var contents: [(content: any InPlaceBodyContent, version: UInt64, boundsVersion: UInt64)]

        init(_ signal: RedrawSignal?, _ contents: [any InPlaceBodyContent]) {
            self.signal = signal
            revision = signal?.revision ?? 0
            presentation = signal?.presentation ?? 0
            self.contents = contents.map { ($0, $0.version, $0.boundsVersion) }
        }
    }

    private func fallAsleep(_ view: MTKView) {
        isAsleep = true
        // The refresh that found the view still has just compared the settings.
        settingsMayHaveChanged = false
        view.isPaused = true
        if checksOnTimer { startTimer() }
        // The first check sets the wakers, and sees what changed since this refresh compared.
        requestCheck()
    }

    private func wakeUp(drawing: Bool) {
        isAsleep = false
        timer?.cancel()
        timer = nil
        controller?.redrawSignal.cancelWake(of: self)
        for content in contentsListenedTo { content.changeWakers?.remove(for: self) }
        contentsListenedTo = []
        isListening = false
        lastActivity = now()
        guard let view else { return }
        // Drawn here, not left to the view's timer, so the frame is no later than a running
        // view's would be. Still paused, so the view's own refresh cannot run inside it.
        if drawing { view.draw() }
        view.isPaused = false
    }

    /// Has the signal and the bodies' shared contents call back at their next change, or at
    /// once if they have changed since `heard` was read.
    private func listen(from heard: Heard) {
        let waker: @Sendable () -> Void = { [weak self] in
            // Called on any thread, and perhaps from inside a draw.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Each waker is called once, so they are set again if the view stays paused.
                    self?.isListening = false
                    self?.check()
                }
            }
        }
        isListening = true
        contentsListenedTo = heard.contents.map(\.content)
        heard.signal?.wakeOnChange(
            of: self, revision: heard.revision, presentation: heard.presentation, waker)
        for entry in heard.contents {
            entry.content.wakeOnChange(
                of: self, version: entry.version, boundsVersion: entry.boundsVersion, waker)
        }
    }

    private func startTimer() {
        let interval = Self.checkInterval - Self.checkLeeway
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + interval, repeating: interval,
            leeway: .milliseconds(Int(Self.checkLeeway * 1000)))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.resume()
        self.timer = timer
    }
}
