# Testing in the running app

A kit for checking changes in the real app without touching the copy the user has open: a separate test copy of the app, a driver that runs a script of clicks, keys and checks inside it, sample projects, and profiling helpers. Nothing here is built into the app unless the hook is installed.

## The loop

```bash
Tools/SelfTest/install-hook.sh              # puts SelfTest.swift into the app
Tools/SelfTest/make-test-app.sh             # builds build/TwineTest.app (debug; pass release to measure speed)
Tools/SelfTest/run.sh Actions t1 "wait 1;seek 1;shot a"         # projects open in Animate (an empty one in Design); key m switches
Tools/SelfTest/remove-hook.sh               # always, before committing (make-app.sh refuses until it is run)
```

The test copy's home screen lists `$OUTROOT/Creations` (or `$TWINE_TEST_CREATIONS`), set through `TWINE_CREATIONS`, so it never sees or changes the projects in use.

`run.sh PROJECT NAME "steps"` copies the project first (from `Projects/`, or any `.twine` path, which is never changed), opens it in the test copy in the background, runs the steps, and prints the state after each one: selection with positions, actions, mode, tool, time, export, menu, hover, first responder. Screenshots from `shot X` go to `$TWINE_TEST_OUT/NAME/X.png` (default a folder in `$TMPDIR`), the log to `NAME.log`. Screenshots come out at 1× or 2×; scale to 1440 wide (`ffmpeg -vf "scale=1440:-1,crop=w:h:x:y"`) to read coordinates, which are window points from the top-left.

Projects: `Actions` (two layers with Move, Rotate, Opacity, Scale, Hide), `Blank`, `Mask` (stripes and a spot), `Style` (bars, card, blob, ring with style and blur actions), `Text`. `python3 Tools/SelfTest/make-glass-projects.py FOLDER` writes the glass projects (`Glass`, `Mid`, `User`, `Edge`; see `docs/glass.md`). The heavy performance scene is made by the benchmark: `cd Packages/MotionKit && TWINE_BENCH=1 TWINE_BENCH_OUT=/path/document.json swift test -c release --filter PerformanceTests`, then put that `document.json` in a `Name.twine` folder.

## Steps

Separate steps with `;`. Prefix a mouse or key step with held keys: `shift+`, `cmd+`, `opt+`, `ctrl+`, `dbl+` (double-click), combined with commas, as in `ctrl,opt+keycode 4`.

