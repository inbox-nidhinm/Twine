# 3D objects: scope

29 December 2026. All three milestones are done (Perspective is called Depth in the app, and Turn In is Turn, with an In and an Out); how it works is in `decisions/objects.md`. The plan as it was agreed: The user's request: import 3D objects, animate them (rotate, scale and the rest), and use one as a mask whose picture or video stays still while the object turns.

## What you would do in Twine

1. Drop `eiffel-minimal.glb` on the canvas. It arrives as a layer, standing up, front on, sized to fit.
2. Drop in a photo or a video, select both, and choose Use as Mask. The photo now shows only inside the tower.
3. Give the tower a Rotate 3D action, say 90 degrees on Y. The tower turns; the photo does not move.
4. Export as usual.

## What the test showed

A small program outside Twine drew the user's Eiffel file as a mask over a still picture (`3d-objects-test.png`: the top row is the plain mask, the bottom row has the object's shading laid over the picture).

- The file is the right one. Seen with a flat camera and turned 45 degrees, its outline covers 98.2% of the same area as the tower on the Paris slide. With perspective the best was 95.7%.
- Drawing is cheap: a typical 4K mask took 0.7 ms on this Mac, and most took under 3 ms. A frame at 60 fps has 16.7 ms. This file is light (1,538 triangles); a heavy model will cost more.
- The Mac reads USDZ, OBJ and STL by itself. It does not read GLB, so Twine needs a small reader of its own. The test's reader opened this GLB without any outside code.
- A plain mask turning looks like a flat shape changing its outline. The shading is what makes it read as an object turning.

Not tested: any of this inside Twine's own canvas and export.

## What Twine already has

- **The still picture.** A mask in Twine is a layer of its own, so moving it never moves what it masks. Once an object can be a mask, this part works. Moving the whole Mask group still moves both, and the picture can have actions of its own.
- **Move, Scale, Opacity, Hide/Show, Z-Index, Posterize Time** work on any layer that draws.
- **Tilt is not enough.** It turns a layer as a flat card, which vanishes edge on. An object has to be drawn again at every angle.
- **Drawing with the graphics chip into a picture that a layer shows** is how Charcoal Hatching works, on the canvas and in exports. Objects would follow it.

## What gets built

### The layer
- A new kind of layer, 3D object. Its file is kept inside the project, as pictures are.
- GLB and USDZ first; OBJ and STL come nearly free with USDZ. No FBX: export GLB from Blender instead.
- Its box is the object's front view. Resizing keeps proportions. An object turned on the diagonal is wider than its box (the tower by about 40%) and is drawn whole, never cut off.
- Design settings: Rotation X, Y and Z, and Perspective, from flat to strong. Flat is the default, as it matches the slides.

### The Rotate 3D action
- One action with X, Y and Z, To or By, taking more than a full turn. It replaces Rotate and Tilt in the list for objects, so there is one way to turn them.
- Y always spins the object about its own upright, X tips it towards you, Z leans it. A leaning tower therefore spins on its own axis and does not wobble.

### As a mask
- Use as Mask takes an object. If the selection holds one object, it becomes the mask whichever layer is at the back; today the back layer always does, so a photo behind the tower would become the mask.
- It masks whatever a mask can today: pictures, videos, text, frames, several layers at once.
- Shading, 0 to 100%: lays the object's light and dark over what it masks. At 0 it is the plain outline, as on the slides.

### Seen as itself
- The file's own colours and pictures, one light whose direction can be set, and a colour to override the file's.
- No cast shadows, reflections, glass or studio lighting. That is Braid's job.

## Milestones, each with a gate

| | What | You judge it by |
|---|---|---|
| 1 | Import GLB and USDZ, the layer, Rotate 3D, Use as Mask, export | The Paris slide, turning over a still photo and over a video |
| 2 | Shading on a mask, the file's colours and pictures, the light, Perspective | The tower as an object, and as a shaded mask |
| 3 | Motion blur, two or three presets (Spin, Swing, Turn In), objects in 3D frames, the AI tools | A finished clip made only from presets |

Milestone 1 is everything in the request. 2 is what makes it look good. 3 can wait.

## Left out

- Editing the object, or moving its parts separately.
- Shape keys and bones stored inside the file. Parts that move are played since 30 December 2026 (`docs/decisions/objects.md`).
- Wrapping the picture round the object, so it turns with it.
- Two objects passing through each other: one is always in front.
- Lottie export of objects; it would list them as left out, as it does video.

## Risks

- **Heavy models.** Files from the web can hold millions of triangles. Twine would refuse past a limit with a plain notice; the limit is 2 million, which draws in under 4 ms at 4K.
- **Compressed GLBs.** Some web models use Draco compression, which needs outside code. Twine would say it cannot open them.
- **Older Twine.** The file format goes from 16 to 17, so an older Twine cannot open a project with an object in it. Thread shares Twine's drawing code and needs updating to show one.

## For whoever builds it

- Start from `origin/main` in a new worktree: the main folder is 49 commits behind, with uncommitted work in it that Braid builds against.
- Model: `LayerContent.model`, `MediaKind.model`, `ActionSpec.rotate3D` on its own channel, format 17. `Layer.canMask`, `Masking.useAsMask`, `ActionFactory.kinds` and `FileSafety` need the new kind.
- Turn order: Y, then X, then Z, all inside the layer's own transform, so presets that use Tilt still work outside it.
- Drawing: a Metal pass beside `HatchingPass`, 4x smoothing, into `IOSurface`s, at the pixels the layer covers. `MaskNode` draws its source through `Node`, so an object drawn there masks too. The picture is redrawn only when the pose, size or zoom changes.
- Motion blur cannot use `MotionCopies` for a turn, which repeats one flat picture: draw the poses and average them in the pass.
- Reading: `ModelIO` for USDZ, OBJ and STL; our own GLB reader, with every count and offset checked, since files come from anywhere.
- Measure as `CLAUDE.md` says, before and after.

## Open questions

1. Should a new mask start with Shading at 0 (the slides) or at about 40% (reads as 3D)? Suggested: 0.
2. Do the other cities turn too? Each needs a 3D file of its own; only the Eiffel Tower has one so far. A flat outline can mask today but cannot turn in depth.
