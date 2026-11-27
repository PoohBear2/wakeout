# v5 — eight exercises, camera-free trackers, tests (Nov 2026)

Wakeout is an exercise alarm now, not a pushup alarm. Detection was split in
two so every rule about what counts can be tested without a camera:

- **Camera side** — `ExerciseDetector` (capture session, phone-motion gate)
  and `PoseEstimator` (MoveNet Thunder + person crop, now steering on the arms
  for pushups and on the whole body for everything else). Output: a
  `PoseFrame` of 17 keypoints.
- **Trackers** — pure Swift, fed `PoseFrame`s: `PushupTracker` (the v4.5
  machine below, lifted out unchanged), `RepTracker` + one `RepSpec` per rep
  exercise, `HoldTracker` + `PlankSpec`. See `ExerciseSpecs.swift`.

| Exercise | Phone | Judged by (all relative to the user's own setup pose) |
|---|---|---|
| Push-ups | on its side, head-on | elbow angle — v4.5, below |
| Squats | upright | hip drop toward knee height (0 standing … 1 thighs parallel); 0.40 / 0.55 / 0.78 by tier |
| Lunges | upright | hip drop 0.30 / 0.45 / 0.62 **and** one knee clearly lower than the other |
| Jumping jacks | upright, face-on | hands above the shoulders **and** feet apart, both measured from the stance at setup |
| High knees | upright | each knee's rise toward hip height (0.35 / 0.55 / 0.78); counts per knee drive |
| Burpees | upright | shoulders down to the floor (0.42 / 0.48 / 0.70 of standing height) then standing tall |
| Sit-ups | on its side, side-on | torso angle above the floor: up ≥ 45° / 58° / 70°, back down ≤ 36° / 31° / 25° |
| Plank | on its side, side-on | body level, propped on the arms, shoulder–hip–heel angle ≥ 143° / 150° / 157°. **Seconds accumulate across breaks** — dropping pauses the clock, it never resets |

Shared rules: a setup pose held 0.7 s locks in (calibrating size, floor line,
stance); only the two ends of a rep are judged; unreadable frames are skipped,
never punished; 4 s without the body restarts setup and keeps earned reps.

Robustness layers added for all exercises (and now in front of the pushup
features too):

1. **Keypoint stabilizer** — a joint is believed only when two recent
   sightings agree (median of three); a lone hallucinated frame is outvoted,
   and a joint coasts through ≤ 0.2 s of low confidence.
2. **Impossible-jump rejection** — a reading that changes faster than a body
   can move (per-exercise rate) is skipped unless it persists.
3. **Standing-body plausibility** — real footage showed MoveNet reading a
   head-on pushup as a squashed "standing" person (shoulders wider than the
   torso is tall, shins a quarter of the thighs), which counted as squats /
   lunges / burpees. Setup now requires standing proportions.
4. **Walk-away guards** — walking toward or away from the phone changes every
   image height; the feet moving up the picture or the shoulders shrinking
   voids the endpoint.

## Tests

- `Tests/DetectionTests/run.sh [sweep]` — a synthetic person (`PoseSynth`: a
  3-D figure through a pinhole camera, with jitter, dropouts and hallucinated
  joints) performs every exercise. 220 checks: honest reps at every tier
  across random heights / distances / phone heights, heavy-noise runs,
  half-hearted reps, 25 s of doing nothing, 20+ named cheats (air pushups,
  bowing, arms-only jacks, lying flat for a plank, walking away…), plank
  accumulation across breaks, walk-away-and-return, phone handling, hidden
  joints, the coach's tips, and decoding of pre-v5 stored data.
- `Tests/VideoCheck/run.sh <video> <exercise> [tier] [expected]` — the REAL
  model on a video file. `PushupAlarm/Media/onboarding-demo.mp4` (12 real
  pushups) must read 12 for `pushup` at every tier and 0 for every other
  exercise.
- `-simulatePose good|sloppy|idle` (DEBUG) drives the challenge screen with
  the synthetic person — the default in the iOS Simulator, which has no
  camera. See `DebugHooks.swift` for the other launch arguments.

Not verified here: real bodies doing the seven new exercises. The thresholds
come from geometry and the simulation; they need a pass on a device.

## Coach (form feedback)

`FormCoach` gives ONE tip per session and only when a median over the set
says so. Retired: left/right-arm asymmetry (not measurable honestly from a
head-on camera). Tempo is the time spent travelling between 15 % and 85 % of
the rep's own range, so a pause at either end doesn't read as slow or fast.

---

# v5.1 part of the body out of the picture (Nov 2026)

Field report: "my whole body was in frame except my feet, I did jumping
jacks, and nothing counted."

**Root cause.** The pose model never says "not there". A joint that has
left the picture comes back pinned just inside the edge it left by (ankles
1–5% above the bottom edge, straight under the knees), and on a good share
of frames with a score above the trackers' 0.15 gate. Those guesses were
taken as sightings: the floor line jumped between the guess and the knee
estimate so setup never settled, the "feet" never opened in a jumping jack,
never lifted in a high knee, and read as "walked away" in a squat.
Reproduced with the real model on a recording cropped just above the
ankles: 0 squats counted where the uncropped picture counts 9.

**The rule (`Feet`, ExerciseSpecs.swift).** An ankle is in view only if its
knee is, it is clear of the bottom strip where guesses are put, and it is a
real shin (≥ 0.62 of the leg's own length) below the knee. Anything else is
"not in view", never a reason to refuse the pose. The same idea one joint
up: a knee less than half a torso below its hip is the edge of the picture
(`StandingPose.minThigh`).

**What each exercise needs in view.**

| Exercise | Needs | Does without |
|---|---|---|
| Push-ups | both arms | hips, legs |
| Squats, lunges | shoulders, hips, a knee | feet (floor line = one shin below the knee) |
| Jumping jacks | shoulders, hips, a knee, the hands SEEN going up | feet (leg spread read from the knees) |
| High knees | hips, both knees | feet, shoulders (a knee must rise against the other knee) |
| Burpees | shoulders or head, hips when standing | feet |
| Sit-ups | shoulders, hips, a knee | feet, arms |
| Plank | shoulders, hips, knees or feet, an arm | feet |

Knees are the floor for standing moves: a torso alone cannot be told from
someone sitting up in bed. Jumping jacks with no room above the head ask
for it ("Step back: room for your arms") instead of guessing.

**Also fixed on the way** (each found by the new tests):
- stabilizer: three sightings no two of which agree are no sighting (two
  wild guesses in a row used to hold a knee "up" for the two frames a rep
  needs); joints coasting on an old sighting are marked (`PoseFrame.coasting`);
- shoulders-follow share 0.5 → 0.35 (up close the lean toward the lens
  lifts the shoulders in the picture; honest reps sat on the line);
- sit-up: shoulders wider apart than the body is long is not a side view;
- plank: propped-on-arms bar no longer shrinks with a truncated body, and
  one frame back in pose does not cancel a drop.

**Camera.** `ExerciseDetector.widestFrontCamera`: every front camera is
considered (ultra-wide where there is one); widest field of view, then the
tallest (4:3) picture, then resolution; zoom at minimum; Center Stage
switched off so the picture is not cropped or re-framed mid-set. DEBUG
builds log the choice ("📷 camera: …").

**Tests.** DetectionTests §15 (every exercise × tier × cut: feet out, close
up, head out, off to one side; standing/fidgeting under each cut; sitting
up in bed; empty room with edge-pinned guesses), StressTests §11 (hover,
fidget, slow and dropped frames with the feet out). `PoseSynth` pins
cut-off joints the way the model does (`SynthNoise.pinsCutoff`). Simulator:
`-simulateFraming noFeet | close | noHead`.

**Not provable without a device:** which lens/format is chosen, that
Center Stage stays off, and real-body accuracy at the new field of view.

# v4.5 hands on the floor (Oct 2026)

Field report: "air pushups" — hands held up off the floor, arms bending —
counted. The floor-band rule (wrists in the lower half of the frame, y ≤
0.55 normalized) was only checked once, at alignment; after that any
elbow swing with the hands roughly still passed. Now every endpoint frame
(bottom, top, and the forearm-only top) must ALSO satisfy:

- wrists still in the floor band (y ≤ 0.55), and
- wrists below the elbows (`elbowLift > 0`) — hands planted under the
  body, not held up in front of it.

Both already hold on every honest rep with the phone on the floor, so no
threshold was tightened; the checks are simply applied throughout the rep
instead of only at the start. Note the limit of a single head-on camera:
hands hovering a centimetre above the floor in a genuine plank are
geometrically identical to hands on it and cannot be told apart.

---

# v4.4 robustness (Oct 2026)

Field report (another person's phone): both arms plainly in view, the bottom
registered, the top never did; at other distances the arms weren't tracked at
all. Two root causes, both fixed in `PushupDetector.swift`:

1. **Distance.** The whole frame was letterboxed into MoveNet's 256×256
   input, so a user a couple of metres back was a few dozen pixels tall and
   the arm joints fell below the confidence gate. `FrameProcessor` now runs
   Google's reference **person crop**: once both elbows are found, each
   following frame is cropped to a square around the arm joints (2.2× their
   bounding box, never under half the short edge, centre eased 50 % per
   frame) before inference, so the user fills the model input at any
   distance. The crop may overhang the frame (padded black) so cut-off
   shoulders have room to be placed; 8 consecutive misses release it back to
   the full frame.
2. **The top with the phone close.** Pushing back up lifts the shoulders and
   head out of the top of the frame, and a frame without both shoulders was
   unjudgeable. New rule: **the BOTTOM needs the body in view; the TOP needs
   only straight arms.**
   - Shoulders MoveNet places up to 0.45 (normalized) outside the frame are
     accepted at confidence ≥ 0.18 (they're extrapolated — the padded crop
     gives the model room) and used for the elbow angle; the shoulder-travel
     anti-cheat ratios are skipped on such frames (the height is a guess).
   - With no usable shoulders at all, a **forearm-only top** applies while
     waiting for the top: both forearms within 22° of vertical (|outward
     tilt| — elbow straight above its wrist, no flare), elbow-above-wrist
     height ≥ 1.25× its value at the confirmed bottom, hands within the
     drift allowance. The same test is the fallback when the shoulders were
     extrapolated and the guessed angle fails.
   - Wrists: confidence gate 0.3 → 0.22 (hands blend into the floor) and may
     sit 0.04 outside the bottom edge. Elbows keep the strict in-frame rule
     and the 0.3 gate.

Anti-cheat loosened so it can't eat honest reps: hand drift 0.6 → 1.0
shoulder-widths; shoulder travel 0.85×/1.15× → 0.93×/1.05× (perspective near
the phone shrinks the travel to almost nothing), and waived entirely when the
rep's own elbow swing is ≥ 45°. Phone motion: 0.5 rad/s, 0.2 g → 0.9 rad/s,
0.35 g, 0.4 s settle; a brief bump only pauses judging — only a run of
movement ≥ 0.8 s (handling the phone) or a violent spike (> 3 rad/s / 1 g)
voids the half-finished rep.

Debug console (`PUSHUP`) now also prints the active crop, "forearms-only"
frames, the forearm tilt, and — whenever the angle says an endpoint but the
body check refuses it — WHY (hands moved / shoulders travelled too little /
forearm numbers).

---

# v4.3 anti-cheat (Oct 2026)

Field report: holding the phone and shaking it, or just bending the arms
without doing a pushup, could still count reps — the elbow angle was the only
signal, and MoveNet hallucinates bent/straight arms on blurred frames. An
endpoint frame now must ALSO pass:

1. **Phone still** — CoreMotion rotation ≤ 0.5 rad/s and user acceleration
   ≤ 0.2 g (0.5 s settle). Moving the phone mid-count voids the half rep and
   returns to alignment (earned reps kept). Pill shows "Keep the phone still".
2. **Hands planted** — wrist midpoint within 0.6 shoulder-widths of where it
   was at the last top.
3. **Shoulders travel** — shoulder-to-wrist image height ≤ 0.85× the last
   top's at the bottom, and ≥ 1.15× the bottom's back at the top (real
   half-depth reps head-on land around 0.3–0.6×).

Also: MoveNet keypoint confidence gate raised 0.15 → 0.3, and the model now
gets a letterboxed (aspect-correct) square instead of a frame stretched to
1:1, matching Google's reference preprocessing.

---

# Pushup Detection Protocol v4 — silhouette-guided, front-facing

Detection v4 (Aug 2026) replaces both the hand-rolled elbow-angle machine (v2)
and Apple's Create ML repetition counter (v3) with a **position state machine
guided by on-screen silhouettes**. The design constraints:

- Pushups are detected **exclusively facing the camera** — the phone is propped
  in front of the user, head-on. No multi-orientation support.
- A **dotted silhouette** of the TOP position (plank, arms extended) is shown.
  The user must fit their body into it; holding it for 0.6 s arms the counter.
  There is no GO button and no instruction text at the bottom of the screen —
  the silhouette is the instruction.
- A second silhouette denotes the BOTTOM position. The user must **start at
  the top, drop to the bottom, and return to the top** for exactly one rep to
  count. The moment a position is reached, the silhouette immediately morphs
  into the next position to reach (top → bottom → top → …).
- The silhouette positions and every threshold are **identical across all
  difficulty levels** (difficulty only changes rep counts elsewhere in the app).

## The position metric (v4.1: elbow angle)

Position is judged by the mean **elbow angle** (shoulder–elbow–wrist,
averaged over both arms, computed in pixel space so the frame's aspect ratio
doesn't distort it). Head-on, elbow flare at the bottom of a pushup is highly
visible, and the angle is scale-invariant to distance from the phone.

- TOP = angle ≥ 140° — "relatively straight"; deliberately lenient (a true
  lockout is ~170–180°).
- BOTTOM = angle ≤ 118° — ~70% of the way from a straight arm (180°) to a
  true 90° pushup bottom; deliberately lenient.

The wide hysteresis gap plus strictly sequential top → bottom → top
transitions means jitter, holding a position, or partial bounces can never
count. (v4.0 used a shoulder-to-wrist-height / shoulder-width ratio; field
testing showed the bottom boundary was unreliable, so v4.1 replaced it with
the elbow angle.)

**Elbows must be in view for the entire rep.** Both arms' full chains
(shoulder + elbow + wrist) must be tracked continuously from the starting top
position, down to the bottom, and back up; the UI shows an always-visible
green/red "elbows in view" indicator. A dropout longer than 0.5 s mid-count
voids the current cycle and returns to the alignment step (earned reps are
kept). The camera is opened at the front camera's **widest field of view**
(widest format + minimum zoom) so keeping both elbows in frame is easy.

Alignment additionally requires the shoulder midpoint horizontally centered
(0.28–0.72) and the wrists in the lower half of the frame — i.e. the body is
actually inside the silhouette, hands planted low.

## Robustness layers (all deterministic, real-time)

1. **Per-joint confidence gating** — joints below 0.2 are discarded; a frame
   without both shoulders and at least one wrist is never judged.
2. **5-frame median prefilter + EMA (α = 0.5)** — 1–2 frame pose
   hallucinations are removed outright before they reach the state machine.
3. **Debounced boundaries** — a position must hold for 3 consecutive frames.
4. **Minimum phase duration (0.30 s)** — an instantaneous top→bottom→top is
   always noise, never a pushup.
5. **Body-lost handling** — if the pose disappears for > 1.5 s mid-count, the
   detector returns to the alignment step; earned reps are kept, the
   half-finished rep is not.

Because reps only exist as full excursions between two positions the user must
visibly occupy — starting from an explicitly held alignment — walking into
frame, jumping, arm-waving, and camera shake have no path to the counter.

---

The v2 document below is kept for history (its evidence base still informs the
thresholds above); v3 was Apple's `HumanBodyActionCounter` pipeline, removed
because a generic periodicity counter can't enforce start/end positions.

# Pushup Detection Protocol v2 — design & evidence

Rebuilt from scratch (Aug 2026). Every rule below is tied to a published source
or a physical property of the exercise. Philosophy: **lenient by default** —
a check only rejects a rep when the evidence for rejection is confident;
missing/uncertain data always resolves in the user's favor.

## Why elbow angle is the core signal

The elbow angle (shoulder–elbow–wrist) is an *interior joint angle*: it is
invariant to rotation, translation, and scale of the image. The same physical
pushup produces the same angle trace whether the phone is upright, sideways,
or the user is seen head-on or from the side. This is why essentially every
published pose-based pushup counter uses it:

- Community/production implementations converge on a hysteresis state machine
  over the elbow angle: up ≥ 150–160°, down ≤ 70–90°, rep counted only on a
  full sequential up→down→up transition
  ([khelverse/live-train](https://huggingface.co/spaces/khelverse/live-train/blob/main/exercises/push_up.py):
  up 150° / down 70° + 1 s debounce;
  [Labellerr](https://www.labellerr.com/blog/ai-powered-pushup-counter-form-corrector/):
  up 160° / down 90°, strict FSM, alignment "state lock").
- Biomechanics (University of Michigan kinematics study,
  [close/far-hand pushup analysis](https://public.websites.umich.edu/~mvs330/w97/pushup/results2.html)):
  elbow at the top ≈ 175–183°; at the bottom ≈ **80° (close hands) to 109°
  (wide hands)**; range of motion 74–95°.
- The standardized cadence pushup test
  ([Topend Sports](https://www.topendsports.com/testing/tests/pushup.htm)):
  bottom = 90° elbow, top = full extension, cadence 3 s/rep.

**Consequence for leniency:** a fixed "must reach 90°" bottom rejects
legitimate wide-hand pushups (bottom ≈ 109°). And all of these numbers are
angles in the plane of the arm — the camera sees a *projection*, which reads
shallower the further the view is from a perfect side-on angle. The protocol
therefore accepts each boundary two ways, whichever comes first:

- **Absolute**: lockout ≥ 135/145/155° and bottom ≤ 120/115/100° for
  Beginner/Standard/Advanced — deliberately below the biomechanical planes to
  absorb projection loss. The trace must additionally have *moved* at least
  half a swing (≥ 14/17.5/22.5°) away from its own peak/trough: merely
  sitting past a threshold is not a descent or an ascent (see v2.1 below).
- **Relative**: a swing of ≥ 28/35/45° away from the trace's own observed
  peak and back. Real full-plane ROM is 74–95°, so even a heavily
  foreshortened front view produces swings above these bars while tiny
  bounces don't. This path is what makes front-facing pushups count.

The two arms are tracked as separate high/low traces and never averaged — a
badly-tracked far arm (side views) or one noisy arm (front views) must not
drag the signal away from the thresholds.

**v2.1 fix — each trace runs its own complete state machine.** v2 mixed the
traces at the rep boundaries: the "top" test compared the straighter arm
(`elbowHigh`) against a trough recorded from the more-bent arm (`elbowLow`),
so whenever both arms were visible, the *spread between the arms* read as
movement. A rep could then complete the instant the bottom was reached (one
arm still projecting as straight), immediately re-arm, and complete again on
the ascent — one physical pushup counted twice, once going down and once
coming up (intermittently: the 0.5 s interval check masked it on fast reps).
v2.1 instead runs an independent hysteresis machine per trace — top → bottom →
top judged entirely against that trace's own peak/trough — plus the half-swing
movement guard on the absolute thresholds, which stops a trace that is pinned
past a threshold (phantom straight/bent arm, or a mid-ascent re-arm) from
faking a boundary it never traveled to. The first trace to complete a full
cycle wins the rep and both machines re-seed at the current angles, so the
same pushup can never fire twice. Verified in simulation against side/front
views, phantom-arm and inter-arm-spread traces, slow (4 s) and fast (0.8 s)
cadence, bottom pauses, partial bounces, and top-hold jitter: exactly one
count per physical rep in every case, at all three difficulties.

## Why the multi-orientation search stays

Apple engineers confirm `VNDetectHumanBodyPoseRequest` handles horizontal
poses (pushups, situps) "typically good", while non-upright/rotated bodies can
degrade and upside-down is hardest
([Apple Developer Forums #650496](https://developer.apple.com/forums/thread/650496)).
The detector therefore runs the pose request at all four image rotations,
scores each by summed joint confidence, and sticks with the best — so the
body is analyzed "upright" no matter how the phone is propped or how the user
is oriented. This is what makes detection work from **all orientations**.

## The state machine

```
(per arm trace, v2.1)
TOP (trace at its peak)                  ← lockout must be seen once to arm
        │  trace falls ≤ down-threshold having dropped ≥ ½ swing
        │  (or drops a full swing from its own peak)
        ▼
DOWN (bottom reached on THIS trace)
        │  trace rises ≥ up-threshold having risen ≥ ½ swing off its trough
        │  (or rises a full swing off its own trough)
        ▼
REP CANDIDATE → validated → count → both traces re-seeded
```

Hysteresis (the wide gap between the two thresholds) plus strictly sequential
transitions means jitter, holding a position, or partial bounces can never
count — the mechanism every surveyed implementation relies on
([Medium/Wadood](https://medium.com/@abdulwadood.4.8.5.d/pushup-counter-using-opencv-and-mediapipe-841f4a231d04),
Labellerr, khelverse).

**v2.2 — glitch hardening.** Real-world testing showed both phantom counts
and missed reps with a common root cause: 1–2 frame pose hallucinations. A
spiked joint reading produced an apparent full swing, completing a cycle at
the wrong moment (a phantom count); the genuine completion then landed inside
the 0.5 s refractory window and was rejected (a missed rep). Three layers now
stand between a glitch and the counter, all deterministic and real-time:

1. **9-frame median prefilter** per trace, applied *before* the EMA — a
   spike of up to ~4 frames is removed outright rather than blended in
   (EMA α = 0.6 lets 60 % of a spike through; a median passes none of it).
   Cost: ≈ 130 ms of latency, well under a rep's timescale. Simulated
   end-to-end: 0.6 s sprint reps, 43° foreshortened front-view reps, and
   bottom pauses all still count once each at every difficulty; 4-frame
   square glitches and σ = 14° per-frame jitter produce zero counts.
   (A *sustained* ≥ 200 ms confident hallucination of a full swing remains
   indistinguishable from a real fast partial rep by shape alone — that
   residual is bounded by the 0.5 s refractory and the hands-planted check.)
2. **Debounced transitions** — a boundary condition must hold for 2
   consecutive frames before a machine changes state.
3. **Minimum bottom dwell (0.25 s)** — a cycle cannot complete sooner than
   0.25 s after its descent was recognized. Even sprint reps spend ~0.4 s
   between mid-descent and lockout; an instantaneous rep is always noise.

**v2.3 — locomotion rejection + explicit arming.** Field test: filming
yourself *jumping* counted reps. Two blind spots made that possible: the
posture lock only rejects FOLDED bodies, and a standing body is as "straight"
as a plank; and jumping pumps the arms through full elbow swings while the
0.9×-body-scale hands-planted bound was loose enough to absorb whole-body
bouncing. Fixes: (1) the hands-planted bound is now 0.5× body scale (real
planted wrists move ≈ 0.05–0.2 with camera shake); (2) a new **body-planted
check** — the hip centroid may not travel more than 0.45× body scale within a
rep. A pushup pivots on the toes (hip travel ≈ 0.15–0.25); jumping, walking,
and squatting translate the hips wholesale. Like every check, it is skipped
when the hips aren't confidently tracked — missing data never rejects. And
(3) counting is now armed by an explicit **GO** button in the challenge UI,
so nothing seen while walking into frame or getting into position can count.

## Anti-fake checks (and why each is fair)

1. **Minimum rep interval, 0.5 s.** The standardized test cadence is 3 s/rep;
   even very fast athletic pushups stay well above 0.5 s. Oscillations faster
   than this are camera shake or arm-waving. (khelverse uses a stricter 1 s
   debounce; we choose 0.5 s to stay lenient.)
2. **Hands planted.** By definition a pushup is performed with hands fixed on
   the floor, so with a stationary propped phone the wrist should stay ~still
   in the frame while the shoulder/torso moves. Waving an arm or doing curls
   sweeps the wrist across the frame. We reject a rep only when the wrist
   travels more than 0.5× body scale during the rep (v2.3: tightened from
   0.9, which was loose enough to let whole-body bouncing through), and the
   check is **skipped entirely** when wrists aren't confidently tracked.
   The body scale is the max of torso length, shoulder width, and upper-arm
   length: torso length alone collapses under foreshortening in front views,
   which made normal hand positions look like huge movements and caused
   false "keep your hands planted" rejections.
3. **Posture lock (only when confident AND sustained).** Following
   Labellerr's alignment "state lock": only when the shoulder–hip–knee angle
   passes a stricter confidence bar (0.35), reads clearly folded (< 105° —
   sitting/piked, not a sagging plank), and stays that way for a sustained
   run of frames is the rep disqualified. Head-on views where hips/knees
   aren't reliably visible skip this check — never punish missing data, and
   never let one glitched hip estimate cost a real rep.
4. **Per-joint confidence gating + EMA smoothing.** Arm joints below
   confidence 0.2 are discarded; angles are exponentially smoothed (α = 0.6 —
   responsive enough that the trough of a fast rep isn't clipped away, which
   was a cause of missed reps).

## What was deliberately NOT added

- No shoulder-travel requirement — it fails head-on orientations (motion is
  toward the camera, not in-plane), violating the all-orientations goal.
- No left/right symmetry requirement — in a side view the far arm is occluded
  and unreliable; requiring both arms would reject real pushups. The arms are
  kept as separate high/low traces (never averaged, never compared against
  each other); a full rep cycle on either one is enough.

## Sources

- https://developer.apple.com/forums/thread/650496 — Apple on horizontal-pose support
- https://public.websites.umich.edu/~mvs330/w97/pushup/results2.html — elbow ROM biomechanics
- https://www.topendsports.com/testing/tests/pushup.htm — standardized test: 90°, full extension, 3 s cadence
- https://www.labellerr.com/blog/ai-powered-pushup-counter-form-corrector/ — FSM 160/90 + alignment state lock
- https://huggingface.co/spaces/khelverse/live-train/blob/main/exercises/push_up.py — FSM 150/70 + debounce
- https://medium.com/@abdulwadood.4.8.5.d/pushup-counter-using-opencv-and-mediapipe-841f4a231d04 — sequential state machine prevents false positives