| Step | Does |
|---|---|
| `shot NAME` | Waits for a screenshot of the window |
| `wait S` | Waits S seconds after this step (the default is half a second) |
| `seek T` | Moves the playhead |
| `click X Y`, `rclick X Y` | A click or right-click |
| `qclick X Y`, `qrclick X Y` | The same, sent through the app's event queue like a real click: needed for right-click menus over SwiftUI views (home screen cards and folders), which look at the current event |
| `drag X1 Y1 X2 Y2` | A drag in ten steps |
| `scroll X Y DY` | Scrolls the scroll view under the point DY points further down its content (negative goes back up), as a wheel would |
| `down X Y`, `to X Y`, `up X Y` | A held drag, a step at a time, for screenshots mid-drag |
| `open X Y`, `pick X Y` | Clicks until the app's menu opens, or closes |
| `key K` | `space`, `enter`, `del`, `left`, `right`, `up`, `down`, `comma`, `stop`, `esc`, `tab`, or a letter |
| `keycode N`, `type TEXT`, `clear` | A key by code (Option changes characters), typing, deleting a field |
| `spacedown`, `spaceup` | Holds and releases Space |
| `menukey C` | ⌘C through the main menu |
| `hover X Y`, `rhover X Y`, `chover X Y` | Pointer moves handed straight to the timeline tracks, the ruler or the canvas (`chover` logs `HOVER`) |
| `call NAME` | `search` (the ⌘K card, in the editor or on the home screen; `type` takes one word, so put `key space` between words), `duplicate`, `selectall` (Edit > Select All, by where the last click was), `duplicateproject` (File > Duplicate: the project copied beside itself and opened), `shortcuts`, `copy`, `paste`, `undo`, `focuscanvas`, `copyeasing`, `pasteeasing`, `copystyle`, `pastestyle`, `exportmovie` (opens the export panel; again, exports), `exportframe`, `staggermenu`, `group`, `frameselection` |
| `savepanel PATH`, `waitexport` | Fills and closes a save panel, waits for an export |
| `import PATH`, `save`, `psave` | Imports media (an `.svg` comes in as layers); saves, logging `SAVE` with how long the save took from start to finish (it is written on a background thread); `psave` saves and logs how long the main thread was held, by the call and at most after it |
| `quit` | Quits as Quit Twine does, at once. Right after an edit or a `save`, to check the project on disk has the edit (`closewindow` does the same by the window's close button) |
| `selectlayer NAME`, `layeractions` | Selects a layer by name; picks every action of the selected layers |
| `pickbar N`, `level P`, `levels` | Picks the selected layers' Nth Play bar (from 0, in the order they start); sets the picked Play bars' level to P percent, or with none picked the selected layer's, as the Sound section's slider does; logs `LEVELS`: every sound's own level, each of its bars' (starred where the bar holds its own) and the clips as heard |
| `groupscene`, `copyactions`, `pasteactions`, `duplicateactions`, `scenes` | Group into Scene, Copy, Paste (onto the selected layers) and Duplicate on the picked actions; logs every scene with its members' names, layers and starts |
| `actions`, `spec`, `text` | Logs every action, the selected actions' specs, the selected text layer |
| `path`, `path xy` | Logs the selected shape's points, style and box, and whether its points are showing or being drawn; `xy` adds each point's and handle's place in the window, to click on |
| `info NAME` | Raises a home screen project's Info card, as its right-click menu does |
| `moveproject NAME FOLDER`, `showfolder FOLDER` | Moves a home screen project into a folder (`-` for out of one), as a drop does; shows a folder (`-` for All Projects) |
| `library` | Refreshes and logs the home screen's folders (with counts), which is showing, every project with its folder, and the Trash's projects with the folder each came from and its days left |
| `trashproject NAME`, `trashfolder NAME`, `putback NAME`, `showtrash`, `newfolder NAME` | Moves a project or a folder to Twine's Trash, puts a project back, shows the Trash, makes a folder, as the menus and rows do |
| `trashage NAME DAYS` | Makes a project in the Trash look DAYS days old there and refreshes, which deletes it if the Trash keeps projects for less |
| `onboarding [PAGE]` | Raises the onboarding card, as Help > Show Onboarding does (the test copy never shows it by itself), at a page if given (0 or 1); the state line's `onb=` is its page |
| `folderchosen` | Counts a different folder as chosen on the onboarding, which plays the folder page's video again, without the panel (`onboarding 1` plays it once, as landing on the page does) |
| `tcard X Y` | Logs `TCARD` with the template card at composition point X Y: the slot a double-click there goes in to, and what a deep pick finds |
| `tslot N PATH`, `tdrop X Y PATH`, `tslots` | Puts a picture or video file into slot N of the selected template, as choosing it does; drops a file at composition point X Y as the Finder does, logging `TDROP` with whether a template card took it; logs `TSLOTS`, each slot p (picture), v (video) or - (empty). Files are brought in on a task, so `wait 1` after them |
| `templategallery`, `newfromtemplate KIND` | Raises Home's New from Template card; makes and opens a project holding template KIND (its id, `dive-in`...) in the folder chosen on Home, as picking it there does |
| `home`, `openfile PATH` | Shows the Home tab; opens a project in a tab of its own, or shows its tab if it is open, as the Finder does (never point it at a real project) |
| `tabs` | Logs `TABS`: the tabs in order with the showing one starred, what the window would undo, and its title. The state line's `tabs=` has the same list |
| `tab N`, `nexttab`, `prevtab` | Shows a tab by its Command-number (1 is Home, 9 the last), or the next or the one before |
| `tabkey K` | Hands the window one of its own tab keys as a key press: a digit is Command with it, `tab` is Control-Tab, `shifttab` Control-Shift-Tab; logs `TABKEY` with whether it was taken. `ctrl+key tab` sends Control-Tab the other way in, as a plain key |
| `closetab [N]`, `movetab FROM TO` | Closes the showing project's tab, or the one with that Command-number; moves a project's tab from one place to another, counted from 0 (a drag in the tab bar itself needs a real mouse) |
| `newtab` | Opens the New project tab, as the plus button and Command-T do |
| `target SELECTOR [run]` | Logs `TARGET`: who would answer a menu command (`target saveDocument:`), found up the window's responder chain as AppKit finds it, with the project's name when it is a tab's editor; `run` sends it. The way to check menu commands, which cannot be sent to the test copy |
| `closewindow [N]` | Closes the window, as its red button does, which quits: the last step of a script. With a number that tab is shown first and the window closed at once, so a change just made in another tab is still unsaved in the background; check the copies' `document.json` after |
| `replace PATH`, `fillpicture PATH` | Replace in the inspector, or Image as the fill, with the file handed in rather than chosen in the panel |
| `mode M`, `turn` | The selected picture's mode (`fill`, `fit`, `crop`, which starts cropping, `tile`) and a quarter turn |
| `blend M`, `effect inner\|drop DX DY BLUR HEX`, `effect hatching` | Sets the selection's blend mode (`multiply`, `screen`...); adds a shadow, or Charcoal Hatching, as the Effects menu does |
| `window` | Logs the window's size and the smallest it may be made |
| `zoom F` | Zooms the canvas by F about its middle (2 doubles, 0.5 halves), as View > Zoom In and Out do |
| `pan DX DY` | Pans the canvas by DX DY points, as a two-finger scroll does |
| `audio` | Logs the preview's sound: the renderer's status, the synchronizer's place and rate against the playhead, the pieces handed over and how early the first one was ready |
| `pastefigmacopy PATH` | Pastes Figma's own copy (the clipboard's `public.html`, saved to a file), as Paste does with no plugin; its pictures are downloaded from Figma, so `wait` a few seconds |
| `pastefigma PATH`, `composition` | Pastes a copy from the Figma plugin read from a file (such as `FigmaPlugin/test/sample-payload.json`), leaving the clipboard alone; logs the composition's size and any notice |
| `pasteimage PATH [png\|tiff\|jpeg]`, `pastefile PATH` | Paste with the picture file's bytes copied as that type, or with the file copied as the Finder does, on a pasteboard of the kit's own |
| `tree` | Logs every layer under its parent: kind (frame, group, picture...), place, size, scale, clipping, fills and strokes, then the selection and the last undo |
| `picture` | Logs the selected picture or video: file, mode, crop, turns, actions, whether it is being cropped, and while cropping the picture's and the box's corners in the window, to drag |
| `actiongradient [radial]`, `fillgradient [radial]`, `gradient` | Makes the selected Colour or Stroke actions end on a red to blue gradient (linear, or radial from the middle), or the selected layer's top fill; logs the gradient line the canvas shows (whose, which paint, its ends, stops and oval, and its handles' places in the window, to drag) |
| `offers` | Logs what Add Action and Add Preset offer for the selection |
| `usemask` | Object > Use as Mask on the selection |
| `turn3d X Y Z` | Turns the selected 3D object as designed, as its fields do |
| `object perspective V`, `object light ANGLE HEIGHT`, `object colour HEX` (anything else for the file's own), `object shading V` | Sets the selected 3D object's look, as its fields do; the numbers are what the fields show |
| `surface [NAME]` | Sets which surface of the 3D object masking the selected layer it shows on, as its Mask section does (the whole object with no name); logs `SURFACE` with the names in the file |
| `motionblur PERCENT` | Motion blur on the picked bars, as its switch and Amount set it; 0 for off |
| `frame3d ORBITX ORBITY` | Puts the selected frame in 3D with its space turned that far |
| `add KIND` | Adds an action by its kind's name (`move`, `path`, `volume`...), as the Add Action menu does |
| `warp SX SY TX TY` | Sets the selected layer's skew and tilt, as the Layer fields do |
| `template KIND`, `tset KEY VALUE`, `tsplit`, `render NAME` | Adds a template by its id (`ring-stream`, `globe`...) with the selected pictures in its slots, logging `TEMPLATE` with its slots, cards and bar; sets one of the selected template's settings (a number, or a choice's key); Split into Layers, logging `SPLIT`; draws the composition as it shows now, through the export renderer, into `NAME.png`, which needs no screen (window shots fail while the Mac is locked) |
| `preset ID`, `split`, `sample T`, `drawn F G` | Adds a preset by its id (`slide-in`, `shake`, a Text one as `text-letters-rise`...), as the picker does; Split into Actions on the selected bars; logs the selected layers' position and opacity at time T, from their actions alone; logs `DRAWN`, each selected layer's x as the scene draws it at every frame from F to G (posterising and all) |
| `cursor` | Logs which of the app's pointers is current |
| `perfpreview S` | The export panel's preview playing for S seconds (open the panel first with `call exportmovie`) |
| `perfplay S [FROM]`, `perfscrub N`, `perfdrag N`, `perfdragat X Y N`, `perfselect N` | Timings (`PERF` lines): playback frame rate (from FROM seconds in, with the app's memory after, and a `PERF play long` line naming the longest waits over 30 ms with the moment of the scene each fell at), seek, canvas drag, drag at a point, select |
| `clicksample X Y`, `addsample move` | Samples the playhead after a click, or after adding an action |
| `panel layers\|inspector on\|off` | Shows or hides a side panel, to find which of them a step's time goes on (time the step, hide one, time it again) |
| `pselect KIND N`, `pselectall N`, `pselectmany N [TIMES]` | Timings that wait a full turn of the run loop for each step, so SwiftUI's update and Core Animation's commit are counted (the `perf...` steps above wait on the main queue, which can get ahead of both): selecting N layers of a kind in turn (`top`, `text`, `shape`, `group`), with a deselect between; Select All and deselect, N times; the first N layers of the tree selected at once (twice, or TIMES times: the first is the dearest, as the panels make what they show) |
| `pnudge N`, `pundo N` | The selection nudged a pixel N times, one edit each; undo and redo in turn |
| `pscrub FROM N [FRAMES]` | N seeks from FROM seconds, FRAMES frames apart (1 if left out), with the app's memory after |
| `pzoom N`, `pzoomin N`, `ppan N` | The canvas zoomed in and out in turn; zoomed in a tenth a step N times, as a pinch does, then back out; panned |
| `phover X Y N` | The pointer moving right over the canvas from the point, three points a step |
| `ptzoom N`, `ptscroll N`, `pscroll X Y DY N` | The timeline zoomed and scrolled; the scroll view under the point scrolled DY a step |
| `pdrag X Y N`, `pdragsel N` | A press at the point, or on the middle of the selected layer, then a drag right a point a turn: logs the press, the steps and the release |
| `popen PATH`, `ptab N`, `pmode N` | A project opened in a tab of its own (never a real one); Home and the first project's tab shown in turn; Design and Animate switched N times |
| `occl`, `mem` | Logs whether the window is on screen, its size and scale; the app's memory |
| `settings`, `canvasblur [on\|off]` | Shows Home's Settings page; sets Settings > Canvas > Motion blur in the test copy's own settings and logs it (bare, only logs). Put it back `on` after a run: the test copy keeps it |
| `front`, `back` | Shows the test copy's window in front without making it the active app, and sends it behind again. `run.sh` opens the window behind everything, and a window nothing shows of is not drawn by the window server at all, so every timing then leaves out what the screen costs: motion blur's copies, blurs, glass, large pictures. A project that stuttered badly on screen played at 59 frames a second hidden. Put steps that time such things between `front` and `back`, check `occl` says `visible=true` (it stays false while the user is in a full-screen app on another Space), watch the graphics chip from outside (`ioreg -r -d 1 -w 0 -c IOAccelerator`, "Device Utilization %"), and keep it short: it covers what the user is looking at |
| `menuicons` | Logs `MENUICONS`: how many menu commands there are and which have no icon of their own in the ⌘K card (they take their menu's). The card itself lists no menu commands in the test copy, which is never the active app, so every menu item says it is off there |
| `comments` | Logs `COMMENTS`: whether comments show (Shift-C), the open one, the one being written, every comment newest first (words, moment, its frame or `loose` or `gone`, place, line points, resolved), the pins showing with their tips in window points to click, and the open card's box |
| `kept` | Logs how many layers' drawing the canvas keeps aside for when they show again, and how many surfaces texts hold (`KEPT`) |
| `pics`, `ppics [letgo]`, `letgo [aside]` | Pictures, which the canvas reads on a background thread: logs how many the showing project holds and how many are being read, with the app's memory; waits until none is being read and logs how long that took and the longest the main thread was held meanwhile (`ppics letgo` first has the showing tab let go of all of them, so every one is read again, as for a tab coming back after a while out of sight); has the showing tab let go of its pictures (it reads them again at once), or with `aside` every tab not showing, as when the system says memory is short |

## Profiling

`profile.sh PROJECT NAME "steps" DELAY SECONDS` samples the test copy while a script runs and ranks the app's own functions on the main thread. Use a release test copy.

## What fools a test

- **A `shot` late in a long run is not taken.** `run.sh` takes the screenshots, and stops looking after about 90 seconds; the step is logged all the same. Keep a run with screenshots short (one play of a long project, not three), and check the files are there. `mode M` is a picture's mode, not the editor's: `key m` or `pmode 1` switches Design and Animate (11 December 2026: a "Design" screenshot was of Animate).
- Every step logs and drives the project whose tab is showing. On the Home tab that is the project first opened, so `tree`, `text` and the state line still describe it there, even once its tab is closed. To check what was saved, read the copy's `document.json`.
- Screenshots are of the app's largest window, whatever its title, which is now the showing tab's name.
- A plain `click` on a layers panel row does not select it (the row is a SwiftUI gesture) and leaves the panel not following the selection for the rest of the run. Use `qclick`, which goes through the event queue: rows select and light up.
- Another session may have its own test copy open. Set `TWINE_TEST_NAME` (say `export TWINE_TEST_NAME=TwineTestB`) before `make-test-app.sh`, `run.sh` and `profile.sh` to make and drive a second copy, `build/TwineTestB.app`, with a bundle id of its own (`com.nidhin.twine.selftest.twinetestb`) and the usual copy's settings to start from; a run then quits only that one.
- Posted `mouseMoved` events never reach tracking areas: use `hover`, `rhover`, `chover`, which call the view directly.
- The pointer after a cursor-rect refresh follows the real mouse, which is elsewhere during a test, so `cursor` readings taken after one mean nothing. Readings straight after a `mouseMoved` are good.
- Menu shortcuts and responder-chain actions do not reach a window that is not active, and the test copy never is. Call the command through `call`, check where it would go with `target`, or say it was not checked.
- SwiftUI reads modifier keys from the real keyboard: a posted Shift-click in the layers panel is a plain click. Shift-click on the canvas instead.
- Build points the right way up. `hitTest` takes the superview's coordinates; see CLAUDE.md. A hook that makes the same mistake as the app passes when it should fail.
- The save panel ignores `directoryURL` once shown and puts the file in its last folder (the test copy's `NSOSPLastRootDirectory`). Check where it went before looking anywhere else, and never let a test file land in the user's folders.
- `pkill -f` with the app's name in your own command line kills your own shell: the scripts use `pkill -x`.
- After changing a MotionKit struct's stored properties, clean builds (`swift package clean`, delete `build/DerivedData`) before trusting a crash.
