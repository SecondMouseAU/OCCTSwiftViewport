---
title: Power Measurements
parent: API Reference
---

# Power: what each battery-saving lever is worth

What a live viewport costs on a battery-powered device, and what each way of drawing less saves,
measured so that the Low Power Mode response could be chosen on numbers
([#300](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/300) for
[#290](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/290)). This is a measurement page,
not an API page. The figures are for library 1.3.6 (`adb730c`) on an iPhone 15 Pro and an iPad Pro
(M2), taken with the `Examples/PowerBench` app on 7 and 8 December 2026. An M4 MacBook Air was
measured later, off screen, on library 1.3.7: see [Mac](#mac).

**GPU busy time is not energy.** The harness times how long the GPU spends running the viewport's
command buffers. A GPU at a lower clock takes longer over the same work and draws less power while
doing it, and the system lowers clocks under light load, under heat and in Low Power Mode. Busy time
says how long the GPU has to stay awake and how much headroom is left, and ratios taken at one clock
state are a fair estimate of work saved. None of these figures is watts or battery hours. The only
energy figure here is CPU energy as the kernel bills it to the app.

## Topics
- [Short answers](#short-answers) · [Recommended Low Power Mode default](#recommended-low-power-mode-default) · [Pause when idle](#pause-when-idle) · [Results](#results) · [Mac](#mac) · [Method](#method) · [Not measured](#not-measured)

---

## Short answers

- **A still viewport is not cheap.** With default settings, on the three test scenes, it keeps the
  GPU busy 61 to 99% of every second, drawing the same picture again and again. Paused, the app draws
  nothing. A much lighter scene would keep the GPU less busy, but would still be redrawn at the full
  rate.
- **Low Power Mode alone does not fix that.** iOS and iPadOS cap the view at 60 fps and lower the
  clocks, so each frame takes 1.4 to 2.5 times as long and the GPU is still busy 68 to 99% of every
  second.
- **The chosen response** (30 fps, standard quality, no shadows, no ambient occlusion; anti-aliasing
  and silhouettes kept) cuts GPU busy time per second by **58 to 70% below what Low Power Mode alone
  leaves**, and moves at most 0.08% of pixels by more than 16 levels.
- **Pausing when idle** saves more than any of that. Since 1.3.7 the library does the equivalent by
  default: see [Pause when idle](#pause-when-idle).
- **A Mac is much the same, measured off screen.** On an M4 MacBook Air, a default view at its
  display's 60 fps kept the GPU busy 67 to 72% of every second at 0.7 to 1.9 W. The chosen response
  took that to 0.2 to 0.5 W. See [Mac](#mac).

## Recommended Low Power Mode default

Ordered by saving against visible loss. Rows 1 to 4 are the default the maintainer has accepted for
#290. "Per frame" means GPU time for one frame.

| # | Lever | Saving | Visible loss in a still frame | In the default |
|---|---|---|---|---|
| 1 | Standard quality, down from `.enhanced` or `.maximum` | 62 to 83% per frame for a host that asked for more; nothing for a default host | Curved outlines slightly more faceted: 0.9% of pixels over 16 levels zoomed in, 0.2 to 0.3% framed whole | yes |
| 2 | 30 fps | 31 to 50% of busy time below Low Power Mode's own 60 fps (50 to 72% below a 120 fps view without it) | None; motion is 30 fps | yes |
| 3 | Shadows off | 27 to 41% per frame | No pixel over 16 levels | yes |
| 4 | Ambient occlusion off | 15 to 32% per frame | Up to 0.04% over 16 levels | yes |
| 5 | MSAA 4x to 1x | 37 to 43% per frame | Jagged edges: 0.2 to 3.0% over 16 levels | no |
| 6 | Silhouettes off | 0 to 16% per frame | Outlines vanish: 0.1 to 1.9% over 16 levels | no |
| 7 | Shadow map 1024 instead of 2048 | 1 to 15% per frame | Next to none | no (moot with shadows off) |

Per-frame savings do not add up, because the levers share passes, so the chosen combination was
[measured as a whole](#low-power-mode-on).

Also measured, and left out:

- **TAA** is off by default. A host that turned it on pays up to 12% more per frame on the CAD and
  heightfield scenes (more on the 1000-body scene). It is not one of the levers in the accepted
  default.
- **Heightfield mesh cells of 6 or 8 px** (`heightfieldMeshCellPixels`) save 18 to 39% per frame on
  a heightfield and move 0.8 to 2.1% of pixels over 16 levels.
- **Drawing at 75% resolution** saves 32 to 46% per frame, softens the whole picture, and the
  library has no setting for it.
- **Picking off** saves 1 to 19% per frame and 19 to 26% of the CPU encoding time of the 1000-body
  scene with no visible change, but it removes picking. The saving points at a change that would lose
  nothing: in 1.3.6 the pick pass was encoded with every frame, whether or not anything picked.
  Since 1.3.8 it is encoded when something picks
  ([#304](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/304)).

## Pause when idle

A paused view ran no command buffers and used at most 17 ms of CPU time a second. The same still
picture at the default 120 fps took 61 to 99% of the GPU and 55 to 825 ms of CPU a second. Pausing
changes no pixel and helps whether or not Low Power Mode is on.

The measurement paused the `MTKView` from outside. The library now does the equivalent by default
(issue #303, [Drawing only on changes](Views.md#drawing-only-on-changes)): a refresh with nothing
new encodes no frame, and since issue #343 a still view's timer stops too. Of the two shapes,
asking for a redraw with `setNeedsDisplay` on each change would save the timer's own cost as well,
but it draws only what is announced, and a hand-made `Binding` announces nothing. Comparing sees it
at each refresh while the timer runs, and within 250 ms once it has stopped.

The cost of comparing, on a 13-inch M4 MacBook Air (`Mac16,12`), release build, one process, 60
calls to `draw()` a second from a timer (the screen was locked, so not from the display link), CPU
time of the whole process:

| | ms of CPU a second | frames a second |
|---|---|---|
| Drawing every call, 3 bodies | 45 to 98 | 60 |
| Nothing changed, 3 bodies | 2.5 to 4.4 | 0 |
| Nothing changed, 2000 bodies | 7 to 16 | 0 |
| No calls at all | 0.1 | 0 |

Since issue #343 a `MetalViewportView` that has drawn nothing for half a second pauses its
`MTKView`, so the "nothing changed" rows are what a view costs only in that half second. Paused, it
compares when a change is announced and otherwise 4 to 5 times a second, for the one kind of change
that announces nothing ([A still view](Views.md#a-still-view)).

Measured for that change on the same Mac, release build, one process, the view in no window (so
`draw(in:)` was called from a timer, as above), 10 seconds each, CPU time of the whole process.
The machine was heavily loaded by other work (load average over 300), which the first table's runs
were not, and the settings comparison of issue #337 is in these figures and not in those, so the
two tables are not comparable row for row:

| | ms of CPU a second, 3 bodies | 2000 bodies |
|---|---|---|
| Nothing changed, 60 calls a second | 7.3 | 19.5 |
| Nothing changed, 120 calls a second | 12.9 | 39.2 |
| Paused (5 checks a second) | 0.97 | 3.0 |
| No calls at all | 0.03 | |

One comparison took 97 to 225 microseconds with three bodies when repeated in a loop, all but 4 to
7 of them spent reading the controller's settings, which a paused view's checks leave unread until
the controller publishes a change. A check after 200 ms of sleep cost about 190 microseconds all
the same, against 28 for a timer that does nothing: on that machine most of a check was the cost of
waking. None of this was measured with the view on screen, on an idle Mac, or on a device.

The 2000-body figure varied between runs of the same build. These are not comparable with the device
figures on this page, which come from the harness below, and nothing here has been measured on an
iPhone or iPad. The levers in the tables are measured with `drawsOnlyOnChanges = false`, which is
what the harness sets.

## Results

Scenes: **CAD** is 120 curved parts (101,664 triangles), **close up** the same with the camera on six
of them, **heightfield** 2048 x 2048 cells with a skirt, **1000 bodies** 38,000 triangles in all.
"Busy" is GPU time in ms per second of wall time. A figure is the median of three rounds unless said
otherwise.

### A still viewport, Low Power Mode off

The default asks for 120 fps. A scene that cannot hold it (the heightfield on the GPU, 1000 bodies
on the CPU) runs as fast as it can.

iPhone 15 Pro, 1179 x 2556, on mains (charging), thermal mostly "fair":

| Scene | Setting | fps | Busy | Change | CPU ms/s | CPU mW |
|---|---|---|---|---|---|---|
| CAD | default | 120 | 758 | | 471 | 102 |
| CAD | 60 fps | 60 | 516 | -34% | 411 | 34 |
| CAD | 30 fps | 30 | 266 | -69% | 217 | 18 |
| CAD | paused | 0 | 0 | -100% | 1 | 0 |
| heightfield | default | 102 | 942 | | 381 | 23 |
| heightfield | 60 fps | 60 | 701 | -25% | 205 | 15 |
| heightfield | 30 fps | 30 | 381 | -60% | 83 | 10 |
| heightfield | paused | 0 | 0 | -100% | 0 | 0 |
| 1000 bodies | default | 96 | 675 | | 825 | 2442 |
| 1000 bodies | 60 fps | 60 | 480 | -31% | 471 | 1864 |
| 1000 bodies | 30 fps | 30 | 338 | -50% | 360 | 447 |
| 1000 bodies | paused | 0 | 0 | -100% | 2 | 0 |

The same phone on battery the day before, cooler ("nominal"): the default was 760, 965 and 741 ms/s
busy (CAD, heightfield, 1000 bodies), and the savings agreed within 4 points.

iPad Pro (M2), 3180 x 2384, on mains (charging), "nominal" (framed further out than the iPhone, see
[Method](#method)):

| Scene | Setting | fps | Busy | Change | CPU ms/s | CPU mW |
|---|---|---|---|---|---|---|
| CAD | default | 120 | 943 | | 398 | 213 |
| CAD | 60 fps | 59 | 540 | -43% | 320 | 65 |
| CAD | 30 fps | 30 | 264 | -72% | 214 | 20 |
| CAD | paused | 0 | 0 | -100% | 0 | 0 |
| heightfield | default | 86 | 995 | | 55 | 152 |
| heightfield | 60 fps | 60 | 717 | -28% | 118 | 40 |
| heightfield | 30 fps | 30 | 362 | -64% | 63 | 20 |
| heightfield | paused | 0 | 0 | -100% | 0 | 0 |
| 1000 bodies | default | 80 | 611 | | 712 | 2597 |
| 1000 bodies | 60 fps | 60 | 463 | -25% | 562 | 1954 |
| 1000 bodies | 30 fps | 30 | 284 | -53% | 395 | 512 |
| 1000 bodies | paused | 0 | 0 | -100% | 1 | 0 |

On the 1000-body scene, capping at 30 fps takes the app's CPU power from about 2.5 W to 0.5 W, a far
bigger drop than its CPU time.

### Low Power Mode on

The chosen response against what the system does by itself. On mains, thermal "nominal" or "fair".
Each cell is busy time and its change from "Low Power Mode alone".

| Device and scene | Low Power Mode alone: fps, busy | 30 fps only | Chosen response | Everything off, 30 fps |
|---|---|---|---|---|
| iPhone, CAD | 60, 773 | 392 (-50%) | **238 (-69%)** | 173 (-78%) |
| iPhone, heightfield | 53, 987 | 683 (-31%) | **379 (-62%)** | 245 (-75%) |
| iPhone, 1000 bodies | 50, 677 | 398 (-41%) | **219 (-68%)** | 117 (-83%) |
| iPad, CAD | 59, 718 | 455 (-37%) | **276 (-62%)** | 195 (-73%) |
| iPad, heightfield | 47, 987 | 583 (-37%) | **412 (-58%)** | 299 (-70%) |
| iPad, 1000 bodies | 57, 809 | 454 (-44%) | **241 (-70%)** | 134 (-83%) |

"Everything off" also drops MSAA and silhouettes. That buys 9 to 15 points more, for jagged edges and
lost outlines (0.2 to 3.6% of pixels over 16 levels). On the 1000-body scene the chosen response also
takes the app's CPU power from 593 to 364 mW (iPhone) and from 877 to 431 mW (iPad).

Busy time here is not comparable with the Low Power Mode off tables: the clocks differ.

### The cost of one frame

"Flat out": the renderer encodes frames off screen back to back, so the figure is the work in one
frame, not what is left of it after the display rate.

Default settings on a cool device, GPU ms per frame (CPU encoding in brackets where it is the limit):

| Device | CAD | heightfield | 1000 bodies |
|---|---|---|---|
| iPhone 15 Pro (on battery) | 5.9 | 9.1 | 6.4 (8.2) |
| iPad Pro (M2) | 7.6 | 11.7 | 7.7 (8.3) |

Change per lever against the default, under steady "serious" heat, so as ratios only; two rounds each:

| Lever | iPhone CAD | iPhone heightfield | iPad CAD | iPad heightfield |
|---|---|---|---|---|
| MSAA 1x | -43% | -38% | -37% | -38% |
| shadows off | -41% | -30% | -34% | -27% |
| ambient occlusion off | -31% | -15% | -32% | -20% |
| silhouettes off | -16% | +2% | -13% | 0% |
| ambient occlusion and silhouettes off | -34% | -21% | -40% | -26% |
| shadow map 1024 | -15% | -1% | -12% | -2% |
| picking off | -17% | -1% | -19% | -3% |
| MSAA, shadows, occlusion, silhouettes off | -79% | -76% | -80% | -76% |
| TAA on | +3% | +12% | -2% | +10% |
| 75% resolution | -38% | -46% | -46% | -32% |
| heightfield cells 6 px | | -27% | | -18% |
| heightfield cells 8 px | | -39% | | -35% |

The 1000-body scene is limited by the CPU encoding its draws, and under heat its smaller differences
are noise (some levers that only remove work measured about 20% slower). What does stand out: the
four-effects-off row takes 33 to 47% off its frame time, and picking off takes 19 to 26% off its CPU
encoding.

### Quality and tessellation

Standard is the default. Change in GPU time per frame against standard, flat out under heat:

| Setting | iPhone CAD | iPhone close up | iPad CAD | iPad close up |
|---|---|---|---|---|
| `.enhanced` | +162% | +494% | +178% | +356% |
| `.enhanced`, maximum factor 8 | +136% | +173% | +104% | +114% |
| `.enhanced`, uniform factor 4 | +170% | +113% | +108% | +65% |
| `.enhanced`, uniform factor 16 | +1401% | +799% | +917% | +403% |
| `.maximum` | +261% | +399% | +185% (ran as `.enhanced`) | +357% (ran as `.enhanced`) |
| `.maximum` with `debugDisableTessellation` | -12% | +2% | -10% | +1% |

Against standard, `.enhanced` and `.maximum` change 0.3 to 0.5% of pixels with the scene framed
whole, and about 2.3% zoomed in (0.9% over 16 levels). A `.maximum` view with
`debugDisableTessellation` draws what standard draws (no pixel differs by more than 2 levels) at
standard's cost, within the noise: the live downgrade a Low Power Mode response needs already exists.

### On screen under heat

Once a view cannot hold its frame rate, a cheaper frame is spent on more frames rather than on rest.
The hot iPad's default kept the GPU 92% busy on the CAD scene at 93 fps, and 99% on the heightfield
at 63 fps:

| Lever | CAD: busy, fps | heightfield: busy, fps |
|---|---|---|
| shadows off | -8%, +29% | 0%, +37% |
| ambient occlusion off | -6%, +29% | 0%, +24% |
| MSAA 1x | -16%, +29% | -8%, +51% |
| all four effects off | -32%, +29% | -39%, +90% |
| `.enhanced` | +6%, -64% | |

So for power the frame-rate cap has to come with the cheaper frame. Per-frame levers alone mostly buy
smoothness on a view that is already saturated.

### Visible cost

Share of pixels differing from the default's frame by more than 2 levels, and by more than 16, as a
range over both devices and the scenes:

| Lever | over 2 levels | over 16 levels |
|---|---|---|
| frame rate and pausing (the same frame), picking off (measured) | 0 | 0 |
| chosen Low Power Mode response | 1.4 to 7.4% | 0 to 0.08% |
| shadows off | 0.7 to 2.8% | 0 |
| ambient occlusion off | 0 to 7.1% | 0 to 0.04% |
| silhouettes off | 0.1 to 1.9% | 0.1 to 1.9% |
| MSAA 1x | 0.8 to 5.9% | 0.2 to 3.0% |
| MSAA, shadows, occlusion, silhouettes off | 2.2 to 10.6% | 0.2 to 3.6% |
| shadow map 1024 | up to 0.09% | 0 |
| TAA on | 6.1 to 16.5% | 1.4 to 5.6% |
| 75% resolution | 4.5 to 13.8% | 1.0 to 3.5% |
| heightfield cells 6 px | 5.7 to 6.9% | 0.8% |
| heightfield cells 8 px | 12.3 to 13.9% | 1.6 to 2.1% |

In the pictures the default is on the left and the lever on the right: the centre of the CAD scene at
2x, rendered off screen on a Mac at 2560 x 1600. They are for looking at; the percentages above are
from the devices.

Shadows off:

![CAD scene with and without shadows](images/power/cad-no-shadows.png)

Ambient occlusion off:

![CAD scene with and without ambient occlusion](images/power/cad-no-ssao.png)

MSAA 1x (kept at 4x in the default):

![CAD scene at 4x and 1x MSAA](images/power/cad-msaa1.png)

Silhouettes off (kept on in the default):

![CAD scene with and without silhouettes](images/power/cad-no-silhouettes.png)

Standard on the left against `.enhanced` on the right, zoomed in:

![Zoomed-in curved parts, standard and enhanced quality](images/power/cad-close-enhanced.png)

## Mac

A 13-inch M4 MacBook Air (`Mac16,12`, macOS 27.2.1, on mains), library 1.3.7 (`77b7903`), 13
December 2026. **Everything here is off screen**: the screen was locked, so there is no window, no
compositor and no display, and the target is 2560 x 1600. A backup and Spotlight indexing held two
or three of the ten processor cores throughout. Other processes used a median of 23 to 35 ms of GPU
time a second (about 75 in the close-up rounds), with peaks up to 280. The machine has no fan. Its
thermal state was "nominal" to "fair" and its clocks moved, so absolute times drift from round to
round.

Its built-in display refreshes 60 times a second, so a default view on it draws 60 frames a second,
not the 120 it asks for. The 60 fps rows are what a default view does there.

### Paced at a frame rate

The renderer's frames on a timer, with at most three on the GPU. "GPU W" is the whole GPU's power
from the system's energy counter (IOReport's "GPU Energy", readable without root). The counter is
not documented and was not checked against `powermetrics` or a meter. Each figure is the median of
three rounds, with the range in brackets.

| Scene | Setting | fps | Busy, ms/s | GPU W | CPU ms/s | CPU W |
|---|---|---|---|---|---|---|
| CAD | asks for 120 | 120 | 755 (737 to 762) | 3.03 (3.00 to 3.20) | 398 | 0.11 |
| CAD | 60 fps | 60 | 719 (659 to 739) | 0.89 (0.77 to 1.15) | 235 | 0.05 |
| CAD | 30 fps | 30 | 294 (284 to 323) | 0.54 (0.42 to 0.56) | 135 | 0.02 |
| CAD | chosen response | 30 | 187 (182 to 203) | 0.20 (0.17 to 0.28) | 122 | 0.03 |
| CAD | everything off, 30 fps | 30 | 102 (93 to 106) | 0.28 (0.27 to 0.29) | 106 | 0.01 |
| heightfield | asks for 120 | 106 | 989 (982 to 996) | 9.00 (5.66 to 9.38) | 219 | 0.03 |
| heightfield | 60 fps | 60 | 709 (650 to 713) | 1.91 (1.90 to 3.39) | 136 | 0.02 |
| heightfield | 30 fps | 30 | 616 (504 to 624) | 1.04 (0.93 to 1.06) | 71 | 0.01 |
| heightfield | chosen response | 30 | 316 (298 to 342) | 0.50 (0.49 to 0.53) | 57 | 0.01 |
| heightfield | everything off, 30 fps | 30 | 158 (153 to 169) | 0.18 (0.14 to 0.26) | 50 | 0.01 |
| 1000 bodies | asks for 120 | 119 | 789 (773 to 789) | 2.74 (1.82 to 2.93) | 747 | 3.63 |
| 1000 bodies | 60 fps | 60 | 671 (602 to 690) | 0.68 (0.62 to 0.79) | 452 | 1.52 |
| 1000 bodies | 30 fps | 30 | 273 (265 to 279) | 0.57 (0.40 to 0.59) | 316 | 0.55 |
| 1000 bodies | chosen response | 30 | 184 (144 to 191) | 0.16 (0.15 to 0.20) | 295 | 0.53 |
| 1000 bodies | everything off, 30 fps | 30 | 97 (97 to 101) | 0.27 (0.26 to 0.27) | 263 | 0.35 |

With no viewport the app read 0 ms/s of GPU time, 0.05 W and 3 ms of CPU a second.

- **Busy time understates what a lower frame rate saves here.** The GPU slows its clock when it has
  time to spare: the CAD frame took 6.4 ms at 120 fps and 12.0 ms at 60 fps, so halving the rate cut
  busy time by about 5% and GPU power by about 70%.
- **The chosen response**, against a default view at 60 fps, takes about 75% off GPU power and 52 to
  73% off busy time. This is with the Mac's own Low Power Mode off.
- **Dropping MSAA and silhouettes as well** cuts busy time further but not reliably power: on the CAD
  and 1000-body scenes the counter read higher than with the chosen response.

### One frame, flat out

Frames encoded back to back, two full runs together (six rounds). One heightfield round of the first
run is left out of this section: other processes used 144 ms of GPU time a second during it and the
default read 50 ms a frame. The log keeps it. Brackets are the lowest and highest round.

| Default settings | CAD | close up | heightfield | 1000 bodies |
|---|---|---|---|---|
| GPU ms per frame | 6.2 (4.3 to 7.5) | 10.9 (9.3 to 16.8) | 11.4 (11.0 to 14.7) | 6.9 (6.4 to 8.7) |
| CPU encoding, ms | 2.5 (1.8 to 2.9) | 3.3 (1.8 to 3.7) | 1.7 (1.4 to 1.8) | 6.9 (6.4 to 8.7) |

The 1000 bodies are limited by the CPU, as on the devices.

Change per lever against the default of the same round:

| Lever | CAD | heightfield | 1000 bodies |
|---|---|---|---|
| MSAA 1x | -37% (-39 to -32) | -40% (-56 to -36) | 0% (-33 to +26) |
| shadows off | -35% (-39 to -25) | -29% (-47 to -25) | -12% (-23 to -3) |
| ambient occlusion off | -27% (-35 to -17) | -17% (-36 to -8) | -9% (-22 to +11) |
| silhouettes off | -8% (-22 to +12) | +5% (-29 to +21) | +5% (-17 to +17) |
| ambient occlusion and silhouettes off | -28% (-43 to -25) | -20% (-44 to -15) | -23% (-40 to -14) |
| shadow map 1024 | -9% (-17 to -2) | -3% (-25 to +6) | +12% (-18 to +31) |
| picking off | -7% (-25 to 0) | +7% (-31 to +12) | -9% (-41 to +11) |
| MSAA, shadows, occlusion, silhouettes off | -75% (-80 to -72) | -71% (-81 to -69) | -38% (-55 to -26) |
| TAA on | +4% (-12 to +13) | +10% (-22 to +18) | +8% (-11 to +34) |
| 75% resolution | -33% (-48 to -24) | -32% (-56 to -18) | -18% (-36 to -11) |
| heightfield cells 6 px | | -15% (-56 to -7) | |
| heightfield cells 8 px | | -37% (-70 to -18) | |

| Quality, against standard | CAD | close up |
|---|---|---|
| `.enhanced` | +239% (+161 to +320) | +504% (+333 to +633) |
| `.enhanced`, maximum factor 8 | +165% (+105 to +210) | +188% (+87 to +228) |
| `.enhanced`, uniform factor 4 | +173% (+111 to +198) | +117% (+32 to +179) |
| `.enhanced`, uniform factor 16 | +1012% (+848 to +1363) | +549% (+275 to +668) |
| `.maximum` | +323% (+232 to +411) | +423% (+202 to +1397) |
| `.maximum` with `debugDisableTessellation` | +6% (-18 to +17) | +21% (-29 to +289) |

The rounds scatter widely on this machine. Read a change as real only where its whole range is on one
side of zero, and read its size loosely.

## Method

**Devices.** iPhone 15 Pro (A17 Pro, 1179 x 2556 drawable, mesh shaders) and iPad Pro 12.9 inch, 6th
generation (M2, no mesh shaders, so `.maximum` runs as `.enhanced`). The iPad's drawable was
3180 x 2384, above its panel's 2732 x 2048, because of its display scaling setting. iOS and iPadOS
27.2.1. Release build of the library with testability on.

**The iPad's scene was framed for portrait.** The harness fitted the camera to the screen's portrait
bounds while the iPad ran in landscape, so the camera stood about 29% too far back and the scene
covered about 60% of the area it should have. Every iPad run shares that framing, so one setting
against another on the iPad holds. Its absolute times and pixel percentages are for a smaller picture
of the scene than intended, and a well-framed view would very likely cost more per frame. The harness
has since been fixed, so a re-run will not reproduce the iPad's absolute figures.

**Levers.** Each is one change from `ViewportController.defaultConfiguration` (120 fps, standard
quality, 4x MSAA, shadows, ambient occlusion and silhouettes on, TAA off, picking on), except the
named combinations.

**Modes.** *Live*: a real `MetalViewportView` on screen, measured for 3 s after 1.5 s to settle.
*Flat out*: the renderer's own frame encoding off screen with three frames in flight, so the GPU (or,
for many bodies, the CPU) is the limit and the GPU time per completed frame is the cost of a frame.
*Paced* (used on the Mac): the same off-screen encoding on a timer at the frame rate, with at most
three frames on the GPU, so a scene the GPU cannot keep up with drops frames as a live view does.

**What is read.** The app swizzles `commit` on the command buffer class and reads `gpuStartTime` and
`gpuEndTime`; busy time is the union of those intervals for the viewport's queue, so the
compositor's work is not in it. CPU time is `getrusage`; CPU energy is `TASK_POWER_INFO_V2`.

**Checks.** Every result records the MSAA sample count, effective quality, whether ambient occlusion
passes ran, the TAA frame count, the uniform tessellation factor and the drawable size, and levers
that can change the picture are compared pixel by pixel with the default's frame. Three levers show
only indirectly: a 1024 shadow map in the pixel difference; picking off (the renderer skips the pick
pass when `pickingConfiguration.isEnabled` is false) in less CPU encoding time; and
`debugDisableTessellation` in standard's cost and picture, the recorded quality staying `.maximum`.

**Rounds.** Three, with the order reversed on alternate rounds and the default first in each scene.
A change is the median of the per-round ratios, each round against its own default.

**Power and heat.**

| Run | Power | Thermal state | Used |
|---|---|---|---|
| iPhone, still viewport (8 Dec) | charging | "nominal", then "fair"; "serious" for the last 4 of 81 | yes |
| iPhone, still viewport (7 Dec) | battery | "nominal" | as a cross-check; 74 of 81 results |
| iPhone, flat out | charging | "serious", then "critical" from result 114 of 144 | rounds 1 and 2 for CAD, 0 and 1 for the rest; ratios only |
| iPhone, on screen, every lever | charging | "critical" | no: stopped after 12 results |
| iPhone, Low Power Mode on | charging | "nominal", then "fair" | yes |
| iPad, still viewport | charging | "nominal" | yes |
| iPad, flat out | charging | "serious" from result 8 of 144 | rounds 1 and 2; ratios only |
| iPad, on screen, every lever | charging | "serious" | ratios only |
| iPad, Low Power Mode on | mains, full | "nominal" | yes |

The iPhone's flat-out CAD figures leave out round 0: its default was the first measurement of the
run and finished before the clocks fell (6.4 ms a frame, against 11.0 and 11.2 in the later rounds).

### Running it again

**The flat-out mode heats a device.** The iPad reached "serious" within eight results, the iPhone
reached "critical", and its on-screen run after that had to be stopped. `run-device.sh` stops the app
when a result reports "serious" or "critical"; take the full plan in pieces and let the device cool
between them. The buttons inside the app have no such cut-off.

```bash
cd Examples/PowerBench/scripts
./run-device.sh "<device name>" idle 3                                  # about 5 minutes
./run-device.sh "<device name>" full 3 --modes saturated --scenes cad   # a piece of the full plan
```

For Low Power Mode, switch it on in Control Centre and run again; every result records it. The
result lines behind this page are in `Examples/PowerBench/results/`:

```bash
cd Examples/PowerBench
python3 scripts/summarize.py results/ipad-idle-lpm-on.log.gz
python3 scripts/summarize.py results/mac-headless-lpm-off.log.gz
python3 scripts/summarize.py results/mac-saturated-lpm-off-run1.log.gz results/mac-headless-lpm-off.log.gz
python3 scripts/summarize.py results/iphone-saturated-lpm-off.log.gz --rounds 0,1 --rounds cad=1,2
python3 scripts/summarize.py results/ipad-saturated-lpm-off.log.gz --rounds 1,2
```

## Not measured

- **Mac on screen, and Mac Low Power Mode.** The screen was locked for the off-screen runs. With it
  unlocked, from `Examples/PowerBench/scripts`: `./run-mac.sh --plan idle --modes live`, and
  `./mac-low-power-pass.sh` (asks for a password; runs `powermetrics` with Low Power Mode off and
  then on, and has never been run). `powermetrics` would also check the Mac's GPU power figures.
- **Energy and battery life.** No system power, and no GPU power on the devices. The Mac's GPU
  figures are its energy counter's, unchecked. CPU energy is the kernel's own count, not checked
  against a meter. Instruments' Power Profiler was not tried on the devices.
- **Display and compositor power**, including whatever the panel saves by refreshing more slowly
  under a lower frame rate.
- **Interaction.** Every figure is for a still camera: no orbiting, selection or hover, section
  planes, x-ray, edge display modes or depth of field.
- **Real CAD models** and larger scenes.
- **The iPhone on screen with every lever**, stopped for heat.
- **Judgement of the loss.** It is counted in pixels on still frames. Nobody assessed motion at
  30 fps, or aliasing while the view turns.
