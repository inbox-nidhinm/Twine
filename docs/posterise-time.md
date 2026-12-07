# Posterise Time: the plan

Not built. Written on 7 December 2026 after the user asked whether Twine could do a posterised time effect (After Effects' Posterize Time) on chosen layers rather than on the whole video. The answer is yes, and it fits Twine's way of working out a frame with little new code. This file is the plan to build from; the open questions at the end are the user's to answer first.

## What it is

A posterised layer moves at a lower frame rate than the rest of the scene: it holds each pose, then jumps to the next, like stop motion or hand-drawn animation on twos. Layers without it stay smooth.

## How it works

`evaluate(project, at:)` (`MotionEvaluation/Evaluate.swift`) walks the layers and asks each what it looks like at `time`. A posterised layer is asked about an earlier moment instead: the start of the step `time` falls in. At 12 fps, any time from 1.000 s up to 1.083 s is read as 1.000 s.

```
stepped = floor(time × rate) / rate
```

Worked out from frame numbers and exact fractions, as `ExportTiming` does, not from doubles, so a time exactly on a step never falls into the one before.

The walk carries a clock down the tree: `walk(_:parent:soloedAbove:space:)` gains the time its layers are read at. A posterised layer rounds the clock it was given and hands the rounded one to its children. So:

- **Actions** step: `tracks.state(of:at:)` is asked at the stepped time.
- **Video** steps, as its frame comes from the same state (`ActionTracks.sourceTime`). This is the stop-motion look on footage.
- **Text presets, Counter, templates and 3D cameras** step: they read `tracks.textAnimation(of:at:)` and the state's template phase and camera, all at the stepped time.
- **A group or frame** posterises everything inside it. A posterised child of a smoothly moving parent steps against its parent, as in After Effects.
- **Nested**: a posterised layer inside a posterised group rounds the already rounded clock, so the coarser rate wins.
- **Sound** is untouched. Audio is mixed apart from the scene (`AudioClips`, `AudioComposition`) and must never stutter.

Places that read `time` outside the per-layer state, and must be given the layer's stepped clock:

- **Masks**: they are resolved after the walk from `maskPlaces` at the scene's `time`. Each place must carry the clock it was met with.
- **Template videos**: `TemplateCards.videoTime(time, length:)` in the walk reads the scene's time directly.
- **Motion blur**: `motion(of:...)` samples across the shutter around `time`. See the open questions.

## What comes for free

- **Export, stills, thumbnails** build every frame through `evaluate`, so they step too.
- **Lottie** records every frame from `evaluate` and keeps a value until it changes, writing hold keyframes, so a stepped layer comes out stepped. Check the file plays stepped in a Lottie player.
- **Speed**: on held frames the resolved layer is unchanged, so `CoreAnimationRenderer`'s `Node` skips it. Pictures and video always refresh today; a held video frame should be found in `MediaLibrary`'s readers without decoding again. Measure playback with a posterised video before and after.
- **Design mode** (`evaluateDesign`) has no time and is unaffected.

## Where it lives

An effect, `EffectKind.posteriseTime(PosteriseTime)`, in the Effects list next to Blur, Glass and Charcoal Hatching:

- any layer, groups and frames included;
- the eye switch turns it on and off; a switched-off one is ignored;
- it copies with Copy and Paste Style;
- one setting: the rate (see the open questions);
- the layer inspector's effects section shows it with its own small controls, as `HatchingControls.swift` does for hatching.

The effect does not draw anything, so the renderer ignores it; only evaluation reads it. Every `switch` over `EffectKind` needs a case: `Layer.swift` (the type and its coding), `ResolvedScene.swift`, `Evaluate.swift`, `ActionTracks.swift`, `DocumentColors.swift`, `MotionAgent/ProjectOutline.swift`, `LayerInspector.swift`. The AI tools (`AgentCatalog`, `describe`) should list it. The Figma plugin and SVG import have nothing to bring in.

Later, if wanted: a **Posterise action** to step a layer only for part of the timeline (choppy for the intro, smooth after), and to change the rate over time. Actions are the Twine way to make anything change over time, so this would sit beside the effect rather than replace it.

## Open questions for the user

1. **How the rate is picked.** Projects are 60 fps by default. A rate that divides the project's evenly (30, 20, 15, 12, 10, 6 at 60 fps) steps at a steady beat; one that does not (24 at 60 fps, 12 at 25 fps) holds poses for uneven counts of frames (2, 3, 2, 3), which reads as judder. Options: frames per second, offering the even ones; or animators' counting, "on twos", "on threes" (each pose held that many project frames), which is always even.
2. **When the steps fall.** Counted from 0 s, so every layer at the same rate steps on the same beat (recommended), or from each layer's own first action.
3. **Motion blur.** Off on posterised layers, since each held pose is still (recommended), or blurred across each jump, a look of its own.
4. **The name.** "Posterize Time" as After Effects calls it, "Posterise Time", or something plainer such as "Stepped" or "Frame Rate".

## Tests to write

- Unit, in `MotionEvaluationTests`: a moving layer at 12 fps in a 60 fps project holds the same value for frames 0 to 4 and changes at 5; its unposterised sibling changes every frame; a child of a posterised group steps; a posterised mask steps; a switched-off effect changes nothing; a time exactly on a step is that step.
- Export: a still at a time inside a step equals the still at the step's start.
- In the app (`Tools/SelfTest`): playback of a posterised video layer stays at 60 fps.
- File format: the effect saves and opens again, and an older Twine opening a file with it does not lose the layer (check how an unknown effect kind is read).
