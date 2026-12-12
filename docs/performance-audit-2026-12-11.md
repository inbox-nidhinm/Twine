# Performance audit of Twine, 11 December 2026

A look at why heavy projects feel slow, at commit 2be1f30 (v0.3.53). Four of the heaviest real projects were timed and profiled in a separate test copy of the app (a release build made from a private checkout, working on copies of the projects, never the originals), the package benchmarks were run, and three reviewers each read one area of the code for slow spots. Their main claims were then checked against the code or against a measurement. Nothing in the repo was changed except this file.

The Mac: MacBook Air, M4, 24 GB, the built-in display, with the test copy's window (1440 by 920 points) in the background.

How sure each finding is:

- **Measured**: timed or profiled in the test copy, on a real project.
- **Confirmed in code**: read twice, and it fits what was measured.
- **Read only**: a reviewer read the code path; nobody timed it. Line numbers in those are the reviewer's.

A frame at 60 frames a second has 16.7 ms. Anything under that feels instant, 30 to 50 ms feels soft, and 150 ms or more is a visible stall.

## The short version

1. **The code has not got slower.** Every benchmark matches the numbers recorded in CLAUDE.md (evaluate 1.0 ms, the large scene cached 1.6 ms, layer tree update 1.7 ms, bulk edits 5 to 8 ms).
2. **Steady work is inside a frame.** Dragging, nudging, hovering, scrolling and playing are all 1 to 15 ms a step in the real projects. The graphics card is at about 30% during playback.
3. **What you feel are stalls, and they come from a handful of causes:**
   - an export with motion blur is eleven times slower than without (8 minutes 20 seconds against 46 seconds for Revamp 08);
   - every edit is followed a second later by a save that freezes the app for 150 to 260 ms;
   - pictures are read at full size on the main thread the first time they show, which stalls playback and scrubbing for up to 400 ms and takes memory past 1 GB;
   - a Show or Hide action throws away or builds every layer under it, and switching to Design builds everything at once (half a second);
   - every selection rebuilds the panels (25 to 45 ms, 200 ms for several hundred layers);
   - zooming in on a path-heavy project redraws every shape on each step (22 ms).

## The projects

| Project | Layers | What makes it heavy |
|---|---|---|
| App Revamp / Revamp 08 | 2,559, nested 14 deep | 316 texts, 132 picture fills (one 7680 by 4320), 219 clipping frames nested 10 deep, 106 faded groups, 412 actions, 70 of them with motion blur, 105 MB of media, a 22 MB document |
| Agents / Live Translation 2 | 1,299, nested 24 deep | an SVG or Figma import: 843 free paths with 25,668 points, 54 masks, a 60 MB document |
| Feature Video | 175 | 75 picture fills up to 3840 by 2160, 12 Charcoal Hatching effects, 403 actions |
| Add Vendor Flow Polish | 682 | 238 texts, 116 clipping frames, a video |

## What was measured

Times are for one step, in milliseconds, unless said otherwise.

| | Revamp 08 | Live Translation 2 | Feature Video | Add Vendor |
|---|---|---|---|---|
| Opening | 250 to 270 | 620 to 830 | 250 | 220 |
| Playback, frames a second | 55 to 59 | 59.8 | 54 to 59.5 | 58.6 to 59.5 |
| Longest stall while playing, first time through | 340 to 410 | none | 56 to 80 | 43 to 62 |
| Longest stall while playing, later | 74 to 105 | none | 60 | 60 |
| Scrubbing, average (longest) | 4 to 10 (205 to 287) | 2 to 3 (22) | 2 to 10 (77) | 4 to 10 (54) |
| Selecting one layer | 25 to 41 | 29 | 14 to 18, 46 in Design | 24 to 27 |
| Deselecting | 21 to 26 | 20 | 15 to 20 | 16 to 18 |
| Selecting 300 layers at once | 140 to 200 | | | |
| Nudging a layer (one edit) | 13 to 17 | 13 | | |
| Dragging on the canvas | 11 to 13 | 9 | 9 | 14 |
| Dragging a timeline bar | 14 | | | |
| Save, the app frozen | 147 to 206 | 198 to 264 | | |
| Switching to Design | 528 first, 104 after | | | |
| Canvas zoom step, above 100% | 13 | 22 | 2 | 3 |
| Hovering over the canvas | 0.9 | 0.9 | | |
| Memory just opened | 114 MB | 186 MB | 538 MB | 136 MB |
| Memory after playing through | 720 MB to 1.8 GB | 290 MB | 906 MB | 280 MB |
| Export, 1080p movie | 498 s with motion blur, 46 s with it removed | | | |

