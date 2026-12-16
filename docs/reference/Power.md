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
The [Baseline](#baseline) section is a different kind of measurement: what a frame costs, taken so
that two builds of the library can be compared.

**GPU busy time is not energy.** The harness times how long the GPU spends running the viewport's
command buffers. A GPU at a lower clock takes longer over the same work and draws less power while
doing it, and the system lowers clocks under light load, under heat and in Low Power Mode. Busy time
says how long the GPU has to stay awake and how much headroom is left, and ratios taken at one clock
state are a fair estimate of work saved. None of these figures is watts or battery hours. The only
energy figure here is CPU energy as the kernel bills it to the app.

## Topics
- [Short answers](#short-answers) · [Recommended Low Power Mode default](#recommended-low-power-mode-default) · [Pause when idle](#pause-when-idle) · [Results](#results) · [Mac](#mac) · [Baseline](#baseline) · [Method](#method) · [Not measured](#not-measured)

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
(issue #303, [Drawing only on changes](Views.md#drawing-only-on-changes)): the view's timer keeps
running and a refresh with nothing new encodes no frame. Of the two shapes, asking for a redraw
with `setNeedsDisplay` on each change would save the timer's own cost as well, but it draws only
what is announced, and a hand-made `Binding` or a heightfield edit announces nothing. Comparing at
each refresh sees both.

The cost of comparing, on a 13-inch M4 MacBook Air (`Mac16,12`), release build, one process, 60
calls to `draw()` a second from a timer (the screen was locked, so not from the display link), CPU
time of the whole process:

| | ms of CPU a second | frames a second |
|---|---|---|
| Drawing every call, 3 bodies | 45 to 98 | 60 |
| Nothing changed, 3 bodies | 2.5 to 4.4 | 0 |
| Nothing changed, 2000 bodies | 7 to 16 | 0 |
| No calls at all | 0.1 | 0 |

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

## Baseline

What one frame of the viewport costs, taken the same way each time, so that a change to the library
can be judged by a before and an after
([#334](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/334), part of the performance work
in [#333](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/333)). It is the `baseline` plan of
`Examples/PowerBench`, the harness the rest of this page uses. It measures cost, not energy.

**Device figures have not been taken yet.** Every figure below is from one M4 MacBook Air, off screen.
The plan is written for an iPhone and an iPad: it compiles for iOS, and its heat cut-off and its run
script are in place, but nobody has run it on a device, so what it shows there, how long it takes
and whether the GPU there can time its render passes are all open.

### What it measures

Five scenes at the default configuration (4x MSAA, shadows, ambient occlusion and silhouettes on, TAA
off), drawn off screen into a target the size of the screen (2560 x 1600 on this Mac), three frames in
flight, with the camera still and with it orbiting (0.02 radian a frame about the vertical axis,
repeating every hundred frames):

| Scene | What |
|---|---|
| `cad` | 120 CAD-like parts, 101,664 triangles, seen whole |
| `cad-close` | the same 120 parts, close up |
| `many` | 1,000 small parts, 38,000 triangles |
| `dense` | 12 bodies, 1,080,000 triangles |
| `terrain` | a 2048 x 2048 heightfield (4,194,304 cells) |
| `mesh` | a binary or ASCII STL given with `--mesh FILE`, when there is one |

Each scene and camera gets, per frame:

- **CPU encode time**: the main thread's CPU time inside `encodeFrame`, not wall time.
- **Instructions** the process retired in the same window (`ri_instructions` from `proc_pid_rusage`,
  looked up at run time so the iOS target builds without `libproc.h`), and the cycles, which give the
  clock the CPU ran at.
- **GPU time**: the time at least one of the viewport's command buffers was running, over the frames
  of the burst. Time spent waiting for the CPU is not in it. The spacing of completions is recorded
  as well, and when it is longer than the GPU time the CPU set the frame time (the `many` scene).
- **GPU time of each render pass** (orbiting): shadow map, main, depth prepass, SSAO, SSAO blur and
  composite, with the length of the vertex and of the fragment stage of each.
- The passes and draws of one frame, the Metal memory the scene adds (`currentAllocatedSize` against
  a renderer with no body), and on every line the drawable size, thermal state, refresh limit, Low
  Power Mode, power source, load average, the speed check below and the commit the build is of.

Once, after the first round:

- the stall of loading 1,000,000 triangles on the main thread (the first frame of a new body minus a
  later frame), with and without `NormalSmoothing`, the smoothing alone, and the same stall for the
  1,000-body scene;
- what a view with nothing to draw costs: `draw(in:)` called 60 times a second for three seconds on
  a view with 120 bodies and with 1,000, against a process with no view;
- `Heightfield.replace`: 200 regions of 130 x 120 cells in the 2048 x 2048 field with the attribute
  channel (as `HeightfieldPerformanceTests` makes them, and the figure of
  [#331](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/331)), the same with heights only,
  and one 16 x 16 region.

Each scene is built twice, as two identical rigs, `base` and `base-again`, one after the other and
in the opposite order on alternate rounds. A rig gets a warm-up until its frame time holds still
within 8%, a still burst, an orbiting burst, then a burst timed pass by pass. Bursts are 0.4 s, with
a rest between rigs (0.25 s, twice that when the thermal state is above "nominal"; 2 s on a device),
so that a run takes under two minutes here and the heat of one measurement does not run into the
next. Rounds are the outer loop: a stop for heat after the first round still has every scene.

### The machine's speed moves, so each burst has a speed check

A fanless Mac slows its GPU as it heats, and a run, or a run that follows another, takes the same
frame much longer with no change to the code. Two runs on battery four minutes apart, the second
starting hot, read 47 to 128% apart in raw GPU time (their speed checks, below, read 7.8 and 14.7 ms),
and within the second the GPU time of `cad` orbiting went from 5.7 ms in the first round to 10.9 in
the last. So every burst is bracketed by a **speed check**: a fixed compute kernel in
`Examples/PowerBench/GPUSpeedCheck.swift` that has nothing to do with the library, timed just before
and just after the burst. `summarize.py` scales each burst's GPU time by it, to the fastest speed
seen, and prints that beside the raw time as "GPU ms at best speed".

The scaling is an estimate: a frame mixes arithmetic, memory and fixed-function work, and the check
is arithmetic. It was steady where it was tried: within the run whose raw GPU time doubled, the
scaled time of `cad` orbiting read 4.00, 4.13 and 4.01 ms in its three rounds. Between those two
runs it brought the differences of 47 to 128% down to 0.6 to 9.3%. It is not exact, and a pair that
has no need of it is better: where the speed checks of two runs agree, compare the raw times, and
rest the machine until they do.

### Noise, and which figure to trust

Every run carries its own noise: `base-again` against `base`, round by round, which
`summarize.py` prints as the "noise" table. A change between two builds smaller than a few times it
is not shown to be a change.

- **For the CPU, trust instructions.** CPU time followed the clock: the same scene's encode time
  of `cad` ranged from 0.6 to 3.4 ms across rounds and runs while its instruction count stayed
  between 10.6 and 11.1 million (the two runs below agree within 2.1% in every row, mostly within 1%).
  A change of a few percent in the CPU's work shows in instructions and does not in CPU time.
- **For the GPU, trust the scaled time between runs and the raw time within a run,** and neither
  for `many`: the CPU limits that scene (its CPU encode time is longer than its GPU time), and its
  GPU time rose 38 to 47% in the second run below, when the load average reached 34, with the same
  instructions and the same speed check.
- **The one-off costs move with the clock too.** Loading and `Heightfield.replace` are CPU work, so
  their times follow the clock and their instruction counts do not.

### Passes overlap

The GPU runs the vertex work of one render pass while it is still doing the fragment work of the one
before, so the time of a pass is not an interval the next one waits for, and the times of the passes
do not add up to the frame. The harness takes timestamps at the start and end of each pass's vertex
stage and of its fragment stage (`MTLCounterSamplingPoint.atStageBoundary`, which this GPU
supports; the plan leaves per-pass times out, and says so in the log, on one that does not) and
reports three figures per pass, only one of which adds up:

- **exclusive ms**: the part of the pass that no pass encoded before it covers, swept in the order
  the passes were encoded and across frames. A frame's exclusive times add up to the time the GPU ran
  at least one pass. The table shows that sum beside the command buffers' busy time; their ratio
  (coverage) was 0.97 to 1.04 over every pass burst of the run at the lower load and 0.88 to 1.05
  over the other's, which also shows the timestamps are in nanoseconds.
- **vertex stage ms** and **fragment stage ms**: each stage's own length. They overlap each other
  and the neighbouring passes, so they are not shares of a frame and are never summed.

### Mac figures

An M4 MacBook Air (`Mac16,12`, macOS 27.2.1), release build of commit `310d964` (library 1.3.8
plus this change), Low Power Mode off, on mains, off screen, 2560 x 1600, 16 December 2026. It has
no fan; the thermal state read "fair" throughout. Two runs of one build, ten minutes apart, three
rounds each (`results/mac-baseline-run1.log.gz` and `-run2`). The machine was shared: the load
average was 3.6 to 12.0 in run 1 and 3.6 to 34.1 in run 2 (a backup, indexing and other builds), and
other processes used a median of 0 and at most 26 ms of GPU time a second. Every line of the logs
carries its own load. The commits after `310d964` on this branch changed only how the memory figure
is read, the test probe, the summariser, the file layout and these pages; none of them touches how
a frame is timed.

**GPU time per frame, ms.** "Scaled" is at the best speed seen in either run. The noise is the
median gap between the two identical rigs of a run.

| Scene | Camera | Run 1 | Run 2 | Change | Run 1 scaled | Run 2 scaled | Change | Noise, scaled |
|---|---|---|---|---|---|---|---|---|
| cad | still | 4.55 | 4.56 | +0% | 3.42 | 3.56 | +4% | 4.2%, 6.7% |
| cad | orbit | 5.13 | 4.96 | -3% | 3.45 | 3.50 | +2% | 0.8%, 3.1% |
| many | still | 5.08 | 7.02 | +38% | 2.98 | 4.12 | +38% | 4.6%, 4.6% |
| many | orbit | 5.72 | 7.97 | +39% | 3.02 | 4.44 | +47% | 3.5%, 13.3% |
| cad-close | still | 11.62 | 14.25 | +23% | 8.36 | 8.23 | -2% | 5.3%, 3.4% |
| cad-close | orbit | 13.31 | 15.93 | +20% | 8.33 | 8.38 | +1% | 2.0%, 2.5% |
| dense | still | 7.43 | 9.10 | +22% | 5.61 | 5.44 | -3% | 0.7%, 2.5% |
| dense | orbit | 9.54 | 12.13 | +27% | 5.85 | 5.82 | -1% | 1.3%, 1.4% |
| terrain | still | 8.00 | 9.52 | +19% | 5.89 | 5.83 | -1% | 2.2%, 2.0% |
| terrain | orbit | 8.90 | 10.79 | +21% | 5.88 | 6.10 | +4% | 5.2%, 5.5% |

The speed check read 11.9 ms in run 1 and 13.2 in run 2, so the second ran 11% slower, and raw GPU
time differs by more than 5% in 8 of the 10 rows. **The aim was two runs of one build within 5% of
each other on raw GPU time, and that was not reached**: the machine's speed moved between the runs,
and nothing in the plan can hold a fanless Mac's clock still. **Scaled to the same speed, the eight
rows other than `many` agree within 4.1% (five of them within 2%).** `many` does not: it is the
CPU-bound scene, and run 2's CPU was slower for it (see below). The scaling is an estimate, and its
check is what makes the pair agree, so compare scaled figures only between logs that name the same
speed check.

An earlier pair, on battery, the second run starting hot, is in
`results/mac-baseline-battery-cool.log.gz` and `-hot` (the same frame code, commit `4a78cf3`): raw
GPU time differed by 47 to 128% and scaled time by 0.6 to 9.3%.

**CPU.** Instructions per frame, in millions, and encode time for comparison.

| Scene | Camera | Instructions M, run 1 | run 2 | Change | CPU encode ms, run 1 | run 2 | Frame interval ms, run 1 | run 2 |
|---|---|---|---|---|---|---|---|---|
| cad | still | 10.7 | 10.7 | +1% | 1.55 | 1.56 | 4.55 | 5.12 |
| cad | orbit | 10.7 | 10.9 | +1% | 2.06 | 2.03 | 5.15 | 6.82 |
| many | still | 88.0 | 87.9 | -0% | 7.70 | 11.89 | 7.87 | 13.36 |
| many | orbit | 88.0 | 87.8 | -0% | 8.28 | 13.91 | 8.50 | 16.33 |
| cad-close | still | 8.9 | 8.9 | -0% | 1.49 | 2.21 | 11.66 | 14.28 |
| cad-close | orbit | 9.0 | 9.0 | +0% | 1.81 | 2.08 | 13.62 | 16.41 |
| dense | still | 1.7 | 1.7 | +2% | 0.52 | 0.64 | 7.40 | 9.07 |
| dense | orbit | 1.7 | 1.7 | -0% | 0.53 | 0.61 | 9.51 | 12.08 |
| terrain | still | 10.1 | 10.1 | +0% | 1.30 | 1.56 | 8.00 | 9.52 |
| terrain | orbit | 10.1 | 10.1 | -0% | 1.38 | 1.69 | 8.90 | 11.02 |

CPU encode time in run 2 was 15 to 68% longer than in run 1 in 8 of the 10 rows, where the
instructions were the same to 2%: that is the machine, not the build. `many` is limited by its CPU,
so its frame interval, 7.9 and 13.4 ms standing, follows its CPU encode time (7.7 and 11.9 ms) and
not its GPU time.

**Where the GPU time goes**, camera orbiting. Exclusive ms per pass and its share of the frame. The
shares hold when the machine's speed changes (the ms do not). `main` is 62 to 69% of every scene;
the two SSAO passes are 30% of `cad-close`, 23 to 25% of `cad` and `many` and 16 to 17% of `dense` and
`terrain`; and `dense` spends 15% on its shadow map and depth prepass together, against 3 to 10% in the
other scenes.

| Scene | Pass | Run 1, ms | Share | Run 2, ms | Share |
|---|---|---|---|---|---|
| cad | shadow map | 0.16 | 3% | 0.16 | 3% |
| cad | main | 3.20 | 63% | 3.28 | 65% |
| cad | depth prepass | 0.20 | 4% | 0.17 | 3% |
| cad | ssao | 0.59 | 12% | 0.58 | 12% |
| cad | ssao blur | 0.57 | 11% | 0.57 | 11% |
| cad | composite | 0.30 | 6% | 0.30 | 6% |
| cad | sum of the passes | 5.09 | | 5.07 | |
| cad | command buffers busy | 5.16 | | 5.07 | |
| many | shadow map | 0.23 | 4% | 0.22 | 4% |
| many | main | 3.70 | 62% | 3.47 | 62% |
| many | depth prepass | 0.18 | 3% | 0.16 | 3% |
| many | ssao | 0.79 | 13% | 0.73 | 13% |
| many | ssao blur | 0.74 | 12% | 0.71 | 13% |
| many | composite | 0.37 | 6% | 0.35 | 6% |
| many | sum of the passes | 5.93 | | 5.61 | |
| many | command buffers busy | 5.85 | | 5.61 | |
| cad-close | shadow map | 0.18 | 1% | 0.21 | 1% |
| cad-close | main | 8.02 | 62% | 10.63 | 63% |
| cad-close | depth prepass | 0.25 | 2% | 0.32 | 2% |
| cad-close | ssao | 2.08 | 16% | 2.70 | 16% |
| cad-close | ssao blur | 1.88 | 14% | 2.14 | 13% |
| cad-close | composite | 0.77 | 6% | 0.87 | 5% |
| cad-close | sum of the passes | 13.04 | | 16.85 | |
| cad-close | command buffers busy | 13.21 | | 16.66 | |
| dense | shadow map | 0.62 | 6% | 0.80 | 7% |
| dense | main | 6.22 | 64% | 7.93 | 66% |
| dense | depth prepass | 0.92 | 9% | 0.95 | 8% |
| dense | ssao | 0.81 | 8% | 0.99 | 8% |
| dense | ssao blur | 0.80 | 8% | 0.90 | 8% |
| dense | composite | 0.36 | 4% | 0.45 | 4% |
| dense | sum of the passes | 9.76 | | 12.04 | |
| dense | command buffers busy | 9.89 | | 11.97 | |
| terrain | shadow map | 0.40 | 4% | 0.48 | 4% |
| terrain | main | 6.11 | 69% | 7.33 | 67% |
| terrain | depth prepass | 0.51 | 6% | 0.60 | 6% |
| terrain | ssao | 0.80 | 9% | 0.93 | 9% |
| terrain | ssao blur | 0.72 | 8% | 0.81 | 7% |
| terrain | composite | 0.37 | 4% | 0.41 | 4% |
| terrain | sum of the passes | 8.92 | | 10.89 | |
| terrain | command buffers busy | 8.88 | | 10.81 | |

**One-off costs** (the runs' own, no scaling):

| What | Run 1 | Run 2 |
|---|---|---|
| Smooth normals alone, 1,000,000 triangles | 1,309 ms | 1,109 ms |
| the same, instructions | 12,845 M | 12,836 M |
| First frame of the 1,000,000-triangle body, stall without smoothing | 5.0 ms | 4.1 ms |
| the same with smoothing | 1,140 ms | 2,258 ms |
| First frame of the 1,000 bodies (38,000 triangles), stall without smoothing | 12.5 ms | 23.5 ms |
| the same with smoothing | 56.5 ms | 105.6 ms |
| Metal memory the scene adds: `cad`, `cad-close`, `many`, `dense`, `terrain` | 4.3, 4.3, 6.8, 26.0, 46.4 MB | the same |
| Metal memory of a renderer with no body, at this drawable size | 233.5 MB | 233.5 MB |
| Still view, process with no view: main thread CPU, instructions | 3.7 ms/s, 22.3 M/s | 5.9 ms/s, 21.2 M/s |
| Still view, 120 bodies: main thread CPU, instructions, draw calls | 1.5 ms/s, 18.4 M/s, 60/s | 2.9 ms/s, 18.6 M/s, 60/s |
| Still view, 1,000 bodies: main thread CPU, instructions, draw calls | 2.8 ms/s, 35.5 M/s, 60/s | 8.6 ms/s, 35.7 M/s, 60/s |
| `Heightfield.replace`, 200 regions of 130 x 120, with attributes | 13.4 ms | 10.6 ms |
| the same, instructions | 87.5 M | 87.4 M |
| the same, heights only | 13.4 ms | 11.3 ms |
| `Heightfield.replace`, one region of 16 x 16 | 1.1 us | 0.9 us |

Memory is the same in every round, with one exception: the record of round 1 `cad` `base-again` in
both logs reads 111.6 MB, because the scene before it was still being freed when its starting
figure was taken. The table takes medians, so it is not in them, and the plan now waits for the
figure to settle before taking it and drops a reading that fell.

Times follow the clock, so read the instruction counts where there are any: smoothing and
`replace` agree between the runs to 0.2%, while their times differ by 15 to 20%. The stall of the
first frame with smoothing was 1,140 ms in run 1 and 2,258 ms in run 2, against 1,309 and 1,109 ms
for the smoothing alone: the second is the machine being busy (the load average was 8.6 on that
record and 25.7 when the run ended), not the code. Each is the median of three. A still view calls
`draw(in:)` 60 times a second here and draws no frame. At 120 bodies its main-thread CPU is no more
than that of a process with no view, so what it costs does not show in time, and its instructions
are no higher than the bare process's (which is itself noisy, 20 to 22 M a second). 1,000 bodies add
about 17 M instructions a second over 120, or 0.28 M for each of those calls.

**Against the figures quoted in [#333](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/333).**
Nothing contradicts them, and the baseline puts each at a point in a range the machine sets. In the
cool run on battery (speed check 7.8 ms) the orbiting GPU times were `cad` 3.6 (quoted 3.6),
`cad-close` 9.4 (about 8.7), `many` 4.1 (4.0), `terrain` 6.7 (6.2) and `dense` 6.7 (quoted 9.9). `dense`
alone is not reproduced when the machine is cool; it read 9.5 and 12.1 ms in the two runs above, whose
speed checks were 50 to 70% slower, and 15.4 in the hot run. Smoothing 1,000,000 triangles took 823 ms
cool (quoted 773) and 1,109 to 1,360 ms warm, and `Heightfield.replace` took 10.3 ms cool and 15.7 ms
hot, so the 16 to 20 ms quoted for it is a warm-machine figure, and against the 2.4 to 4.9 ms quoted
for before #298 the slowdown is about two to four times at the machine's best. A still window of 3
bodies (2.5 to 4.4 ms a second quoted) was not measured; 120 bodies read 0.8 to 2.9 ms a second on
the main thread. The quoted 48 MB for 1,000,000 triangles and 100,000 edge segments is near the sum
of 26.0 MB for the 1,080,000 triangles here (no edges) and 26.4 MB for 100,000 segments at the 264
bytes each that `FrameCostTests` pins, about 52 MB.

### Running it

On the Mac, with no window and nothing on screen (it takes about two minutes):

```bash
cd Examples/PowerBench/scripts
./run-mac.sh --headless --plan baseline          # prints the log's path
python3 summarize.py ../../../build/powerbench-results/mac-<stamp>.log
```

Check `uptime` first and let the machine rest for ten minutes after other heavy work: a fanless Mac's
GPU clock drops as it heats, and `run-mac.sh` waits only for a running test suite. Every line of the log
carries the load average and the thermal state, and `summarize.py` warns when the load was high.
`--rounds N` changes the three rounds, `--seconds S` the burst length (a burst is a fifth of it,
and at least 0.4 s; the default is 2), `--levers no-shadows,no-ssao` adds those variants of each scene
(the levers of [Method](#method)), and `--mesh model.stl` adds a scene from a binary or ASCII STL (the
file is read where it is, and only its triangle count goes into the log, not its name or path). The
`build/` folder is ignored by git, and a model file never belongs in the repository.

On a device:

```bash
./run-device.sh "<device name>" baseline         # about 5 to 7 minutes (not yet timed on a device)
```

Unlock the device first and leave the app in front (it keeps the screen awake). Start it cool: not
after another run, not hot from charging or from a game. Run it charging or on battery as the
comparison needs and say which, and switch Low Power Mode on or off the same way for both runs. The
plan is short bursts with rests between them, one round of every scene before the next round, and
the one-off costs after the first round, so a stop leaves the most useful results. The plan stops
measuring when the system reports "serious" or "critical", and writes a record saying so; the script
sees that word on any line, stops the app and exits 3, and the log up to that point is kept. Take
the rest later, from a cool device. `--mesh` is for the Mac; on a device the file would have to be
in the app's Documents folder, which the script does not do.

To compare two builds, take a baseline of each on the same machine, in the same state, and give both
logs to the summariser, before first:

```bash
python3 summarize.py before.log after.log
```

It prints each figure for both runs, the change, the noise of the two runs (the identical pair in
each), and "changed" where the change is larger than twice the larger noise. The logs behind the
Mac figures above are in `Examples/PowerBench/results/`:

```bash
python3 summarize.py ../results/mac-baseline-run1.log.gz ../results/mac-baseline-run2.log.gz
python3 summarize.py ../results/mac-baseline-run1.log.gz       # one log: tables, rounds, noise
```

Read it like this:

- For the CPU, read the instructions. CPU encode ms is for the picture of what the main thread did,
  not for judging a change.
- For the GPU, read the figures scaled to the same GPU speed, and the speed check line above them:
  when it differs by more than 3% between the logs, the raw times are not like for like. A change
  inside the noise is not shown to be a change. Leave `many` to the instructions.
- A fanless machine gets slower during a run (the "round by round" table). `--rounds 0,1` keeps
  only the first rounds of each log when the third read slow in one run and not the other.
- The per-pass table says where a GPU change went: compare exclusive ms, which add up.
- The one-off costs are the median of a few runs and follow the clock like any CPU time, so read
  their instruction counts, and their times to the nearest 20%.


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

- **The baseline on an iPhone or an iPad.** Not run: no device figures, no timing of the plan on a
  device, and it is not known whether those GPUs can time render passes at stage boundaries (the
  plan says so in its log when they cannot) or whether the system gives a process its instruction
  count there (the plan says so too). The baseline's Mac runs are off screen with a timer, not a live
  `MetalViewportView` on its display link.
- **Mac baseline at other settings**: Low Power Mode, battery against mains in a pair, or another
  Mac. Two runs on battery are in `results/` as evidence of the heat effect only.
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