All four open in tabs at once: 723 MB after opening, 1.46 GB after playing and editing in one of them. Switching tabs took 8 to 19 ms.

## A. Stalls you can feel

**A1. An export with motion blur draws the whole scene sixteen times for each blurred frame.** Measured.
Partly fixed on 11 December 2026 (v0.3.58): only the first of a frame's sixteen moments is drawn whole, and each after it only where the scene changed. Drawing every frame at 1080p, Revamp 08 went from 291 s to 154 and ADAP v3 from 150 s to 61 (v0.3.56 had already spared frames where nothing moves half a pixel: Revamp 08 has 969 blurred frames of 2,098 since). The pictures are the same to within a few levels in a handful of pixels. What is left: where a whole app screen slides with blur on, everything in its box is still drawn sixteen times (13 ms a moment), and a scene with glass, a background blur, hatching or a progressive blur is drawn whole each time as before. Fewer moments when little moves was tried and taken out: it showed in the hard edges of layers. See `docs/decisions/actions.md`, Motion blur. What follows is the finding as it was.
Revamp 08 (35 seconds, 2,098 frames) took 498 seconds to export. The same project with the motion blur switched off on its 70 actions took 46 seconds. The profile shows the export thread inside Core Animation's renderer almost all the time. For exact colours an export does not use the canvas's cheap blur; it draws the full scene at 16 moments across the shutter and averages them. That is by design (docs/decisions/actions.md, Motion blur), but it draws all 2,559 layers 16 times even when one small layer is blurring, and even when that layer moves less than a pixel.
Where: Packages/MotionKit/Sources/MotionRendering/OffscreenRenderer.swift:106-130.
Ideas: fewer moments when the blurred layers move only a little in that frame (a layer moving 3 pixels needs 3 moments, not 16); one moment when nothing blurred moves more than a pixel; draw everything behind and in front of the blurred layers once and only the blurred layers at each moment, where the stacking allows it.

**A2. Every edit is followed a second later by a freeze while the project saves.** Measured.
Fixed on 11 December 2026 (v0.3.54): a save is written on a background thread from a copy of the project, and files are written on one line. Measured after: the main thread is held 8 ms in Revamp 08 and 10 ms in Live Translation 2, playback with a save in the middle of it has no stall of its own, and the two files are 2.4 and 4.6 MB. Closing a tab, closing the window and quitting wait for the save; each was checked by reading the file back. What follows is the finding as it was.
The save runs on the main thread, one second after the last change: 147 to 206 ms for Revamp 08, 198 to 264 ms for Live Translation 2. If you are dragging again or playing by then, it lands in the middle of that. About half is turning the project into text (73 ms and 125 ms, measured apart), the rest is writing the file and the package around it.
The file is also far bigger than it needs to be: it is written indented, and in deeply nested projects the indentation is most of it. Live Translation 2 is 60 MB on disk for 4.5 MB of content, Revamp 08 is 22 MB for 2.4 MB. Writing it compact only makes the encoding about 10% faster, so the real fix is where the work happens, not the format.
Where: Twine/Document/ProjectDocument.swift:37-38, 82-86 and 238-263; Packages/MotionKit/Sources/MotionModel/FileFormat.swift:57-62.
Ideas: take a snapshot of the project (free, it is a value) and encode and write it off the main thread; never start a save while a drag is open or the project is playing; write compact, which cuts every file by ten times or more and speeds up opening too.

**A3. Pictures are read at full size, on the main thread, the first time they show.** Measured, and confirmed in code.
Fixed on 11 December 2026 (v0.3.55): the canvas's pictures are read on a background thread, all of a project's as it opens, and handed to the screen in a form it shows without drawing a copy of its own (that copy, also on the main thread, turned out to be half the stall). The list of installed fonts, which the first text in a font of its own waited 84 ms for in the middle of playback, is read in the background at launch too. Measured after, the same day and steps: Revamp 08's first playback has no wait over 75 ms, where it had 391 ms (and ran at 51 frames a second, now 59); its second playback is as before. The 75 ms that are left are A4 and the first press of Play (A7). Pictures were not shrunk: nearly all are already just twice their layer's size, which a Retina screen needs, and the largest is zoomed into by Scale actions. What follows is the finding as it was.
The canvas asks for a picture while drawing, and the picture is decoded there and then: the profile of Revamp 08's first playback shows PNG decoding inside the frame, which is the 340 to 410 ms stalls. Nothing is shrunk to the size it is shown at, so the 7680 by 4320 picture is 133 MB decoded however small it appears, and a picture not tagged sRGB is copied whole once more. Memory in Revamp 08 went from 114 MB to between 720 MB and 1.8 GB after playing through (about 1 GB of that was buffers already let go that the system had not yet taken back).
Where: Packages/MotionKit/Sources/MotionRendering/Media.swift:46-51 and 120-150.
Ideas: decode on a background thread when the project opens (the layer shows grey until its picture arrives); keep the canvas's copy no bigger than the composition can show at the highest zoom, with the full picture only for an export that needs it.

**A4. Show and Hide actions rebuild everything under them, and Design builds everything at once.** Confirmed in code; the stalls measured.
Fixed for the most part on 11 December 2026 (v0.3.60), and the finding below put right: profiled, the rebuilding was the smaller part of each wait (10 ms for 627 layers). Most of it was Core Animation copying every text's picture, colours worked out again, as the frame went to the screen, and the same thing, not a Show, was the 74 ms at 13.3 s (a Scale passing a step where every text under it is drawn finer). The canvas now keeps a hidden layer's drawing aside for its Show and makes texts' pictures as surfaces, which are not copied. Revamp 08's longest waits on later plays: 38 to 43 ms (76 before), its Shows 30 to 35 ms or less (42 to 54), a first switch to Design 149 ms (419). The first play still pays at each Show. See `docs/decisions/canvas.md`. What follows is the finding as it was.
A layer hidden by an action is left out of the scene, and the renderer throws away the drawing layers of anything not in the scene. So at each Show, every layer inside the shown frame is built again in one frame (shapes, paths, text pictures), and at each Hide it is all thrown away. Revamp 08 has 62 such actions, and still stalls 74 to 105 ms on later plays, when its pictures are already read. Switching to Design, which shows every layer at once, took 528 ms the first time and 104 ms each time after.
Where: Packages/MotionKit/Sources/MotionEvaluation/Evaluate.swift:317; Packages/MotionKit/Sources/MotionRendering/CoreAnimationRenderer.swift:510-531.
Idea: keep the drawing layers of a layer hidden by an action (taken off the tree, not destroyed), so showing it again is putting it back.

**A5. Selecting anything rebuilds the panels.** Measured. Fixed for many layers at once, 12 December 2026 (v0.3.77); a single selection is as it was.
After, in Revamp 08 on the new design's panels: selecting 300 layers at once 29 ms (124 before), Select All 30 ms (97), and in Live Translation 2 16 ms (37) and 19 ms (28). What it was: the Animate inspector made a row for every action of every selected layer, hundreds at once (now made as they come into sight), and worked out what the layers share by walking the whole project once or twice for each of them (now once for all). The layers panel no longer reads the selection itself, so it is not worked out again at each one (its rows, masks and animated marks, each a walk of the project): a small view of its own watches the selection and tells only the rows that change, and a row is brought into view by its place in the list, not by asking the list to find it.
A single selection still takes 17 to 40 ms and a deselect 14 to 20: with the layers panel hidden it is 8 to 9 ms, and with both panels hidden 1. What is left is the layers panel making rows as the list jumps to a layer far away (about 25 rows, most of 20 ms): each row is dear to make, its drop target, right-click catcher, click, hover and accessibility together being some 60% of it, none of them much alone. One drop target and one right-click catcher for the whole list (rows are all one height), or an AppKit list, would take that; not done, as dragging rows cannot be tested without the real mouse. The inspector's ideas below were not needed for these numbers and are still there to try.
As first written:
Selecting one layer takes 25 to 45 ms in the big projects and deselecting 15 to 26 ms. The profile shows the app busy for 81% of that time, nearly all of it SwiftUI laying out the inspector and the layers panel again; about a tenth is the layers panel scrolling to the selected row through thousands of rows. Selecting 300 layers at once took 140 to 200 ms.
Where: Twine/Editor/LayersPanel.swift:92-97 (reveal), Twine/Editor/InspectorPanel.swift:46-57, Twine/Editor/LayerInspector.swift:25-88.
Ideas (from the reviewer, read only): keep the inspector's fields alive between selections of the same kind of layer, where it is now rebuilt for each layer; give each section only the values it shows so the rest can be skipped; work out Add Action's and Add Preset's lists when the menu opens, where they are now worked out for every selected layer on every change (Twine/Editor/AnimationInspector.swift:29-77).

**A6. Zooming in redraws every shape on each step.** Measured. Fixed, 12 December 2026 (v0.3.77): a step is 2 ms on average in Live Translation 2 (22 before), with one of about 25 ms each time the zoom passes twice the scale last drawn at; the picture at rest is the same to the pixel. Nothing is drawn again while a zoom moves: Core Animation stretches what is there, and everything is drawn once at the scale the zoom rests at, 0.2 s after it stops (`docs/decisions/canvas.md`).
As first written:
Above 100%, each zoom step in Live Translation 2 took 22 ms on average and up to 31 ms, so a pinch runs at 30 to 45 frames a second. Texts already keep their pictures until a zoom rests; shapes do not, and every step sets a new drawing scale on every layer and forgets what each last drew.
Where: Twine/Canvas/CanvasNSView.swift:341-367; CoreAnimationRenderer.swift:88-93 and 796-804.
Idea: hold shapes during a live zoom as texts are held, or step the scale in halves of powers of two.

**A8. Motion blur too slight to see was drawn in full, all the time.** Found and fixed on 11 December 2026 (v0.3.56), from the user's ADAP v3, which stuttered wherever the playhead was between 11 and 13 seconds.
A layer with blur on was blurred however little it moved, and a blurred layer costs the same at any speed. ADAP v3 has a slow push in on each of its sequences with blur on, so the whole scene was made into a picture and laid down eight times on every frame, and layers sliding inside a sequence were blurred inside that blur. A layer that travels under half a pixel while the shutter is open is now drawn sharp. On screen: the hotspot from 38 to 50 frames a second (waits up to 328 ms, graphics chip at 98%) to 59 (chip at 57 to 76%); the rest of the video from 60% of the chip to 25%. The same rule spares an export sixteen drawings of the scene for each such frame (part of A1; not timed). This audit missed it because the test copy's window was behind other windows, where the window server draws nothing: none of the timings above include what the screen costs. The kit now has `front` and `back` for that.

**A9. A Page Curl has its filter drawn again on the main thread every frame.** Measured on 11 December 2026 (found while fixing A4). Fixed for every frame after a curl's first, 12 December 2026 (v0.3.78), with C5, which was the same thing: the filter goes to the screen once and only its progress after that. On a second play and after, no wait is left inside a curl; each curl's first frame still sends the filter whole (8 MB, halved by a one-pixel clear page under it) and waits 30 to 55 ms with the layers that show at that moment.
As first written:
While a Page Curl plays, Core Animation sends its filter to the screen by having Core Image draw the page's back into a picture, on the main thread, every frame the filter is set: 6 to 8 ms a frame in Revamp 08 (29.5 to 32 s, three curls), 15 to 24 ms at each one's start, which with the rest of the frame is a wait of 35 to 43 ms. The back is handed over as a picture scaled down (`PageCurlFilter.back`), which is what Core Image has to draw out. Idea: hand it one that needs no drawing (at the filter's own size), or keep the filter object while only its time changes, if Core Animation then sends less.

**A7. The first press of Play in a project waits for its sound.** Measured (found while fixing A3).
The player for the project's sound is made on the first press of Play, on the main thread: 75 to 100 ms in Revamp 08 (25 sound files) before the first frame moves, once for each project opened. Twine/Editor/EditorController.swift (`audio`, `togglePlay`); AudioPreview.init and rebuild. Idea: make it when the project opens, or aside.

## B. Memory

**B1. Nothing limits or gives back memory.** Measured for the totals; the rest confirmed in code.
The project in front is lighter since 12 December 2026 (v0.3.78): what a play left behind was the Page Curl's filter (C5), and Revamp 08 now stands at about 600 MB after playing through, not 1.0 to 1.6 GB. Still not done: text pictures and undo histories of tabs out of sight.
Partly fixed on 11 December 2026 (v0.3.55). A tab out of sight for 30 seconds lets go of its pictures and video readers, and every tab out of sight does at once when the system says memory is short; they are read again in the background when the tab shows. Revamp 08 set aside went from about 500 MB to 112 MB, and Revamp 08 with Feature Video beside it from 989 MB to 613 MB. Core Animation no longer keeps a second copy of every picture (369 MB in Revamp 08). The project in front is not much lighter, though: Revamp 08 is at 474 MB as it opens, where it was at 108 MB (all its pictures are read at once now, not as they show), and between 1.0 and 1.6 GB after playing through, where it was between 1.2 and 1.7 GB. About half of that is still buffers already let go that the system has not taken back, and their source is now known (C5). Feature Video is about 90 MB heavier after a play than it was (950 MB, from 860). Not done: text pictures and undo histories of tabs out of sight. What follows is the finding as it was.
One heavy project reaches 0.7 to 1.9 GB. A project in a background tab stops all its work (no timers, no drawing, which is good) but keeps everything: decoded pictures, the whole drawing tree with its text pictures, video readers, and an undo history budgeted for each project on its own. The app never listens for the system running short of memory. With several heavy projects open beside Figma and a browser, the Mac starts swapping, and that feels like the whole app slowing down.
Where: Media.swift:36-39 (readers are closed only after 600 further requests, which a tab out of sight never makes); Twine/App/OpenProjects.swift; Twine/Document/EditorWindowController.swift:78-87.
Ideas: A3's smaller pictures; when a tab is set aside, close its video readers and let go of its large pictures and text pictures (they come back from the files); let go of the same when the system says memory is short.

## C. Small steady costs

None of these is felt alone. Together they are a few milliseconds of every frame.

**C1. The playhead moving repaints the timeline and the ruler.** Measured: 1.9 ms of each frame while Revamp 08 plays (rows 1.05, ruler 0.8), most of it measuring and drawing text that has not changed. Twine/Timeline/TimelineTracksView.swift:158 and 352-490; Twine/Timeline/TimelineRulerView.swift:40-103. Idea: draw the playhead as a layer of its own and repaint rows only when rows, zoom, selection or hover change.

**C2. Every layer with a picture fill is done again each frame, moving or not.** Fixed on 11 December 2026 (v0.3.58): a layer whose picture has come is left alone like any other, and one still being read is looked at again until it arrives. Confirmed in code (132 layers in Revamp 08, 75 in Feature Video). The reason given in the code is that a picture may arrive later, but pictures are now handed over at once. CoreAnimationRenderer.swift:827-841. Idea: skip when the layer and its picture are the ones last drawn.

**C3. Every clipping frame, picture fill, gradient and faded group is an extra drawing pass.** Confirmed in code and seen in the export's profile (passes nested eight deep); on screen the graphics card had room to spare (about 30% while playing, against 15% at rest), so this is not what you feel today. It would matter on a larger screen or a 4K export. CoreAnimationRenderer.swift:1431-1442 and 1713-1745. Idea: a frame whose outline is a plain or evenly rounded box can clip the cheap way (its corner radius), keeping the mask for real outlines.

**C4. A layer that only moves rebuilds its paths.** Read only. Any change to a layer redoes all of it, so a shape under a Move action builds its outline again each frame. CoreAnimationRenderer.swift:844-846 and 1454. Idea: when only place, turn, scale or opacity changed, set only those.

**C5. Each frame's changes are sent to the screen in buffers of 4 to 10 MB.** Seen in memory. Explained and fixed, 12 December 2026 (v0.3.78): it was the Page Curl, and only the Page Curl.
Playing Revamp 08 in three parts showed the memory arriving in the last, where its three curls are, and the blocks' allocation history ended in `CA::Render::Filter::encode` and `NSKeyedArchiver`: Core Animation packs a layer's Core Image filter up whole every time `filters` is set, and a picture in it goes as all its pixels however it was made (a colour cut to a box, a generator, one pixel stretched: each 8.3 MB for 1920 by 1080, measured by archiving them). A curl sets its filter every frame, with two such pictures, the back and the clear page under it: 16.6 MB and 5.6 ms a frame, into data that grew through 4, 6 and 10 MB and was let go at once, 63 times over. Freed blocks that size stay counted against the app until the system wants them. Now the canvas sets the filter once and holds its time with a tiny animation each frame (`Node.curlsByProgress`; `docs/decisions/presets.md`), and the page under the curl is one clear pixel. After: Revamp 08 stands at 594 to 606 MB after one, two and three plays (1,527 to 1,565 before), of which 440 MB is its pictures and texts as surfaces; freed large blocks are 13 MB where they were 950.
As first written:
After Revamp 08 plays through, 0.5 to 1 GB of its memory is blocks of 4, 6 and 10 MB, already freed, that the system has not yet taken back (it does when memory is wanted, and by itself after a while idle, so this is less than it looks in Activity Monitor). The allocation history shows they are the buffers Core Animation writes a frame's changes into before sending them to the window server (`CA::Render::Coder`, freed at the end of each commit). A frame that changes a few layers should need a few kilobytes: something sends megabytes every frame, which also costs time (encoding layers is about 3% of the main thread during playback). Not yet known what: candidates are long paths set again each frame (C4), filters, or colours in a colour space that is sent whole. Idea: log the size of a commit against what changed in the frame.

## D. Read in the code, not timed

Each is a reviewer's reading. They are listed because the code allows them, in roughly the order they seem likely to matter.

- **Pressing Play opens every sound file on the main thread** (25 files in Revamp 08), and again after any edit that changes a clip. Twine/Editor/AudioPreview.swift:75-82 and 133-138 (confirmed that it runs there; the time not measured, and it may be part of the first play's stall).
- **Launch redraws stale thumbnails on the main thread.** A heavy project skips its thumbnail on saves, so quitting with it open leaves the thumbnail stale, and the next launch reads the whole project and all its pictures to redraw it while Home is showing. Twine/Home/ThumbnailRefresh.swift:19-54 (confirmed in code).
- **Leaving an edited heavy tab saves the whole project again** only to refresh its thumbnail, a second after you have moved on. EditorWindowController.swift:78-87; ProjectDocument.swift:304-308.
- **Scrubbing a video backwards starts a new decoder on every step**, and each frame shown is copied twice. Media.swift:221-332. Add Vendor Flow Polish and Untitled 8 have video.
- **Texts redraw their pictures all at once when a group's scale crosses a step**, such as an entrance that overshoots 100%. CoreAnimationRenderer.swift:596-601 and 1380-1386. Revamp 08 has 316 texts and 37 Scale actions.
- **A text with a letter, word or line preset is worked out letter by letter on every frame of the whole timeline**, not only while its bar runs. ActionTracks.swift:476-490; Evaluate.swift:504-506.
- **One moving mask redraws every hatched layer every frame**, since every mask is handed to every hatched picture. CoreAnimationRenderer.swift:342-343. Feature Video has 12 hatched layers and 8 masks.
- **The layers panel and the timeline's rows are made again on every change to the project**, including every step of a canvas drag, where nothing they show has changed. Twine/Editor/LayersPanel.swift:32-151; Twine/Timeline/TimelineRows.swift:49-54. The measured drag step (9 to 14 ms) includes this.
- **Every command refits every text and gathers every layer's id**, whatever it changed. Packages/MotionKit/Sources/MotionEditing/EditorCommand.swift:67-97. Part of the measured 13 to 17 ms an edit.
- **With hundreds of layers selected, several canvas paths search the whole tree once for each selected layer** on every mouse move. Twine/Canvas/CanvasGroupEditing.swift:12-19; Twine/Canvas/CanvasNSView.swift:810-817. Fits the 140 to 200 ms measured for selecting 300.
- **Selection colours walks everything under the selection on every step** (the earlier audit's D7, still open). Twine/Editor/SelectionColorsSection.swift:26.
- **Export copies every frame out of the graphics card's memory** where it could draw straight into the frame's own buffer. OffscreenRenderer.swift:106-111.

## E. Checked and fine

- Opening: under a second for all four, even the 60 MB document.
- Hovering (0.3 to 0.9 ms a move), panning, dragging a layer on the canvas (also a deeply nested one), dragging a timeline bar, scrolling the layers panel (7.6 ms), undo and redo (9 to 15 ms), switching tabs.
- Playback between stalls: about 3 to 4 ms of work a frame in Revamp 08.
- The graphics card: about 30% while Revamp 08 plays.
- Background tabs do no work. Only their memory stays.
- Home reads no project that has a thumbnail, and its grid is lazy.
- A reviewer expected dragging inside nested frames to be slow (a search of the whole tree for every frame, on every step, Twine/Canvas/CanvasGroupEditing.swift:142-160). It measured 11 to 13 ms a step in Revamp 08, so it is not a problem at this size, though the search is there.

## F. What this audit did not cover

- Nothing was done with a real mouse or trackpad. Steps were sent to the test copy as events.
- The window was in the background at 1440 by 920 on the built-in display. A larger window, an external display or full screen was not tried, and that is where C3 would start to show.
- The window server's own processor time was not read (the display had gone to sleep by then). The graphics card's load was.
- Long sessions: memory was watched over minutes, not hours.
- Heat. This Mac has no fan, so sustained work (a long export, long playback of hatching) will slow down with time in a way a short test does not show.
- Projects built on Glass, templates or 3D were not among the four.
- 4K export, GIF, WebM and Lottie export.

## Suggested order

1. **A2, saving off the main thread** and compact files (done, v0.3.54). Removes a stall after every edit in every heavy project, and shrinks the files tenfold.
2. **A3 with B1, pictures** (done, v0.3.55, memory only in part): read in the background, shown without a second copy, and given back by tabs out of sight. Removes the stalls of a first playback; the project in front is not much lighter, and C5 is why.
3. **A1, motion blur in export** (done in part, v0.3.58): each moment after the first drawn only where the scene changed, about twice as fast in the two projects timed. Fewer moments when little moves was tried and showed in the picture.
4. **A4, keep hidden layers' drawing** (done, v0.3.60, with texts as surfaces, which was the larger part): the waits at each Show and at each step of a Scale over texts.
5. **A5 and A6**, selection and zoom (done, v0.3.77: zoom, and selecting many layers; a single selection is as it was, and what is left of it is the layers panel's rows), then **C1 and C2**.
6. **C5 with A9 and the rest of B1** (done, v0.3.78): the memory a play left behind was the Page Curl's filter, sent whole every frame.
7. D as they come up, each timed first.

For timing the fixes: the test kit has `perfplay`, `perfscrub` and `perfdragat`, which wait on the main queue and so can get ahead of SwiftUI and Core Animation. This audit used steps of its own that wait a full turn of the run loop instead (select, select many, nudge, undo, scrub from a time, zoom, pan, hover, timeline zoom and scroll, panel scroll, drag, open, tab and mode switches). They are in the kit since the first fix (`Tools/SelfTest/README.md`, the `p...` steps), with `psave` for how long a save holds the main thread.
