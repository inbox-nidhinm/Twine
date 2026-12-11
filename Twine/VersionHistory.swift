import SwiftUI
import Theme

/// What the app has been, newest first.
///
/// A build is a release: a stretch of work you would install and try, not one
/// change. Each lists what it added (`features`), what it mended (`fixes`) and
/// anything else worth knowing (`misc`, left out when empty). Work goes into the
/// top build's lists as it is done; a new build is put at the top of `builds`
/// only when the user says to cut one. The numbers count themselves off the
/// list, and `make-app.sh` reads the same count into the bundle's version, so
/// nothing else needs editing.
enum VersionHistory {
    static var version: String { "\(builds.count)" }

    /// How many pushes to GitHub the app has had, this one included. Raise it by
    /// one with every push: the first was v0.0.01, the 100th is v0.1.00. It matches the repo's commit count once the commit that raises it is made.
    static let pushes = 372

    static var release: String { String(format: "v0.%d.%02d", pushes / 100, pushes % 100) }

    struct Build: Identifiable {
        let date: String
        let title: String
        var features: [String] = []
        var fixes: [String] = []
        var misc: [String] = []
        var id: String { title }

        /// The lists that have something in them, under their headings.
        var sections: [(heading: String, items: [String])] {
            [("Feature updates", features), ("Bug fixes", fixes), ("Misc", misc)]
                .filter { !$0.1.isEmpty }
        }
    }

    static func number(of build: Build) -> Int {
        guard let i = builds.firstIndex(where: { $0.id == build.id }) else { return 0 }
        return builds.count - i
    }

    static let builds: [Build] = [
        .init(date: "11 December 2026", title: "New design system", features: [
            "A new look, from the re-DS page of the Twine Figma file: warm greys with an olive accent, every line half a point thick, and pill buttons. Type stays SF Pro at its sizes. It comes in light and dark.",
            "Settings > Appearance > Theme: Match the Mac, Light or Dark. Matching the Mac follows it as it changes, and a change shows in the window at once.",
            "Selection and hover are a soft highlight, never blue: in the layers panel, menus, the tool bar, the tab bar and Home. The olive accent marks what is on (a switch, a checkbox), the playhead, the field being typed in, the chosen easing, a selected timeline bar and the selection on the canvas.",
            "Controls are the design system's own: fields 28 high and 8 round on a faint line; switches 32 by 20; rows of words or icons as a pill track, every option the same width so nothing moves when the choice changes, the chosen one in white (black in light); menus 12 round with 28-high items, shortcuts in grey and destructive items (Delete, Move to Trash, Delete for Good) in red; pop-ups and dialogs 16 round; buttons as Primary, Outline, Soft, Ghost, Accent and Danger pills.",
            "A fill's hex and opacity share one field, as in Figma, and the eye and remove buttons beside a row are 24 square.",
            "Home as the new design draws it. The sidebar's rows are 28 high and 8 round, set in from its sides, the current one a little heavier on the soft highlight. Each project is a card of its own with a fine line and a faint shadow, its picture shown whole in a 16 by 9 box, and the Prod tag is a small pill.",
            "The editor as the new design draws it. The layers panel's rows are Home's sidebar rows: set in from the panel's sides, the selected one a little heavier, with the project's name and Layers further in. The timeline's rows are parted by fine lines, its action names in grey and its play buttons side by side. The inspector's Animate and Design switch is as tall as Export beside it, and Design's tool bar is smaller and rounder.",
            "Rows in Home's sidebar and the layers panel are a little taller, with more room above and below their names.",
            "Pop-ups, menus and the tool bar cast the new design's softer shadow.",
            "Pop-ups as the new design draws them: 12 round, with a close button at the end of each header and more room inside. The search, the shortcuts, the export screen and Version History are 16 round.",
            "Twine asks its questions in a dialog of its own in place of the Mac's alert: emptying the Trash, deleting a project for good, a folder that holds other files, stopping an export, a project that couldn't be saved, and notifications. Return picks the main answer and Escape cancels.",
            "The timeline in the new colours: a selected action's row is olive, deeper under its name and faint across its track, as it was blue before; a selected bar is a light olive, and the others a little lighter grey; the playhead's pill is the deep olive, its line the lighter one.",
            "Text settings: the Case row's As typed is shown as a dash.",
            "Version History lists every build down its left, where the list stays as you read, and shows the notes of the one you pick on the right. The up and down arrows move between builds.",
            "A tick in a menu or the font list sits at the row's end, and rows no longer keep an empty space at their start for one.",
            "Home's header: the order is a round button, Cards or List a switch of two equal halves, and Create new a split pill. Its words make a blank project; its chevron opens Blank file and Start from template.",
        ], misc: [
            "A new app icon: Twine's mark in deep olive on a grained olive tile.",
            "Icons are drawn 16 points across with a 1.3 point line.",
            "Grain is off unless switched on in Settings: the new design's surfaces are flat.",
        ]),
        .init(date: "8 December 2026", title: "Project tabs", features: [
            "Several projects open at once, each in a tab. A bar along the top of the window holds the window's buttons, Home as the first tab, a tab for every open project and a plus button. Opening a project, from Home, the Finder, File > Open or an AI app, adds a tab and shows it; one already open shows its tab again. Hover a tab for its close button, and drag tabs sideways to put them in another order; Home stays first. The bar is a little lighter than the canvas, its tabs run its full height with a line between each, and each tab is as wide as its name.",
            "Choose the frame a project shows on Home: right-click the playhead (or anywhere on the ruler) and pick Use This Frame as Thumbnail. Many videos open on an empty frame, and their pictures could not be told apart; Use First Frame as Thumbnail puts it back.",
            "Tag a project as Production from its right-click menu on Home, to mark which of a folder's versions is the current one. A small grey outlined PROD tag shows beside its name, in its folder and in All Projects, and its tab has a dot before its name, blue while it is showing and grey otherwise; tagging another in the same folder moves the tag.",
            "The plus button opens a New project tab without making a file: pick Blank project or Start with template, or open a project from the list under them, which shows the ones opened lately and, as you type in its search field, every project by name. Whatever you pick opens in that tab's place. Its search field is the size of the search card's.",
            "Search is an icon at the right end of the tab bar, on Home and in every project: click it (or press ⌘K) for the search card.",
            "Every tab keeps its own state: selection, playhead, zoom and place on the canvas, Animate or Design, the panels shown, open groups, scroll places and undo. Going to another tab pauses playback and leaves the rest as it is, and coming back finds it exactly so. Undo, the menus, dropped files, export and AI apps act on the tab showing, and each project saves by itself. A tab out of sight draws nothing; an export started there carries on.",
            "Home is a tab: going Home no longer closes the project you were in. Closing a tab saves the project and shows the tab to its right, or to its left, or Home.",
            "Keys for tabs: ⌘T for a new tab, ⌘W to close the tab, ⌘1 for Home, ⌘2 to ⌘8 for the projects by place and ⌘9 for the last, ⌃Tab and ⌃⇧Tab for the next and the one before. They are on the shortcuts card.",
            "The editor is one flush surface: the tab bar, Layers, the canvas, the inspector and the timeline meet edge to edge with a hairline between, where they floated as rounded cards with gaps. The canvas has the space between the panels to itself, and a hidden panel hands it more. The layers panel's header keeps the project's name and specs. Pictures saved at the old, smaller size are drawn again by themselves when Twine opens, without opening a project or changing any order. Home's cards are twice the size and share the shelf's whole width between them, so a project's picture is easier to read; a picture taller than 3 wide by 4 tall is cut to that shape, its top showing, and Home can be a list instead, a line a project with a small picture, its folder and its date: two buttons beside the order choose. The Export button at the top of the inspector is the same blue. Home's header has one blue Create new button, with Blank file and Start from template under it, and an icon for the order, which can now be Last opened as well as Last edited or Name. Home's sidebar is flush the same way, with Twine's symbol and wordmark over a line across it, level with the line under the shelf's title.",
            "Paste from Figma without the plugin: select layers in Figma, press ⌘C, and press ⌘V in Twine. Twine reads the copy Figma itself puts on the clipboard and builds it as the plugin's copy is built. Text Twine cannot set (mixed styles, italics, underlines, lists) comes in as Figma's own letter shapes, so it looks exactly as in Figma, where the plugin made it a picture. Instances come in with their overrides. Pictures are downloaded from Figma as you paste, which needs the internet; Figma's links last some days, so paste soon after copying. Figma can change its copy with any update, so the plugin stays for when this one fails.",
            "A fill can have its own blend mode, as in Figma: click a fill's swatch and pick the mode from the menu under Solid, Linear and the rest. It mixes that fill with the fills under it in the same layer, so a colour set to Multiply over a picture tints the picture. To blend with what is behind the layer, use the layer's own blend mode as before. Fills copied from Figma, with the plugin or with ⌘C alone, keep their modes; the plugin used to turn such layers into pictures. Reload the plugin in Figma to get this.",
            "A mask can show by brightness: select a mask and pick Luminance in its Mask section. White parts of the mask show the layers above it, black parts hide them and greys show them partly. Alpha, the mask's own see-through, is still the default.",
            "Adjust a picture as in Figma: the settings button beside Replace opens Exposure, Contrast, Saturation, Temperature, Tint, Highlights and Shadows, each from -100 to 100.",
            "Progressive blur: a Layer Blur or Background Blur can grow across the layer. Pick Progressive under the blur, set the blur it starts from, and choose which way it grows. It draws the same in exports.",
            "Corner smoothing, as in Figma: open the per-corner radii of a rectangle or frame and set Smoothing. The corners ease into the sides; 60% is the iOS corner.",
            "A border can have a different width on each side of a rectangle or frame: the stroke's settings button has Top, Right, Bottom and Left under Sides. A side at 0 has no line, so a line under a row is a border with only its bottom set.",
            "Text does more: italics, underline, strikethrough and a case (capitals, small letters, a capital a word) beside letter spacing in a text's settings, and a Paragraph page there with space after paragraphs, a first-line indent, bulleted and numbered lists, and a limit of lines that ends in an ellipsis.",
            "Gradient letters: a text's Fill can be Linear, Radial, Angular or Diamond as well as Solid.",
            "A text can hold stretches set differently (another font, weight, size, colour, italics or underline), which is how mixed text from Figma now arrives: as text you can still type in, where it used to come as a picture or as letter shapes. Italic, underlined, cased, listed and truncated text from Figma stays text too.",
            "Diamond gradients: a fill or stroke has Diamond beside Solid, Linear, Radial and Angular, with the same handles on the canvas as a radial one.",
            "Arrowheads: an open line or path can carry an arrow, a triangle, a circle or a diamond on its start and its end, from Start and End in the stroke's settings. A line drawn on with Trim carries its head along.",
            "Noise and Texture, Figma's two effects, from the Effects menu on any layer. Noise scatters grain over the layer in one colour, two, or many, with a size and a density. Texture roughens the layer's edges and insides by a size and a radius.",
            "A cropped picture can be turned to any angle inside its crop: Angle in the picture's Adjust card.",
            "More comes across from Figma as itself, by the plugin and by a plain copy and paste: a text's stroke and its OpenType features, boolean shapes as one merged shape, luminance masks, picture adjustments, progressive blurs, corner smoothing, borders with a different width on each side, diamond gradients, arrowheads, crops turned to any angle, several pictures on one layer, Noise and Texture. Each used to arrive as a flat picture, as letter shapes or not at all.",
            "Twine can tell you when an export is done: switch on Notify when done in Settings, under Export, and macOS shows a notification when an export finishes or fails, so a long one can run while you work elsewhere. Click it to see the file in the Finder. The first time, macOS asks whether Twine may send notifications; if they are turned off for Twine, a pop-up offers to open System Settings at Twine's notifications, and the switch goes on by itself once you allow them there.",
            "Settings has no cards: its sections sit straight on the page with hairlines between them, across between sections and down between columns, as the keyboard shortcuts card has. The lines run from the one under the title to the one over Version History. Sections have more room above and below, and their rows sit further apart.",
            "Home's sidebar has more room at its sides: the wordmark and the rows' words sit 10 pixels further in, while a row's highlight and the lines across the sidebar keep its width. Each row has an icon, with room between it and the name: a dashboard for All Projects and a folder for each folder. The rows are 2 pixels apart, and the pointer moving down them is always over one: the space between two belongs to the rows themselves.",
            "Settings > Canvas > Motion blur: switch it off and the canvas draws every layer sharp as you edit and play, which is lighter in heavy projects. Exports and the export preview keep their motion blur either way.",
            "Home has a Trash of its own, under All Projects, with a short line parting it from the folders. Moving a project or a folder to the Trash puts its projects there, never in the Mac's Trash: right-click one for Put Back (into the folder it came from, made again if it has gone) or Delete for Good, drag it onto a folder to take it out, or Empty Trash at the top. Each card says how many days it has left; Settings > Projects > Keep in Trash sets how long (7 to 90 days, or Forever, 30 to begin with), and a project kept longer is deleted for good.",
            "Move to on a project's right-click menu on Home opens a submenu of every folder, the one it is in ticked, with Out of the Folder under them. Any of the app's menus can have one now: hover the row or click it, or use the right and left arrows.",
        ], fixes: [
            "Many tabs fit the window. With more tabs than the bar had room for, the bar grew wider than the window and pushed everything out past its edges, the tabs under the window's buttons. Tabs now give up width, the widest first, their names cut short, so the bar always fits.",
            "Moving an open project to the Trash closes its tab as it saves. Its tab used to stay open with nothing behind it.",
            "Noise is drawn as Figma draws it: soft blobs, half the layer at full density, in place of square specks.",
            "A Texture keeps the layer's outline clean, as Figma's Clip to shape does, with Rough edges as the other choice.",
            "A coloured word in a text no longer tints the words after it.",
            "Text set from the middle or the bottom of a fixed box in Figma lands there when pasted.",
            "Nested bullets are discs at every level, as Figma draws them.",
            "A large project's picture on Home keeps up while its tab is open. Projects slow to draw left their picture until they closed, which a tab no longer does when you go Home, so a frame chosen as the thumbnail did not show. The picture is now drawn when a frame is chosen, when you leave the project's tab, and at launch for any left behind.",
            "On Settings, the strip holding Version History is as tall as the sidebar's Settings row, each with the same room above and below, so the lines over the two meet as one.",
            "Saving no longer freezes a heavy project. A second after every edit the app stopped for a sixth to a quarter of a second while it wrote the file, which landed in the middle of the next drag or of playback. The file is now written in the background, and closing a tab, closing the window and quitting wait for it, so nothing is lost.",
            "Project files are about a tenth of their size: a large project that took 60 MB on disk takes under 5. A project gets smaller the next time it is saved, and older files open as before.",
            "Playing a project with many pictures for the first time no longer stutters. Each picture was read from its file the moment it first showed, which stopped playback for up to four tenths of a second at a time. A project's pictures are now read in the background as it opens, and a picture not yet read shows a moment late where it used to hold everything up.",
            "A project left in a tab you are not looking at gives back the memory of its pictures and videos after half a minute, and at once when the Mac is short of memory. They are read again, in the background, when you come back to the tab.",
            "The first text in a font of its own no longer pauses playback while Twine asks the Mac which fonts are installed: the list is read in the background at launch.",
            "Playback no longer hitches where layers show and hide, or where a scale brings text closer. A layer hidden by an action keeps its drawing for when it shows again, and text reaches the screen without being copied on the way, which was most of each wait. The longest waits in a heavy project are about half what they were.",
            "Exports with motion blur are about twice as fast. For exact colours a blurred frame is drawn at sixteen moments and averaged, and every one of them was the whole scene drawn again, so one small layer blurring cost sixteen heavy frames. Only the first moment is drawn whole now, and each after it only where something moved. The picture is the same.",
            "Motion blur no longer slows the app down where it cannot be seen. A layer with blur on was drawn eight times over however little it moved, so a slow push in on a whole scene did that to everything on every frame, and layers sliding inside it were blurred twice over: the canvas stuttered wherever the playhead sat in such a stretch. A layer that moves less than half a pixel in a frame is now drawn sharp, on the canvas and in exports, which look the same and export faster.",
        ], misc: [
            "The version history card is 88% of the window's height, so more of it reads at once.",
            "The shortcuts card is a grid of hairlines: one between each section and the next, one between its columns, meeting where they cross.",
            "Home's search field, which narrowed the shelf to names holding what was typed, went with the move: the search card finds projects by name.",
            "Hide Layers and Hide Inspector moved from ⌘1 and ⌘2 to ⌥⌘1 and ⌥⌘2, to make room for the tabs' keys.",
            "⌘W on Home does nothing now (it closed the window, which quit). The red button still quits, saving every open project first.",
            "The Home button left the layers panel: Home is the first tab, and ⌃⌘H still goes there.",
            "Going to another tab while a project exports leaves the export running; closing its tab asks first.",
        ]),
        .init(date: "3 December 2026", title: "Charcoal Hatching", features: [
            "Charcoal Hatching, the Figma shader of that name, as an effect: the layer drawn again as charcoal lines on warm paper, thicker where it is dark, crossed in the shadows, wobbling and breaking on the paper's grain. Add it from the Effects menu on any layer, a photo, a video, a shape or a whole frame. Its row has the gap between lines, how much shows, and the paper and ink; its settings button opens every one of Figma's settings in four groups (Lines, Charcoal, Tone and Colour), Chalk on ink among them. Its lines are a fixed size, set by that gap rather than Figma's lines across, so a small picture and a full-frame one show the same lines and grain. The hatching follows the layer: moved, turned or scaled it shows the same lines, resized its lines keep their size, and it stays sharp however far you zoom while keeping Figma's tone. It looks the same on the canvas, in the export preview and in every export; a Lottie leaves it out.",
            "Colour Roll, a Text preset: the letters type on one at a time, as Typewriter's do, each arriving in a pale grey and rolling into the text's own colour over the next two letters, so a wave of colour follows the typing. The arriving colour is yours to choose (From, in its settings), the bar's length sets the pace and its easing the roll, and it works on words or lines too. Its Out runs the other way: each letter rolls into the colour, then goes. It plays the same in every export, a Lottie included.",
            "Posterize Time, After Effects' effect of that name, as an action in Animate: add it from New Action and, while its bar runs, the layer, with everything inside it, moves at its own lower frame rate, holding each pose until the next step, while the rest stays smooth. A new bar runs from the playhead to the end; shorten or move it to step only part of the video. Its video, text presets, templates and masks step with it; sound does not. Pick a rate from those that divide the project's frame rate, so every pose is held as long (12 fps holds each for five frames at 60 fps), or type any rate under Custom. Steps count from the start, so layers at one rate jump together, and motion blur on a posterised layer smears across each jump, eased moves and turns included. Exports and Lotties step too, each jump held sharp.",
        ], fixes: [
            "Resizing a hatched layer, or dragging one of its settings, no longer loads the processor as it did: a step of the drag costs about half what it did, and less than half zoomed in. While you drag, the hatching is drawn a little softer and at most 25 times a second, and sharp again the moment you pause or let go. The shader itself does its heavy work on a quarter of the pixels on a Retina screen.",
            "A video used at more than one moment at once (two layers of one clip, or one playing while another waits its turn) no longer slows everything to a crawl: each moment gets a reader of its own, up to four a file. In a 40 second test video of hatched clips and photos a 4K frame took a quarter to nearly a full second to draw; it now takes about a fiftieth, and the whole 4K export 44 seconds.",
            "A layer faded right out costs nothing while it waits: its video is not read and its hatching is not drawn until the frame it shows. Clips and pictures waiting off stage in a long video no longer weigh on the ones in view, and memory stays lower.",
            "Exports of projects with many sounds no longer stop at a few percent. Opening a project with as many sounds as the Mac has processor cores (ten, in one project) left every sound's waveform waiting for ever, and the export's sound waited behind them, so the movie never got past its first second. Waveforms are now read one sound at a time, off the threads the sound reading itself needs.",
            "A text's stroke follows only the outer edge of its letters, as Figma's does. Many fonts, variable ones especially, build a letter from overlapping pieces (an A's legs and crossbar, a t's stem and bar), and the stroke used to trace every piece, so stray lines showed inside the letters; letters set close enough to touch drew lines across each other too. The letters' outlines are now merged before the stroke is drawn, and inside and outside strokes clip to the merged shape.",
            "Motion blur on a group shown far bigger than its own size, such as a zoom deep into a scene, no longer turns what is inside it into soft blobs on the canvas and in previews. The blur's copies were made from one picture of the group, held to a few thousand pixels across its whole size, so a title on a small part of it came out a few pixels wide and enlarged hundreds of times. Such a group's copies are now drawn from its layers, each sharp at its own size. Exports were never affected.",
            "In Animate a click picks what you can see at that moment. A layer faded out, not yet faded in, shut behind its reveal, a line still to be drawn by its trim, or parked outside the frame that clips it (as a scene's photos wait below it for their entrance) used to catch the click and take the selection from what showed beneath it, so later scenes stacked on top got in the way, Command-click included. Such layers are now passed over, by clicks, by hover and by a selection box, and a scene's frame with no fill of its own no longer covers the scene beneath it while nothing of it is in view. Clicked where it is empty, the scene playing is picked. Where nothing you can see is under the pointer the hidden layer there is still picked, so a layer waiting at the start of its fade in can be clicked, and a layer already selected stays grabbable while it is out of sight. Design is as it was.",
        ]),
        .init(date: "26 November 2026", title: "Interface polish", features: [
            "A Grain switch in Settings, under Appearance: off, the panels, the canvas's surround, Home and the export screen are flat, without Flip's fine speckle. It changes the open window at once and is remembered.",
            "Fills and strokes take one row each in Design, as Figma's do: the swatch, then a colour's hex and opacity, a gradient's kind or a picture's opacity, then show or hide and remove. Clicking the swatch raises a card with the kinds along its top (Solid, Linear, Radial, Angular and, for a fill, Image) and that kind's controls under them: the colour picker, a gradient's bar of stops over the picker for the picked stop, or a picture's mode, turn and Replace. A gradient's card stays up while you drag its line on the canvas. Strokes can be made gradients here too.",
            "Export sits beside the Animate and Design switch at the top of the inspector, a quiet button always in sight, in place of the blue bar along the panel's foot.",
            "Animate's inspector is laid out the same way whatever is selected. With nothing selected it shows the composition, as Design does. With layers selected it lists their actions, each with when it runs, a click selecting it; then New Action, Select Preset and Templates as small buttons, where an action's settings have them too. The big tiles are gone.",
            "One look for what is selected. A selected row is the same muted blue in the layers panel and on the timeline; the bright blue is kept for the selection itself, on the canvas and on a selected bar; the tool in hand is grey, as the inspector's chosen segments are.",
            "An action's Start and Duration have their names inside their fields, as Design's fields do, each on a row of its own so no number is cut short; Easing's menu stands without a caption. The composition's Duration and custom frame rate read the same way.",
            "Names and units inside fields (X, W, px, %) are a step brighter, so they read without effort.",
            "Rotation sits beside the corner radius in Layout, on one row, the radius marked by a corner in place of its word. The anchor is a small button of nine dots beside X and Y, the anchor's lit, which opens the nine points on a card; the box of points that took half the panel is gone.",
            "The layers panel marks what is animated: a dot at the end of a row whose layer has actions, and of a group or frame that holds one, so movement inside a closed group still shows. A button in the Layers header closes every group and frame at once.",
            "Right-click menus show each item's shortcut at its end, on layers and on the empty canvas. Bring Forward and Send Backward join Bring to Front and Send to Back.",
            "Home has a search field that narrows the projects shown to those whose names hold what you type (Escape empties it) and a menu to order them by Last edited or by Name, which it remembers. New Folder is a row with a plus, no longer greyed like something switched off.",
            "The export screen's settings sit under the project's name at the top of their column, with Export alone at the foot.",
            "Several layers can be changed together in Design. With more than one selected, the inspector shows X and Y, width and height, scale, rotation and corner radius: each field reads the number the layers share, or Mixed, and a number typed goes to all of them. Groups and frames selected together share Clip content.",
            "Fills and strokes for several layers. Shapes and frames selected together show their Fill and Stroke: while every layer has the same ones, each row, its card and the stroke's settings change that fill or stroke on all of them, and + adds one to each; while they differ the section reads Mixed, and + puts one in place of them all, as in Figma.",
            "Texts selected along with other layers show their Text section, which changes the texts; before, it showed only when every layer was a text.",
            "Number fields do sums. Type 100+20, 1920/2 or (10+5)*2 and the field takes the answer. Start with +, * or / to change the number already there: +10, *2, /2 (a leading minus is still a negative number; take away with +-10). With several layers selected, such a change goes to each layer from its own number, so +10 in X moves every one of them ten pixels.",
            "Effects for several layers. Layers selected together show their Effects: + adds a shadow, a blur or glass to all of them; while they have the same effects, each field, the colour, show and hide and remove change that effect on every layer; while they differ the section reads Mixed, and + puts the one you pick in place of them all. Skew, Tilt and Bend stay one layer's.",
            "A stroke for several texts: texts selected together show their Stroke, added, changed and removed on all of them at once, or reading Mixed while their strokes differ.",
            "Several actions of one kind show Mixed in a number they do not share, for Move, Scale, Rotate, Opacity and Resize, in From and in To; before, the field showed the first action's number as if it were everyone's. Typing a number still sets it on all of them, and only that number.",
            "A selection box inside a frame. Press on a frame's own ground, where nothing of its is under the pointer, and drag: the box picks among that frame's layers, where every press used to drag the whole frame, so with a scene in one frame a box could never be drawn. A click there still selects the frame, and a selected frame still drags.",
            "Through the layers from the keyboard, as in Figma: Return goes in to the selected group's or frame's layers, Shift-Return out to what holds the selection, and Tab and Shift-Tab to the next layer down the panel or the one above.",
            "Flip Horizontal and Flip Vertical, on Shift-H and Shift-V in Design and in the right-click menu: each selected layer is mirrored where it stands.",
            "Duplicate repeats a move: duplicate a layer, move the copy, and duplicate again, and the next copy lands as far on again, for a row of evenly spaced copies.",
            "Paste lands beside the selection: with layers in a group or frame selected, what is pasted goes into it, just in front of them and where it was copied from, not out at the top level.",
            "Several layers resize and turn together, in Design. With more than one selected, the box round them all has handles: drag one and every layer grows and keeps its place within the box, with Shift keeping the proportions and Option growing from the middle; drag just past a corner and they all turn about the middle of the box, with Shift in steps of 15°. A text keeps its letters' size and takes the new width; a layer lying at an angle grows evenly both ways.",
            "Drag a layer into a frame, or out of one. Let go of a dragged layer over another frame and it goes into it, staying where you dropped it; let go outside its frame and it comes out to the top level. The frame it would land in is outlined as you drag. A layer inside a group stays the group's.",
            "Distances, as in Figma: with something selected, hold Option and point at another layer to see how far apart they are, across the gap between them, or from edge to matching edge where they overlap.",
            "The Text tool drags out a box: drag with it and the text is that wide, wrapping inside it; a click still makes a text that grows as you type.",
            "Figma's quick keys on the canvas. A number key sets the selection's opacity (4 is 40%, 0 is 100%, and two in quick succession are exact: 4 then 5 is 45%). ] and [ send it to the front and to the back. I picks a colour from anywhere on the screen as its fill, or a text's colour. Shift-X swaps a shape's fill and stroke; Option-/ takes its fills away and Shift-/ its strokes. Shift-1 fits the view and Shift-0 shows it at actual size, beside ⌘0 and ⌥⌘0. Shift-Command-L locks or unlocks the selection and Shift-Command-H hides or shows it; Home, which had that key, is now Control-Command-H. The ones that change a layer work in Design.",
            "The Edit menu has Lock or Unlock and Hide or Show, and Arrange has Flip Horizontal and Flip Vertical.",
            "3D is an effect. A frame's 3D is added from the Effects menu, beside Skew, Tilt and Bend, and shows in the Effects list with its camera, vanishing point, orbit and depth settings, removed with its minus; it is no longer a section of its own under Layout.",
            "Selection colours starts closed, as in Figma: its header shows the first three colours as small swatches and how many more there are, and a click opens the full list, with a chevron to close it again.",
            "OpenType features for text. The Text section's settings button opens a card whose header names its two pages, Basics (letter spacing and line height) and Details, the one showing lit. Details lists only what the text's font offers, each as a switch: ligatures, case-sensitive forms, small capitals, fractions, slashed zero, and the font's stylistic sets and character variants under its own names (SF Pro's Open four, Avenir Next's discretionary ligatures), with menus for figures' style, spacing and position. A preview at the top shows the text's words in its font; point at a feature and it shows that feature on, its changed letters bright and the rest dim, in your own words where they change, otherwise in the letters it does change. A font with none shows that it has none. Each feature shows on the canvas, in thumbnails and in every export, Copy and Paste Style carries them, and AI apps can set them. With several texts selected it offers what all their fonts share, and a feature on in some and off in others reads Mixed.",
            "Rows in the inspector that have no button at their end now reach the panel's right edge: the font, weight and size, blend and opacity, and Animate's Start and Duration, among others. Rows with a link, the anchor, show or hide or a settings button keep them in their column, and a field alone in half a row (Z, and R on a text or group) stays as wide as the field above it.",
            "Onboarding is two pages: once you choose where your projects are kept, Start animating takes you in. The page listing five features is gone.",
        ], fixes: [
            "Cards open beside the control that raises them again. The colour picker, a fill's or stroke's card, the stroke settings and the easing card had all been landing in the window's top-left corner since cards began letting clicks through to what is behind them.",
            "The timeline's lines between rows are faint again, and an action's name beside its layer's is grey again, as are the ruler's dots: with the DialKit colours they had come out far too light, at nearly half white and full white.",
        ], misc: [
            "Darker colours, from DialKit: the panels, fields, hovers, chosen greys, card edges, dividers, menus, unselected timeline bars and text take DialKit's palette, darker and softer than Flip's. Sizes, type and layout are as they were.",
            "The DialKit restyle (v0.2.81 to v0.2.84: DialKit's 36 pt rows and 13 pt type, slider rows, new panel heads, a restyled timeline) was tried on a branch of its own and archived; only its colours were kept. It is on the archive/dialkit branch and the dialkit-v0.2.84 tag, and Flip's colours as they were on archive/flip-look.",
        ]),
        .init(date: "19 October 2026", title: "Templates and 3D", features: [
            "Frames in 3D. A frame's new 3D section (+ to switch it on) holds its layers in one space, seen through one camera: each layer has a Z in Position (towards you, or away when negative), its Tilt turns it in that space, and whatever is nearest is drawn on top, changing as layers turn and move. Choose Perspective, with how far away the camera is and the vanishing point it looks at, or Isometric, where nothing grows or shrinks with depth; fade and blur layers the further behind the frame they are; and set how strongly a layer shows with its back to you. Clicks pick the layer drawn in front. Layers in a 3D frame show their outline but no handles, as tilted layers do, and a group inside one is a flat card. Projects with 3D frames need this Twine to open.",
            "3D in Animate. A layer takes a Depth action (under Transform, after Tilt): its Z To or By an amount, with its own starting value, easing and motion blur, so cards fly towards you or fall away. A 3D frame takes a Camera action (under 3D): the camera's distance and vanishing point and the frame's depth fade, depth blur and backs, from where they are to where you set them, so the camera can push in or pull back. In a 3D frame a Tilt action's Depth field goes, as the frame's camera sets the perspective.",
            "Bend, in Effects and as an action: curve a layer across (X) or down (Y) by degrees of a turn, its middle coming towards you, or hollowed when negative. Everything in it bends with it, text, pictures, video and a frame's layers, rounded corners and all, on the canvas and in exports. In a 3D frame it is seen through the frame's camera, so cards on a ring can follow its curve; anywhere else, from its Tilt's depth. A bent layer shows its outline through its corners, without handles.",
            "Orbit for a 3D frame's camera, in its 3D section and in the Camera action: turn the whole space about the frame's middle, X tipping it and Y turning it, as if the camera went round. A Camera action from Orbit Y 0° to 360° spins a ring of cards once.",
            "A 3D group of presets in the picker. Flip turns a layer over its top, bottom or a side; Swing drops it from an edge with a spring and sways it into place; Fold unrolls it from a curve; Tumble brings it from deep away turning every way; Fly brings it from far off or sends it past you; Iso Lift raises it from lying flat as on an isometric floor; Spin 3D turns it a whole way round in depth; Float drifts it forward and back. Each but Spin 3D and Float has an In and an Out, and Flip, Tumble, Fly and the rest go letter by letter on text too, except Fold. Inside a 3D frame they move in its space, through its camera.",
            "Z and the Depth action work on any layer now, not only in 3D frames: outside one, a layer nearer the viewer is seen larger from its own Tilt's depth, about its anchor, and keeps its place in the layer order. The Z field shows in Position for a layer in a 3D frame, or one with a Z set.",
            "Templates: whole scenes of cards from your pictures, as Animos has them. In Animate, the Templates tile (beside New Action and Select Preset, and on its own when nothing is selected) opens a picker of 69 in nine groups, each tile playing under the pointer: 3D & Perspective (Ring Stream, Curved Wall, Globe, Tilted Globe, Curved Cascade, Column Wall, Parallax Columns, Tunnel, Spiral, Depth Stack, Carousel Ring, Vertical Ring), Sequences, which go from one layout to the next, every card travelling a moment after the one before and the camera zooming and turning between (Ring to Belt, Lens Row, Staircase, Dive In, Parade, Three Acts, Collage, Fan to Wall, Row to Ring, Dial, Zoom Strip, Unfold Rows, Unfold Columns, with their easing, stagger, how long each layout holds and, on some, cards flipping as they go), Isometric (Iso Stream, Iso Spotlight, Iso Swing), Orbit (Orbit, Halo, Quad Orbit, Photo Loop, Zoom Orbit, Vortex, Wheel, Half Wheel), Carousel & Flow (Curved Column, Film Roll, Swing Wheel, Flow, Vertical Flow, Slide Carousel, Diagonal Run, Focus Slide, Brick Marquee, Feature Reel), Grid (Grid Build, Grid Zoom, Flip Tiles, Pop Tiles, Ticker, Tilted Ticker, Drift Columns, Feed), Spotlight & Focus (Stage, Rail Focus, Peel Deck, Slow Zoom), Reveal & Wipe (Angled Wipe, Stripes, Split, Tile Wipe) and Stack & Scatter (Slide Stack, Drop Stack, Fanned Deck, Trail, Burst, Toss, Shuffle). Type in its search box to narrow them. Picking one fills the frame with it, the selected pictures going into its slots in their place, with a bar on the timeline as long as the scene, inside which it loops without a seam; give the bar more loops or stretch it to change its speed. Select it in Design to set its pictures (click a slot to choose one), the cards' shape and rounding, a shadow, where it rests, and its own settings, all live. Split into Layers turns it into an ordinary 3D frame of cards, its motion made actions in a scene of its own. A click on any card selects its template.",
            "Template Setting, a new action on templates: it moves one of a template's settings over its own bar (a ring tipping from -28° to 0°, cards growing, more cards joining, the corners rounding), with From, To, easing and the swap button like any action. Pick the setting from its Setting menu; several can run at once, one setting each. Split into Layers follows them, making every card that ever shows.",
            "New from Template on the home screen, laid out as Home is, over the app's own ground as onboarding is and three quarters of the window wide and four fifths tall: the template groups listed in a panel of their own, and beside it the chosen group's templates on tall tiles, as many across as fit, each playing under the pointer. Pick any of the 69 and Twine makes a project named after it, at your new-project size, as long as one loop (16 seconds for the Sequences, 12 for the rest), holding just the template.",
            "A template's slots are layers: open it in the layers panel to see one row per slot, its picture or video, or Empty slot. Click a slot to see what it holds and replace it, choose one, or empty it (in either mode); drop files on it; drag rows to reorder slots, or delete one. Click the template for all its settings, and double-click a card on the canvas to go in to the slot it shows. Older projects' templates turn their slots into layers as they open.",
            "Empty template slots show sample pictures, ten illustrations that come with the app, in place of grey cards: on the canvas, in exports, and on the picker's and New from Template's tiles. Your own pictures and videos take their place as you fill the slots.",
            "Videos in templates: a slot can hold a video as well as a picture. It plays in its cards, muted, rounded like the rest, going round for as long as the scene runs; in the wiping and tiled templates each piece shows its part of it. Split into Layers keeps them playing, with Play bars one after another.",
            "Drop pictures and videos onto a template: on a slot well in Design to fill that slot (several files fill the slots after it too), beside the wells to add them at the end, or straight onto a card on the canvas to replace the picture that card shows (an empty card fills the first empty slot). Clicking a slot now offers videos too.",
            "AI apps can work in Twine. Claude, Cursor and any other app that speaks MCP (the Model Context Protocol) can read the open project, add and change layers, actions, presets and templates, change the composition, select things and move the playhead, draw any frame to check its work, bring files in and export, and open or make projects. Every change shows at once and is one step of undo, the same as your own. Settings has a new AI apps card: a switch to let AI apps use Twine (on unless you turn it off) and a button that copies the command adding Twine to Claude Code. The AI app starts Twine in the background if it is not open, and again if it is closed between requests.",
            "Glass, a new effect for shapes and frames, as Figma's: what is behind the layer bends near its edge as through a lens, splits into rainbow colours there, can be frosted, and its rim catches a light. Add it from the Effects + menu and set Figma's own settings: Light (where it comes from, 0° the top, and how bright), Refraction, Depth (how far in the bend reaches), Dispersion, Frost and Splay (how far the bend spreads towards the middle). Rounded rectangles, circles, ovals, stars, polygons and pen paths all bend along their own outline, the same on the canvas and in exports. Glass copied from Figma with the Twine plugin comes in with its settings. Projects with glass need this Twine to open.",
            "A Glass action (under Blur): every glass setting from where it is to where you set it, with its own starting value, easing and the swap button, so glass can bend into view, sharpen, frost over or have its light swing round. On a layer without glass it brings Figma's new glass in from nothing; on one with glass it takes it away.",
            "Export at 12, 16 or 18 fps, for a stepped, hand-drawn look, beside 24, 25, 30, 50 and 60 in the export's Frame rate menu. The movie runs exactly as long as the timeline whatever the rate: a 5 second animation made at 60 fps exports as 5 seconds of 12, 16 or 18 frames a second, each frame showing the moment it stands for. The timeline itself is left as it is.",
            "Z-Index, a new action (under Transform, after Hide/Show): from the moment it starts, a layer is drawn in front of or behind the layers beside it in its group or frame, without moving it in the layers panel. Every layer is at 0; give it a higher number to come in front, a lower one to go behind, and layers with the same number keep the layers panel's order. It is instant, like Hide/Show, so a card can come to the top of a stack at the moment it passes the others, and a later Z-Index changes it again. On a group it moves the whole group. In a 3D frame depth decides what is in front, so it is not offered there. Clicks on the canvas pick the layer drawn on top, and glass and background blur see what is drawn behind them at that moment. Projects with a Z-Index need this Twine to open.",
            "Export as Lottie, for websites and apps: Lottie (JSON) and dotLottie join the export panel's Format menu. The animation comes out exactly as it plays in Twine, springs, presets and letter-by-letter text included, as vectors that play sharp at any size, so the size menu goes for these two. Shapes, fills, gradients, strokes and dashes, trims, pictures, text (as letter outlines, so it looks right without your fonts), groups, frames that clip, masks, Mask presets and blend modes all come across. Lottie players cannot draw blur, shadows, glass, video, page curls or 3D, so a layer keeps everything else; as soon as Lottie or dotLottie is chosen, a note over the export preview says what this project would lose (Lottie leaves out: Shadows, Blur), and again after the export (3D and tilted layers are drawn flat where they are seen). dotLottie is the zipped kind LottieFiles prefers, with pictures inside as files. AI apps can export both too.",
            "Selection colours, as in Figma. Select a group, a frame or several layers in Design and a Selection colours section lists every colour and gradient used inside, each once: fills, strokes, text colours and shadows. Change a colour there (with the picker, its hex or its opacity) and it changes everywhere it is used in the selection, as one step of undo; open a gradient to change its stops, and every layer with that gradient takes them, each keeping its own direction. Hidden fills and shadows in that colour, and Colour, Stroke and Shadow actions on those layers that start from it or change to it, change with it, so an animation does not go back to the old colour. The first eight show, with See all for the rest; hover over one to see how many layers use it.",
            "Zoom to Selection (⇧2, View menu), filling the canvas with the selected layers.",
            "The timeline follows the playhead while playing, stepping and jumping, scrolls its rows under a drag that reaches its top or bottom edge, and has Zoom to Fit in its right-click menu. Hovering a row outlines its layer on the canvas.",
            "A lit solo button in the Layers header whenever any layer is soloed, which switches them all off: a solo left on inside a closed group hid everything else with nothing to say why.",
            "Right-click on a layer offers Cut, Copy, Paste, Bring to Front and Send to Back, and its Solo, Lock and Hide (and a row's own switches) change every selected layer when the one clicked is among them. Right-click on empty canvas offers Paste, Select All and Zoom to Fit.",
            "A polygon's Sides and a star's Points can be typed, dragged and stepped like any number.",
            "The font list takes the keyboard: Return picks the first match, the arrows move through it, and it opens at the font in use.",
            "The app's menus take the keyboard: the arrows move through one, Return or Space picks, a letter goes to the next item starting with it, and Escape closes it. Keys pressed while a menu is open no longer reach the canvas behind it, where Delete deleted the selection.",
            "Several selected layers drag together in the layers panel, and a line shows where they will land: along the top of a row for in front of it, along the bottom for behind, the row outlined for inside a group.",
            "Files dropped anywhere in a project's window are imported, at the middle of the composition; only the canvas used to take them, so a sound dragged onto the timeline slid back.",
        ], fixes: [
            "Several texts can be changed at once. With more than one text selected in Design, the inspector showed only alignment, blend and opacity, so their font, weight, size, alignment, sizing, spacing and colour could not be changed together. The Text and Fill sections now show for them, every change going to all of them as one step of undo, and anything they do not share reads Mixed.",
            "Twine no longer opens by itself. Every Claude session (including ones Claude starts in the background, ready for your next chat) says hello to Twine as it starts, and Twine opened to answer, so it kept reopening after you quit it. Twine now opens only when an AI app actually uses it, to read or change a project.",
            "Glass no longer shows the screen around Twine. With a Depth larger than the shape (639 on a 248 circle), the bend reached hundreds of points away, turning the middle inside out and pulling in the tab bar, the Dock and the menu bar, live. Depth now goes up to 100 px and bends at most to the middle of the shape's shorter side, as a lens that size would. And on the canvas and in the export preview, Twine now draws what is behind the glass itself, as exports always have, rather than looking through to the screen: other apps' windows, the Dock and the menu bar can never show in it, however far you zoom in and wherever the glass sits in the window, right up to its edges, and the canvas shows exactly what the export will. Zooming in or out draws the glass again at once for the new size, where before it kept its old picture until a click, and panning while zoomed in keeps it right. Exports draw glass exactly as the canvas does. Glass on stars, polygons and pen shapes no longer turns inside out at a high Depth: it bends at most to the shape's own middle, however thin its points. Glass inside a faded group still bends what is behind it, faded with the group, where it came out washed white. In a 3D frame, glass bends only what is behind it in depth. Fading glass in or out with a Glass action only fades it, where the light swung round to the top left on the way. Heavy frost blurs in all it reaches. Open pen paths are no longer offered Glass, which they could not draw. Stars, ovals, polygons and pen paths with glass also stay smooth when zoomed in, where their bend broke into blotches.",
            "Curved cards no longer turn into a large grey slab on the canvas and in the export preview as they pass edge-on (Ring Stream's cards at the ring's sides, for one), and they stay curved all the way round. Seen edge-on, a curved card wraps round its own outline; the screen now knows how deep each part of it is, so it draws the near side over the far. Exported movies never had the slab.",
            "Curved cards have two faces: as one turns away, the part still facing you stays at full strength and only the part facing away fades to the back fade, smoothly, and neither shows through the other. The whole card used to dim at once as its middle passed edge-on.",
            "The template picker's first tiles (Ring Stream to Tunnel) were empty in the app as built: the tiles drawn while the picker was still opening came out blank and stayed so. Tiles are now drawn away from the main thread, as exports are, and a blank one is drawn again.",
            "Split into Layers on a template whose cards turn round (a Wheel, or any bar holding more than one loop) no longer makes them spin the long way back at the end of each turn.",
            "An export asked for by an AI app can no longer delete a folder. Given a folder as its path (\"export it to my Renders folder\"), the export replaced the folder, and everything in it, with the one file; a project, being a folder, could go the same way. A folder now takes the export inside it, under the project's name; a project or an app is refused; and a file is only ever replaced by an export of the same kind (any other name gains the format's ending). The exporter itself now refuses to replace a folder, whoever asks.",
            "Clicking into a number field and out again no longer changes the value. A field wrote back the number it was showing, which is often rounded: X 100.25 became 100.2, with an undo step. With several things selected it gave them all the first one's value: several bars' Start (a stagger collapsed), several layers' opacity, several texts' colour. A field left reading what it showed now changes nothing, hex fields included.",
            "A drag is always one undo step, in order, and never swallows later edits. Dragging a number until its own row disappeared (Tilt, Skew, Bend or Z reaching 0) or pressing Escape mid-drag could leave the drag's step open, so every edit after it went unrecorded and unsaved until another drag ended, and cancelling that drag threw them all away: the step now closes when its field goes, and any step still open closes at the next press or drag. Delete, Return and Undo wait while a drag is held (Escape still cancels it), a middle click no longer replaces a bar drag in the timeline, and an edit from an AI app waits for the drag to finish. An import that finishes mid-drag is its own step, undone in the order things happened.",
            "A template frame resized to nothing no longer stops Twine. A Resize action with a From or To of 0 on a template (growing it in from nothing) crashed as soon as the field was set, and again every time the project opened; nine templates were affected, the walls, columns, tickers and film rolls. Their maths now holds the frame to a pixel, and a frame resized to a sliver makes at most 4,096 cards, not tens of thousands.",
            "The export panel's range no longer outlives a shorter scene. With Part of the animation set from 3 to 5 seconds and the scene then cut to 2, typing in To crashed, and Export quietly wrote a single frame. The range is now fitted to the scene whenever the panel shows or the length changes: cut where it reaches past the end, and back to Whole animation when it starts past it.",
            "Number fields refuse numbers no project can hold. Typing twenty digits (or 1e19) into a whole-number field, such as a Move's To, a Resize, a Z-Index or a Start in frames, stopped Twine, as did a custom frame rate of 0.0003. Fields now take numbers up to a thousand million either way, the same limit files and AI apps are held to, and the custom frame rate starts at 0.001.",
            "An AI app can no longer stop Twine with an odd argument: an export at 0 frames a second (or a negative or enormous rate) is refused with a plain message, and a text argument given as an enormous number is read as it stands.",
            "An open colour picker no longer puts the layer back as it was. A fill, stroke or shadow picker worked on the copy of the layer it opened with, so after a nudge with the arrow keys (or a change from an AI app) the next drag in the picker moved the layer back, and on a frame removed anything added inside it since, with its actions. Pickers, the Volume slider and the fill, stroke and shadow rows now all change the layer as it is at that moment.",
            "File > Duplicate makes a real project. It used to open an untitled copy with no file: its pictures and videos showed grey, it was not in the projects folder and never appeared on the home screen. It now saves, copies the project beside itself as Name copy (as the home screen's Duplicate does) and opens the copy.",
            "Twine says when it cannot save. The save that follows every change threw its error away, so with a full disk or a drive gone every save failed unseen until the project was closed. A note now says changes are not being saved and why, again each minute while it lasts, and once more when saving works again.",
            "An SVG can no longer make a project impossible to save. A gradient position, a stop's offset or a background blur written as nan or inf (or with hundreds of digits) came in as a number that cannot be written to a file, and every save failed from then on. Those numbers are now read like every other, stroke widths and dashes under huge scales are held, and a layer whose gradient or stroke still runs away is left out, as one placed past the limit already was.",
            "A sound or video inside a hidden group or frame is silent. Hiding a frame that held a video took its picture away but left its sound playing, in the preview and in exports.",
            "A Lottie of a line being erased is erased. A stroke that was whole at the first exported frame and trimmed later (100% to 0%, or a range starting while the line was fully drawn) came out whole all the way through.",
            "A click that wobbles is still a click. Pressing on a layer and moving a point or two before letting go moved it by a pixel (or onto a guide) and left a Move Layer step; with a shape tool it drew a one-pixel shape, and with Option it left a copy on top of the original. Nothing now moves, resizes, turns or is drawn until the pointer has gone three points from where it was pressed, as path points and gradients already worked.",
            "A layer copied from inside a frame or group pastes where it was. It used to paste at its place inside the frame counted from the scene's corner, without the frame's turn or scale. And layers pasted into another project bring their pictures, videos and sounds with them, where they used to show grey; a file that has since gone is named in a note.",
            "Videos in a template with no bar keep playing. They played until the first edit and then stood still on the canvas, and stood on their first frame in an export.",
            "A mask no longer slows every frame of a large project. With any layer used as a mask, each frame copied and indexed every layer in the project: 6.0 ms a frame in a 5,050-layer project, against 1.5 ms now.",
            "The timeline and the sound no longer rebuild on every tick of the playhead. Rows are made again only when the project, the folds or the selection filter change, and the sound's clips only when the project does. A scrub step in a large project takes 9.8 ms, down from 21.",
            "Playing with a Scale, Resize, Rotate or Path action selected no longer drops frames. Its handles cost a second whole evaluation every frame: 45 frames a second in a large project, 60 now.",
            "Zooming with many texts is steadier. Texts keep the pictures they have while a pinch is under way and are drawn once, sharp, when it rests, where every text was drawn again on every step. A text's picture is also held to 8,192 pixels on its longer side however far the canvas is zoomed.",
            "Delete straight after adding an action removes the action, not the layer. Adding, pasting or splitting actions now puts the keys on the new bars, as a click on them does, so Delete, Duplicate and Copy act on them.",
            "The Text tool clicked on a text types into it, as in Figma; it used to put a second, empty text on top.",
            "A hex colour typed with its opacity (#FF000080) keeps the opacity.",
            "Select All goes by where you are: every bar after a click in the timeline, a frame's or group's own layers when the selection is inside one, the top level otherwise.",
            "Closing the export panel, by its cross or Escape, no longer stops a running export: it carries on, shown by the small progress card, and only Cancel stops it. Quitting, or closing a project or the window, while one runs asks first.",
            "With several things selected, Opacity, Start and Duration read Mixed when they differ, where they showed one layer's or bar's number as if all shared it.",
            "A number typed past a field's range takes the nearest one it allows (150% is 100%), and Escape in a field drops what was typed and hands the keyboard back to the canvas. Escape also closes the preset and template pickers.",
            "The layers panel remembers which groups were open when it is hidden and shown, and scrolls to a layer picked on the canvas. Rename from a right-click shows the panel first.",
            "A file that will not import, an SVG or a Figma copy that cannot be read, and a name already taken by another project or folder each say so in a note, where there was only a beep. SVG imports and Figma pastes show that they are under way.",
            "Notes stay up longer the more they say, and for as long as the pointer rests on them.",
            "With a colour picker, the easing card or any other card open, a click elsewhere now closes the card and does what it was aimed at: picking another swatch, another layer or a number took two clicks, the first only closing the card. A second click on the control that raised a card closes it.",
            "The playhead stays inside the scene when the scene is made shorter under it, pausing lands on a frame, and Go to Start or End takes effect at once after adding an action (the playhead's glide to the new bar used to put it back).",
            "A sound's waveform comes back when its layer is deleted and the delete undone.",
            "After Return, a field reads what the project took, not what was typed: a time lands on its frame, a number held to a limit shows the limit, and a change that was refused shows the old value.",
            "Turning a layer inside a mirrored group or frame follows the pointer; it turned the other way.",
            "The eyedropper keeps the fill's opacity, as typing a hex does; it set it to 100%.",
            "Cut after a click in the timeline cuts the selected actions, and does nothing with none selected (it copied the layers and deleted nothing). Shift-click in the layers panel lets go of the actions of layers that leave the selection. After renaming a layer or the project with Return, the keys go back to the canvas.",
            "Emoji in text are named among what a Lottie leaves out; they vanished without a word.",
            "A page curl is drawn again when its layer is resized while paused.",
            "An export asked for by an AI app shows its done note only when it finished, not when it failed.",
            "A video whose first frame comes late, or whose frames are far apart, no longer risks being read again from the start on every draw.",
            "Edits of many things at once are quick however many there are. Adding or changing thousands of actions together (a paste, Split into Layers, a drag of many bars) compared every action with every other, and moving or grouping thousands of layers searched the whole project for each: 20,000 actions took 435 ms to add and now take 5, and 2,000 layers took 455 ms to move and now take 13. A template whose bar has too many loops to split into layers says so, where it froze the app.",
            "The home screen opens without reading every project whole: a project with a picture is shown from the picture alone.",
            "Files a project no longer uses leave it. A picture, video or sound whose layer was deleted or whose picture was replaced stayed in the project for good, and went along with every duplicate; such files are now let go when the project is next opened, and are gone from the package at its next save.",
            "A long export no longer holds on to memory from every frame until it ends.",
            "Files made to break Twine, or damaged by hand or by another tool, are read safely. An SVG can no longer slip past the two checks made before it is read (an entity hidden behind a quoted bracket, which could grow a few hundred bytes into gigabytes, and nesting hidden behind stray closing tags, which stopped the app); a clip path of thousands of shapes used by thousands of elements, and a paint made of thousands of fallbacks, are held to the reader's limits.",
            "A project file with two layers or two actions sharing an id is mended as it opens (edits to one used to land on the other, and dragging such a bar stopped the app), as are a scene of no length, an absurd frame rate, and a sound or group marked as a mask. A project whose document is a link or a folder is refused with a message, and a layer named with an enormous number no longer stops the next layer being named.",
            "Moving a folder to the Trash from the home screen asks first when the folder holds anything that is not a Twine project, and says how much: any ordinary folder in the projects folder shows as one of Twine's, and one click sent it and everything in it to the Trash.",
        ], misc: [
            "Every icon-only control has a name for VoiceOver (its tooltip's words), the anchor's nine points have tooltips, and layer rows and home screen cards can be pressed through accessibility.",
            "The shortcuts card lists what it left out (the arrow keys in number fields and dragging across them, pinch to zoom, Select All, Delete, Return to finish a path or a crop, clicks in the layers panel) and says which keys are for Design or Animate only. While it is up, keys no longer act on the canvas behind it.",
            "Every gap, line weight and small icon size in the views now comes from the theme, as colours and corners already did; nothing looks different.",
            "A build made straight from Xcode carries the same version number as one made by the build script; it used to say 1.",
            "Settings is in the Twine menu (⌘,). File > Duplicate is named Duplicate Project, and Home is greyed out on the home screen.",
            "A new, empty project opens in Design, where the drawing tools are; a project with layers still opens in Animate.",
            "⌘W in a project closes the project and goes Home (File > Close Project), where it used to quit Twine. On the home screen it closes the window, which quits, as the red button does.",
            "The Export button's tooltip names the folder it saves to when one is set in Settings, the finished file's name shows beside Show in Finder, and sizes that are greyed out say Over 4K.",
            "An empty home screen shows a New Project tile where the first card will go.",
            "Tooltips for the same thing read the same in Design and Animate (the link buttons, Replace…, showing and hiding an effect).",
            "In Animate, a selected layer's first section is Add to Layer (New Action and Select Preset, each half the panel wide, as they were), with Templates in a section of its own below it.",
            "Templates have their own icon in the layers panel, the designer's, in place of the frame icon.",
            "Every icon that was a stand-in of ours is now a Hugeicons icon, the set the designer's own come from, so they all share one hand: the actions' icons in the New Action menu, Effects and the timeline (Move, Scale, Resize, Opacity, Colour, Stroke, Trim, Dashes, Depth, Camera, Bend, Counter, Change Text, Letter Spacing, Line Height, Stagger and Template), the presets, the swap button, the angular gradient fill, the down arrow, and the folder, search, export and delete icons. In Settings, the AI apps card shows the MCP logo and Claude Code the Claude logo.",
            "Titles are set in AA Bridge Slab, the designer's own typeface (built from Montagu Slab): the home screen, Settings, onboarding, Version History, New from Template and the export panel's name in its Light weight, and the export's counting percentage in Extra Light. Each size uses AA Bridge Slab's own cut for that size, finer at large sizes. The Figma plugin's copying percentage is AA Bridge Slab too, its digits each in a box of one width so the number keeps still as it counts.",
        ]),
        .init(date: "1 October 2026", title: "Large projects", features: [
            "Gradients take as many colour stops as you like, as in Figma. The Fill section shows the gradient as a bar with a marker for each stop: click the bar to add a stop in the colour already there, drag a marker to move it, and type its place beside the bar. Each stop has its own row with its colour, hex and opacity, and a button to remove it. Colour and Stroke actions edit their gradients the same way.",
            "Gradient handles on the canvas. Select a layer with a gradient in Design and its line shows on the layer, over its own handles: drag its ends to turn and stretch it (Shift keeps it to steps of 15°), drag the line to move it, drag a stop's dot to slide the stop, and click the line to add a stop there. Delete removes the picked stop; Escape hides the line until you select again. A radial or angular gradient shows its circle, with a handle at its centre and one on its edge.",
            "Angular gradients, as in Figma: a fill or a Colour action can be Angular, its colours going a whole turn clockwise round its centre, starting where its edge handle points.",
            "Masks work as in Figma. Select layers and choose Use as Mask from the right-click menu (or ⌃⌘M): they go into a Mask group, the one at the back becoming the mask, and the layers in front of it show only where it draws. With one layer, it becomes a mask where it is. A mask's inspector has a Mask section whose button removes it. Masks in projects made before this become mask groups when the project opens; an inverted mask is no longer inverted, as Figma has no such mask.",
            "Angular gradients copied from Figma with the Twine plugin come in as Twine's own angular gradients, which you can edit, rather than as pictures.",
            "Moving dashes: a Dashes action sets a dashed or dotted stroke's dashes travelling along the line, at a speed you set and either way, from the playhead to the end of the scene unless you shorten its bar (Linear keeps the flow steady). Follow trim makes them travel the way the trim draws the line, each part towards its growing end.",
            "Trim works by direction now: Start to End, End to Start, Both Ends to Middle or Middle to Both Ends, and how much of the line is drawn, in the stroke's settings and in the Trim action (From and To amounts), in place of the start and end numbers. Older projects keep their trims, read as the nearest of these.",
            "Dotted lines: a stroke's Style is Solid, Dashed or Dotted. Dots are round, the Gap the clear space between them.",
            "Info on a project's right-click menu on the home screen: a card with when it was made and last saved, its size on disk and folder, the composition's size, length and frame rate, how many layers it has of each kind, and how many actions, presets and scenes are on its timeline, with where the last action ends. An open project's card counts its unsaved changes too.",
            "Settings, at the foot of the home screen's sidebar where Version History was (which is now a button at the foot of Settings, beside the build number). Each kind of setting is a card of rows, each with its icon, laid out in three columns when the window has room and two when it is narrower. Change where projects are kept; what a new project starts with (its size, from Landscape, Portrait, Square or 4K or typed, frame rate, length and background); how far the arrow keys nudge, with and without Shift; the easing and length a new action takes; whether times show as frames; whether sound plays while editing; and whether exports ask where to go or go straight into a folder, and are shown in the Finder when done. Each change is kept at once.",
            "Show Sound at the Bottom, on the timeline's right-click menu beside Show Times as Frames: every sound layer's rows move to the foot of the timeline, under everything that draws, keeping their own order, so new actions on other layers go above them. Rows in a scene stay with their scene. While it is on, dragging a row reorders it only among its own kind. Twine remembers the choice.",
            "Page Curl, a new preset in a new Flip group: the layer curls away from a corner like a page of Apple Books, as the pictures turn in Flip's onboarding, showing what is under it, with the back of the page in a lighter shade of the layer's colour and a shadow travelling with the fold. Out curls it off, In lays it down; pick the corner it lifts from in its settings. Half a second, eased in and out as Flip's is, and the same on the canvas and in exports.",
            "Page Turn, beside it in the Flip group: the layer swings on one edge like a page on its spine, the free edge lifting towards you until it is edge-on (Out), or coming down from the far side (In), as the onboarding's pages do. Pick the edge it hinges on in its settings.",
            "A card saying \"Opening\" with the project's name, and a turning ring, shows in the middle of the window while a large project opens, however it is opened (the home screen, the Finder, Open Recent). It keeps turning while Twine builds the editor, and appears only when opening takes longer than a moment, so small projects show nothing.",
            "A deeper blue (#217FD8, from #4C9FEF) for everything that marks what is selected or in hand: the selection on the canvas, selected rows, the tool in hand, the main buttons, and the Figma plugin's panel.",
            "The onboarding's first page shows a looping video of Twine at work in place of its placeholder. The folder page has its own video, of the folder with your chosen folder's name under it: a second after the page turns over, papers go into the folder, and it stays on its last frame. Choosing a different folder plays it again.",
            "Animate is Twine's main mode: a project opens in it, and it is now the left of the switch at the top of the inspector, with Design on the right. The View menu lists them in the same order.",
            "Every row of tabs glides as the tool bar does: the mode switch, a fill's Solid, Linear, Radial and Image, a stroke's Style, Caps and Joins, a preset's direction, corner and In or Out, and the rest. A highlight slides from option to option under the pointer, and the chosen grey slides across to the one you pick.",
            "Paste pictures straight from the clipboard. A screenshot copied with ⌃⇧⌘4, a picture copied in a browser, or a layer copied as PNG in Figma comes in with ⌘V as a picture layer, as if it were imported; the same picture pasted twice is stored once. Files copied in the Finder paste too: pictures, video, sound and SVG drawings come in as they would from File > Import.",
            "The home screen's window no longer grows with every folder. When there are more folders than fit, the sidebar's list scrolls, with a divider and Settings always at its foot, and the window keeps whatever size you give it.",
            "The window can no longer be made too small to work in: its smallest is now 1200 by 760, on the home screen and in a project alike. It could be dragged to half the width, squashing the panels and the timeline; a window left smaller than that grows to it.",
            "Resize from anywhere along a side, as in Figma: press on a selected layer's edge, not only its middle handle, and drag it out or in. The pointer shows which way it goes. A layer too thin to grab inside still moves when dragged.",
            "Gradient handles take the designer's all-direction pointer: over a gradient's ends, its oval handle, its stops and its line, and while dragging them.",
            "A new app icon, the designer's.",
            "Draw and shape things in Animate too. The tool keys work there (R, O, L, Y, S for shapes, F for a frame, P for the pen, T for text; there is no tool bar in Animate, so Escape puts a tool away), drawing where you click, into frames as they are at the playhead. A selected layer shows its handles in Animate as well: resize and turn it where it is at the playhead, and its animation follows, so a Rotate or Resize action's end turns or grows with it. Double-click a text to retype it, and Option-drag to copy layers with their actions. Editing a shape's points, cropping pictures and moving the anchor stay in Design.",
            "Dragging a number no longer stops at the edge of the screen. While you drag, the pointer goes on past the edge and comes back in from the other side, as in Figma, so one drag can change a number by as much as you like; let go and the pointer is where you left it.",
            "Every fill and every stroke in the inspector, as effects already were. The Fill and Stroke sections list each one, the one on top first, each under its own name row with a button to remove it; + in the section's header adds another on top. Each has its own colour or gradient, show and hide, and for strokes alignment, width and settings. Layers copied from Figma with several fills or strokes can now be edited whole.",
            "The sound while you play is kept under full scale as an export's is, so loud overlapping clips no longer crackle or distort in the editor or the export panel's preview. What you hear while editing is now exactly what an export writes: the same mix, the same fades, the same limiter.",
            "Copy Style and Paste Style, as Figma's Copy and Paste Properties (⌥⌘C and ⌥⌘V, in the Edit menu and a layer's right-click menu in Design). Copy a layer's style and paste it onto any number of selected layers: its opacity, blend mode, shadows and blurs, fills and strokes, and for text its font, weight, size, alignment, spacing, colour and stroke, never its words. A shape's colour and stroke paste onto text, and a text's onto a shape.",
            "Radial gradients can be ovals, as in Figma. A radial gradient's line on the canvas has a third handle, across from the end: drag it in or out to squash or stretch the circle into an oval, and turn the line to turn the oval with it. It works for a layer's fill or stroke in Design and for a Colour or Stroke action's gradient in Animate, where an oval blends into another as the action plays. Oval radial gradients copied from Figma, and radial gradients in SVG files that are wider than they are tall, now come in as ovals rather than circles.",
            "Copy Easing and Paste Easing are now ⇧⌘C and ⇧⌘V, so ⌥⌘C and ⌥⌘V can copy and paste style as in Figma.",
            "Two more easings, Ease out back and Ease in back, at the end of the easing card before Linear. Ease out back passes the end and comes back onto it; Ease in back pulls back below the start, then goes. Their curves are 0.45, 1.45, 0.8, 1 and 0.3, -0.05, 0.7, -0.5, and Intensity makes them pull further or less.",
            "An Inner Shadow action, under Style, for shapes and frames: it animates the layer's first inner shadow (colour, offset, blur and spread), or brings one in from nothing when the layer has none.",
            "The Stroke action works on text with a stroke: its width and colour animate as a shape's do.",
            "Gradients in Animate have their handles on the canvas. Select a Colour or Stroke action that ends on a gradient and its line shows on the layer as it is when the action ends: drag the ends to turn and stretch the gradient it ends on, drag the line to move it, slide or add stops, as in Design. Grabbing it takes the playhead to the action's end, so you see what you set. When only the starting value is a gradient, the line sets that, at the action's start.",
            "Copy a scene onto another layer. Click a scene's row, copy, select another layer and paste: the scene's actions go onto that layer at the same times, each making its motion from where the new layer stands, as a scene of their own called \"Scene 1 copy\". Pasted onto several layers, each gets its own. Duplicating a whole scene, or a layer whose actions make a whole scene, also makes a new scene; copies of only some of a scene's actions still join it.",
            "Search with ⌘K, on the home screen and in a project. On the home screen it finds projects by name (Return opens one; Tab shows Rename, Duplicate, Info, Show in Finder, Move to a folder and Move to Trash), folders, New Folder and Settings. In a project it finds the actions and presets the selection can take (Fade In and Fade Out each by name), the tools, the timeline's own commands, every menu command that can be used at that moment with its shortcut, and layers and scenes by name. Type a value to use it directly: `opacity 50`, `w 400`, `x 120`, `rotate 45`, `scale 150`, `radius 8` or `length 6s` set the selected layers or the scene, and `2.5s` or `f120` move the playhead. What you chose lately comes first.",
            "Corner radius on every shape with corners, as in Figma: polygons have a Radius field beside their sides, and paths one too. Double-click a shape to edit its points, pick one or several, and the Radius field rounds just those corners, showing the largest dimmed when they differ. A rectangle keeps its four corners; a polygon or star becomes a path once its points differ. The outline you edit shows the rounding, with each point at the corner it rounds, and rounded shapes keep their corners when they turn into paths. The Corner Radius action works on polygons too, and a Path action carries each point's radius along, so corners can round and sharpen as it plays.",
        ], fixes: [
            "Rounded corners copied from Figma with the Twine plugin come in rounded. A vector's rounded points arrived sharp, since Figma keeps their radius apart from the outline the plugin copied; they now come in carrying their radius, which you can change point by point. Rounded polygons come in as polygons with their radius, rather than as a flattened outline.",
            "A menu opened from inside a card, such as the Trim menu in the stroke's settings, opens over the card and leaves it up, rather than closing it.",
            "The playhead's time and the ruler's numbers no longer spill over the play controls when the timeline is scrolled or the playhead is near the start: the ruler keeps to its own area, and the time stays whole at either end while the playhead is in view.",
            "Opening a project with text is far quicker on a Mac with many fonts. Each new text style asked macOS for the list of every installed font, about a tenth of a second each time; the list is now kept until fonts are added or removed. A large project of 316 texts in 16 styles opens in 0.8 s, from 2.6 s, and selecting text no longer waits on it either.",
            "Very large projects are far quicker. In a project of 5,000 layers with 550 actions, playback runs at a full 60 frames a second (it was 25), scrubbing keeps up (8 ms a step, from 105), dragging a layer takes about 25 ms a step (from 50), and each edit is applied in under 2 ms. Twine now keeps everything no action moves as it was worked out last time, rather than working all of it out again every frame.",
            "Pressing on the canvas in a project with thousands of layers no longer freezes Twine for several seconds before a drag starts. Lining up the snapping guides looked up every layer's groups by searching the whole project, once per layer.",
            "Pointing at and clicking layers stays quick in a project with thousands of layers. Each layer under the pointer was checked for a locked group by searching the whole project.",
            "Saving a very large project no longer pauses Twine for half a second after each edit. Its picture on the home screen is drawn as the project closes, rather than with every save.",
            "Projects with more than 512 texts no longer lay all their text out again on every edit and frame.",
            "Playback no longer stutters while a large group moves with motion blur. Each of the blur's eight copies drew every layer in the group again, so a group of 500 layers was 4,000 layers a frame and slowed the whole Mac; the group is now drawn once and its copies made from that picture. In a project whose screens slide in with motion blur, the slowest frames draw in about 50 ms, from 400.",
            "Shift-dragging a selected layer moves it straight across or straight up and down, as in Figma. Shift took the layer out of the selection as soon as it was pressed, so there was nothing left to drag; now it leaves the selection only when Shift-clicked without dragging.",
            "A project from someone else can no longer reach files outside itself. A picture or video in a project is found by its file name, and a name with a path in it, or a file that was a link elsewhere on the Mac, made Twine show that outside file and copy it into the project when saving. Such a picture now shows grey, and nothing outside the project is read or copied.",
            "A damaged or hand-edited project no longer stops Twine as it opens. Numbers far past anything Twine makes, such as a Volume fade billions of years long, a star with a trillion points or an enormous type size, are brought back to the largest Twine allows as the file is read.",
            "SVG files and Figma pastes made to stall Twine are refused, rather than freezing it or filling the memory: an SVG saved in UTF-16 could hide entities that grow a few bytes into gigabytes, and a small one could make macOS's drawing of its text repeat its definitions for hours. Each picture drawn for an SVG now carries only the definitions it uses, and the drawing for one import or paste is held to a limit.",
            "A Figma paste with numbers far past anything Figma makes, such as an enormous type size, no longer stops Twine; they are held to the same limits as a project file, as are layers and actions pasted from Twine's own copy. Pictures over 16,384 pixels a side or 100 million pixels inside an SVG or a paste are left out.",
            "Importing a WebM that is really something else is refused with a note, rather than handed to ffmpeg to work out: a file named .webm that was a list of other files made ffmpeg read those into the movie, which the project then kept.",
            "Very large pictures are safe to import. Over 16,384 pixels a side or 100 million pixels, a picture is shown at that size, so a big photo still comes in; past 400 million pixels or 65,535 a side it is refused with a note, since even shrinking it as it opens takes seconds and gigabytes. Projects that already hold one show it the same way.",
        ], misc: [
            "Twine runs with macOS's hardened runtime, so other programs on the Mac cannot slip their code into it or attach to it while it runs.",
            "The test tools' driver can no longer end up in the app by being left in: it is built only into the separate test copy, and building the app refuses while it is in place.",
            "The picture at the top of a project's Info card fills the card's width at its own shape, rather than shrinking to a fixed height with space at its sides; a tall one is cut to a square, as on the home screen's cards.",
            "Settings' cards lie flat on the page, with no shadow under them.",
            "Cancel in the export window is a plain grey button while an export runs, rather than blue: it is not the thing the window is for.",
            "Twine builds with Xcode 27, whose stricter checks needed a few small changes inside; nothing you use changed.",
            "The Figma plugin has its new plugin id (1688993758222572916).",
            "The small icon buttons in the panels (the width and height link, the scale link, the corners button, and the add and remove buttons) are drawn in the same grey as the other controls, not the dim grey that reads as switched off. Only a button that cannot be used is dimmed.",
            "Twine's code is under the MIT License.",
        ]),
        .init(date: "30 September 2026", title: "Scenes and GIFs", features: [
            "Scenes on the timeline. Pick actions from any layers and choose Group into Scene (in the inspector, or the timeline's right-click menu): they gather under a row with the scene's name, how long it runs and a deep blue bar across its whole span. Drag that bar to move everything in the scene together, or drag its ends to stretch or squeeze it all in proportion. A scene folds with its chevron; double-click its name to rename it there, or use Rename Scene… on the right-click menu, beside Ungroup Scene. Duplicating or pasting an action in a scene, or a layer with actions in one, puts the copies in the same scene. Scenes are saved with the project.",
            "GIF and WebM exports. GIF (animated) is for Slack, Notion and prototypes: silent, at most 50 frames a second, each frame with its own colours, flat colour kept exact and gradients finely dithered; on an opaque background only what changes is stored, so a 5-second 4K GIF of shapes moving came out at 630 KB. WebM (VP9) keeps transparency and sound, and is made by the ffmpeg installed on this Mac.",
            "Fold the timeline by layer. A layer with more than one action has a chevron on its first row: click it to gather all its rows into one, its bars side by side, which still click, move and trim. Clicking the folded row's name selects all its actions. Fold All Layers and Unfold All Layers are on the timeline's right-click menu, and adding an action to a folded layer opens it.",
            "Document colours. The colour picker shows the colours the project already uses, most used first, as swatches under the hex. A click takes one.",
            "Search in the preset picker. It opens ready to type: \"slide\" or \"blur\" narrows the tiles to the presets named so (their Out names and groups count too), and Return adds the first.",
            "New Project on the home screen, or ⌘N there, makes the project in the folder you are looking at.",
        ], fixes: [
            "The colour picker follows a colour taken from the eyedropper or typed as a hex: its square and bars stayed on the colour it opened with.",
            "Duplicating or pasting a layer keeps motion blur on its actions. It was switched off on the copies.",
        ], misc: [
            "Where \"scene\" meant the whole animation, it now says so: the export range is Whole animation or Part of the animation.",
            "The project's name at the top of the export window is smaller, 24 points rather than 32.",
        ]),
        .init(date: "30 September 2026", title: "Motion blur", features: [
            "Motion blur on actions. Any action or preset that moves, scales, turns, skews or tilts a layer has a Motion blur switch under Easing. While it plays, the layer smears along its movement, as a camera's shutter does.",
            "Amount sets how long the shutter stays open: 50% is a 180° shutter, 100% a whole frame.",
            "Only what that action moves smears; anything else the layer does at the same time stays sharp. Text presets that move letter by letter blur each letter by its own motion.",
            "Swap Preset. With a preset selected, Swap Preset puts another in its place. The bar keeps when it starts and takes the new preset's name, easing and length unless you had changed them.",
            "Copy actions from one layer onto another. Copy bars in the timeline (Command-C, or Cut and Copy on a bar's right-click menu), then paste onto another layer with Command-V, Paste on a timeline row's right-click menu, or Paste Action on a layer's right-click menu. Each lands at the playhead on a row just under that layer's others, with the same length, easing and settings, and makes the same motion from where the new layer stands: a Move to a spot travels as far the same way.",
            "Duplicate in the timeline, from the right-click menu or Command-D. The copy goes on the row just below its original, starting where the original ends, and is selected.",
            "The export's percentage counts like an odometer: each digit that changes rolls, and the percent sign stays still. It never shows more than 100%, nor a number it never reached on the way (it could flash 109% just before 100%).",
            "Importing shows how it is going. When a picture, video or sound takes more than a moment to come in, a note at the top says so with a loader, and a WebM's conversion shows how far it has got. Once done, the note says so for three seconds before it goes.",
            "Arrow keys in number fields, as in Figma. With a field clicked into, Up and Down change its number by one (a tenth of a second for times), and by eight with Shift.",
            "An action's Start and Duration (which was Length) have their names above their fields, so the numbers are never cut off.",
            "A plainer tool bar. The tools sit straight on the bar without the darker tray behind them, the hover highlight slides from tool to tool as the pointer moves along the bar, and the blue of the tool in hand slides to the next tool picked, by a click or its key.",
        ], fixes: [
            "Presets copied in the timeline paste onto other layers too. Before, only ordinary actions did.",
            "Delete in a layer's right-click menu deletes it at once. After a click in the timeline it deleted the selected actions instead, often none, so it took several tries. Clicking a layer in the layers panel also makes Delete, Duplicate and Copy act on layers again.",
            "Renaming the project above the layers panel shows the new name at once. It used to go back to the old name for a few seconds while the file was moved.",
            "In exports, a light layer no longer turns white while it blurs. Exports draw each moment across the shutter in full and average them exactly, so groups, masks and blend modes inside a blurring layer look right too.",
            "A layer with motion blur no longer flashes somewhere else for a frame where its motion jumps, as when a Move starts from a From of its own, or where it turns out of edge-on. Those frames are drawn sharp.",
            "Once its blur ends, a layer is drawn exactly as it was before it blurred.",
            "Playing a project with many sound clips no longer stutters. With a dozen clicks and sounds, asking the sound player where it was held up every frame for most of a second, so playback ran at two frames a second and the sound kept restarting. It now plays at a full 60, with the sound within a hundredth of a second of the playhead.",
            "The tool bar's hover highlight slides as smoothly right to left as left to right. Going leftwards it could stick to the tool just left.",
            "Duplicating a sound's bar in the timeline no longer crashes or freezes Twine. A copy that landed out of view sent its waveform drawing into a loop that never ended, or, before that, a place in the sound too large to count; a bar out of view now draws no waveform.",
        ], misc: [
            "The close buttons on the Keyboard Shortcuts and Version History cards sit as far in from the right as they sit down from the top, tucked into the corner.",
            "On the home screen, the build number beside Version History sits as far in from the right as the words do from the left.",
            "Version History breathes: more room between the lines of each point (about 155%), between points, between sections and their headings, and between builds.",
            "The canvas shows a lighter motion blur as you play and scrub; exports draw it at full quality, so frames with motion blur take longer to export.",
            "An action switched off in the timeline always shows its crossed-out eye, not only under the pointer, as a hidden layer does in the layers panel. Clicking it switches the action back on.",
            "Back to Presets and the plus beside an action's name are gone. New Action and Select Preset stay at the foot of the inspector.",
        ]),
        .init(date: "29 September 2026", title: "Steadier and safer", features: [
            "Onboarding. The first time Twine opens, a card introduces it in three pages, as Flip's does: what Twine is, where it keeps your projects, and five things it does. The pages turn like the leaves of a book. The pictures are placeholders for now, ready to be swapped for videos.",
            "The second page chooses the folder Twine keeps projects in. Projects already made stay where they are. Help > Show Onboarding brings it back; Escape leaves it at any page and Return turns the page.",
            "Swap From and To. An action's To row has a button that swaps its From and To, so it plays backwards: a Resize from 300 to 360 becomes one from 360 to 300. An empty From is filled in with where the layer would have started. It works for every action with a start and an end, and a curved Move runs its same path the other way.",
            "Hover follows the shape. The layer under the pointer is outlined in the selection's thin blue line, following its own shape (a circle's circle, a star's points, a frame's rounded corners), as in Figma. Text and groups still show their box.",
            "Double-clicking a layer in the layers panel renames it, as in Figma.",
            "Volume in Animate. A selected sound or video with sound shows its Sound section, the volume slider, over its actions, and under the fields when its Play bar is selected. It is the same level as in Design, the one every Volume action starts from. The mute button is gone in both modes; a sound muted before comes back as soon as its slider is moved.",
            "A real typewriter. Typewriter puts each letter on at once, one after another, rather than fading them up, spread evenly across the bar so its length sets how fast it types. It has an Out, which takes the letters away one at a time, and typewriters added before this type too, as long as their settings were not changed.",
            "The Solid, Linear, Radial and Image choices for a fill are the designer's icons, with their names as tooltips, in the Fill section and wherever a colour or gradient is picked. Icons can draw some of their lines fainter, as the linear icon's dots fade across.",
        ], fixes: [
            "Blend modes now blend with the composition's background, as in Figma. Before, a layer over nothing but the background drew as Normal whatever its mode, on the canvas and in exports, so Overlay seemed to do nothing. Now Overlay or Screen over a white background turns white, and Multiply over it keeps the layer's own colour.",
            "Text inside a frame or group that is scaled up stays sharp, on the canvas and in exports. It was drawn at its own size and stretched, so a Figma frame scaled to 300% had soft words while its shapes stayed crisp.",
            "Numbers and hex codes sit centred in their fields, as the words in menus do. They were a pixel low, most visibly on screens that are not Retina.",
            "Duplicating, pasting or Option-dragging a layer keeps its blend mode and its width and height link.",
            "A layer and its mask duplicated or pasted together come out as a new pair: the copy is masked by the mask's copy, not the original. Ungrouping keeps the masks of layers outside the group that use a layer inside it.",
            "A layer taken out of a flipped group, by ungrouping or by dragging it out, stays exactly as it showed, turns and slants included.",
            "Changing something in the inspector while typing on the canvas is its own undo step, in the order it happened.",
            "Durations and action times are held to a day, so typing a huge number no longer crashes Twine.",
            "Saving after importing a large video no longer freezes Twine: an 844 MB clip took three seconds to save, and now takes a tenth of one.",
            "If a project can't be saved when you leave it, Twine says so and offers to try again, rather than closing it and losing the changes. A file that can't be kept in the project is named in a notice rather than dropped without a word.",
            "A damaged WebM can no longer leave its conversion stuck, and leaving a project stops a conversion still under way. An import still finishing when you leave a project no longer changes it after it has closed.",
            "Large SVGs and Figma pastes are read without freezing the app, and the home screen reads only projects saved since it last looked. The copies Twine makes of imported files are cleared away when the project closes, instead of piling up.",
            "Scenes with a mask play much faster: a thousand layers and one mask took 45 ms a frame to work out, and now take under 2 ms.",
            "An export that fails part way stops reading its sounds too, and can no longer wait for ever on a sound that will never finish. A video that fails to restart after a jump tries again on the next frame, rather than showing nothing.",
            "Shapes with pictures and inner shadows or background blur redraw less when nothing about them has changed, and texts stay laid out while a Counter runs. The home screen's thumbnails keep open only the current project's videos.",
        ], misc: [
            "The anchor picker beside rotation has no outline, just its nine points, with a little less room around them.",
            "Double-clicking a row or a bar in the timeline no longer renames the action. It selects it, as one click does.",
            "The Keyboard Shortcuts card lists Duplicate project, full screen and Command-click to add or take away an action in the timeline.",
        ]),
        .init(date: "28 September 2026", title: "Presets, text and easing", features: [
            "Presets you can see. In Animate, a selected layer shows two tiles, New Action and Select Preset. Select Preset opens every preset as a tile that plays it on a small square, so you can see what each does before picking it. Picking one adds it at the playhead and shows its settings.",
            "Presets in pairs. Fade, Slide, Scale, Rotate, Blur, Drop and Sound Fade are each one preset, with In and Out in its settings; their tiles play the way in, then the way out. New: Rotate Out and Drop Out. Turning a preset from In to Out renames its bar and gives it the Out version's length and easing, unless you changed them.",
            "The preset picker is in groups: Fade, Scale, Mask, Blur, Emphasis, Text and Sound. With text selected, the Text presets show first.",
            "New presets: Shrink, Twist, Move & Scale, Blur & Slide, Blur & Scale, and five Mask presets that reveal the layer inside its own box: Mask Reveal, Mask Center, Mask Resize, Mask & Slide and Mask Shrink. Scale is now called Grow and Rotate is Spin.",
            "On a text, any preset can move its letters, words or lines one by one: Apply to, Order (forward, backward, from the centre, from the edges or random) and Delay are in its settings. New text presets: Typewriter, Letters Rise, Letters Pop, Words Blur and Lines Reveal.",
            "A preset's From and To show arrows instead of Left, Right, Top and Bottom.",
            "The easing card. Easing is picked from a card of tiles beside the inspector, each showing its curve; under the pointer, a tile plays a small box moving with that easing. Picking a tile keeps the card open, and clicking the picked tile again shows its graph and an Intensity slider. Custom opens its graph straight away, with both handles to drag and its four numbers to type.",
            "New easings: Natural, Bounce, Impulse and Swing. Spring is now called Elastic, and the even-speed easing is called Linear rather than None. Every easing is the designer's own curve at the standard intensity of 50.",
            "Text in Fill and Stroke. The Text section is laid out afresh: the font, then weight and size, then left, centre and right alignment beside Auto or Fixed, with letter spacing and line height behind its settings button. Justify is no longer offered. A text's colour is its Fill, which can be hidden, and a text can have a Stroke round its letters: centred, inside or outside, with its corners in the stroke's settings. Words are typed on the canvas; the inspector no longer has a box for them.",
            "Show and Hide always count. A Show or Hide is kept whatever presets or other actions come before or after it. A layer shown before an In preset stays as designed until the preset starts, then plays it. A Show after a fade out brings the layer back to its opacity, and an In preset after a Hide shows the layer again as it plays. A Show hides nothing before it: to make a layer appear later, put a Hide at the start or use an In preset.",
            "Shift-click on the timeline selects every action between the last one you clicked and this one. With several actions selected, dragging the end of one of them lengthens or shortens them all by the same time.",
            "An action's settings end with New Action and Select Preset, two small buttons one over the other, so you can add another to the same layer straight away.",
            "Undo keeps the last 200 steps, and on very large projects drops the oldest sooner so it never takes more than about 512 MB.",
            "WebM videos can be imported, converted with the ffmpeg installed on this Mac. Transparency is kept.",
        ], fixes: [
            "Portrait videos from a phone no longer come in upside down.",
            "Exported sound never clips: loud clips that overlap are held just under full volume, and quieter sound is left exactly as it was. Every sound track in a file is heard, not only the first, and an export stops with a clear message naming any sound it cannot read, instead of making a movie without it.",
            "Pictures, videos and waveforms that no layer uses any more are let go from memory a second after you stop editing, so deleting a big picture gives its memory back. Undo brings it back from the project. Saving no longer reads every picture again to draw the project's thumbnail.",
            "Words typed on the canvas are kept when you go Home, open another project, close the window or quit before you finish typing. They were lost before.",
            "An SVG that refers to itself, nests or repeats past what any drawing needs, or holds numbers too large to draw is refused or read safely, rather than crashing Twine. An SVG can no longer pull a file from the Mac, or a web address, into the drawing.",
            "A Figma paste with extreme values reads safely too: stars and polygons keep at most 60 points, and anything placed impossibly far away is left out.",
            "Text presets set to letters, words or lines no longer drag slivers of the lines above and below along with each piece, which made text look doubled and glitchy. Letters that reach past their own box, such as an f or an italic's tail, are no longer cut off while they move.",
            "Pasting from Figma into an empty project no longer resizes the composition to fit. The copy comes in centred at its exact size, and the composition stays as you set it.",
            "On the timeline, a long layer name is cut short so the action's or preset's name always shows beside it.",
        ], misc: [
            "Every kind of action in the New Action menu, and every effect in the Effects section's add menu, shows its icon beside its name.",
            "The export's percentage moves the way a Counter with the Slide transition does: each number rises and fades away as the next rises in from below. It is set in the display face's thinnest weight.",
            "On the timeline a Show is drawn as a dot and a Hide as a square. The play controls are smaller and further apart, turn white under the pointer, and Loop shows it is on in grey rather than blue.",
            "Waveforms show every sound track in a file.",
            "Clicking a hex field selects its digits, so typing or pasting replaces them straight away. A short hex code fills out the rest: 0 becomes 000000, 1a becomes 1A1A1A and abc becomes AABBCC.",
            "An empty section, such as Stroke, Effects or Mask with nothing added, has its name centred between its lines. The last section in the layer inspector has a line under it too.",
            "Add Action and Add Preset no longer grey out when a sound is selected along with other layers: they offer what the other layers share, each gets its own bar at the playhead, and the sound is left as it is.",
        ]),
        .init(date: "28 September 2026", title: "A new inspector", features: [
            "The layer inspector is in sections: Position (alignment, X and Y, rotation and the anchor), Layout (width and height with the proportions link between them, scale, corners and Clip content) and Appearance (blend mode and opacity side by side). Several selected layers can share a blend mode as well as an opacity.",
            "Position like Figma: the alignment buttons sit in two trays, left to right and top to bottom, and distributing is in a menu from the button beside them. Scale always shows both ways, SX and SY, with its own link between them.",
            "The link between width and height is its own setting, off for new layers: when on, typing one changes the other, and resizing on the canvas keeps the proportions too.",
            "Drag across any number field to change it, as in Figma: positions, sizes, scale, corner radius, angles, percentages, an action's From, To and By, and the rest. Shift moves ten times as fast, Option a tenth as fast, and each drag undoes in one step. A click still lets you type, with the number selected.",
            "An action's From, To and By have their names above the fields, so the fields take the whole width and long numbers show in full. To or By is chosen from a small menu on the row's name.",
            "A curved Move can Rotate along path, turning the layer as the path turns, from its own angle.",
            "The anchor is picked from nine points, the corners, the middles of the edges and the centre, beside rotation.",
            "A selected shape shows its own outline in blue on the canvas, so you can see its shape even when it is blurred or faded.",
            "Stroke shows its alignment as a menu with the width beside it; trim, ends, corners and dashes are in a card from the settings button next to them. Skew and Tilt moved into Effects, added from its + menu, and every effect shows an icon for what it is.",
            "The inspector's grid. Every row stops at the same edge, with a column at the right for the button that acts on that row: the links, the corners button, show and hide, the stroke's settings, distribute, and in Animate the links and the button that empties a starting value. Section headers only add or remove. An ellipse's start, sweep and inner ratio are one joined field, as in Figma, with the sweep as a share of a full turn.",
            "The field you are typing in has a thin blue outline, and units such as px, % and ° sit fixed at the end of each field.",
            "New icons. Every icon in the app is the designer's own: the tools, the layers panel, the inspector, the effects, presets and the timeline's playback buttons. The fields for each corner's radius show a drawing of their corner instead of TL, TR, BL and BR.",
        ], misc: [
            "A quieter inspector: it no longer uses blue. The chosen tab in a row of choices is a lighter grey, switches that are on sit in the same grey, and the easing curve is drawn in white. Blue is kept for the selection on the canvas, the layers panel and the Export button.",
            "Icon lines are drawn at 1.6 points on the tools and playback buttons, and in the same proportion at every other size.",
            "Every button at the right of the inspector lines up with the sections' add and remove buttons, and the fields grew a little to keep the same gap before them.",
        ]),
        .init(date: "28 September 2026", title: "One bar per preset, skew and tilt", features: [
            "One bar per preset. A preset goes on as one bar in the timeline, as in Jitter. Click it to set everything it offers in the inspector: its timing and easing, and settings such as where a slide comes from, how far it travels, how big a pop starts and whether it fades. Dragging a preset bar's ends stretches the whole preset, fades and all.",
            "Slide In and Slide Out are one preset each, with a From or To choice of left, right, top or bottom.",
            "Right-click a preset bar in the timeline and choose Split into Actions to edit its parts one by one. Presets added before this stay as separate actions.",
            "New Skew and Tilt actions: Skew slants a layer each way, and Tilt turns it in depth, back and forth or side to side, seen in perspective, with a Depth setting for how strong the perspective looks. Half a turn shows its back.",
            "Layers can be designed skewed or tilted too: Skew and Tilt fields under rotation, which the actions animate from. Skewed and tilted layers export exactly as they show, their outline on the canvas follows their shape, and clicks land on what is drawn. A tilted layer shows no resize handles; set its size in the inspector.",
            "Magnetic timeline. Moving or trimming a bar lines it up softly with the start or end of bars on the rows you can see, the playhead and the scene's start and end. A guide line shows what it lined up with, the trackpad gives a small bump as it catches, and it holds gently until pulled a little further. Hold ⌘ to move a bar freely; the canvas's Snapping switch turns timeline snapping off too.",
            "Right-click (or Control-click) a layer on the canvas for the same menu as the layers panel: rename, duplicate, group, frame, ungroup, solo, lock, hide and delete. Right-click empty canvas to paste. Escape closes the menu.",
            "⌘⌫ ungroups groups and frames, as in Figma, alongside ⇧⌘G. It no longer deletes the selection.",
            "A sound or video and its Play bar go together: deleting the last Play bar in the timeline deletes the layer too, and a project with a sound or video missing its bar gets one back when it opens.",
            "Figma pastes. Layers skewed in Figma paste in as editable Twine layers, slanted exactly as in Figma, instead of pictures: shapes, frames with everything inside them, vectors and text.",
            "A Figma frame whose background is a picture pastes in with the picture as its own layer, Background, at the bottom of the frame, so it shows in the layers panel and can be selected, replaced and animated. Pictures stacked on one layer in Figma come in as the top one only, which keeps copies and projects smaller.",
            "The Fill section shows and edits a layer's top fill, the one you see, and the Colour action changes that one too.",
            "The Figma plugin looks like Twine: a dark panel with a picture of what is selected, its size and how many layers it holds, and a blue Copy button. While it copies, the percentage and a progress bar show in the preview, and a check shows in its corner once copied.",
            "The old name is gone: the projects folder is now Twine Creations in Documents, moved there with everything in it the first time this build opens, and settings carry over. Projects ending in .emotion are no longer opened; none were left.",
        ], fixes: [
            "The Figma plugin's percentage no longer steps back while it copies pictures.",
        ], misc: [
            "Playback works out each frame about a tenth faster.",
        ]),
        .init(date: "27 September 2026", title: "Ready for Figma", features: [
            "Pictures are fills, as in Figma: an imported picture is a rectangle filled with it, so it can have rounded corners, a stroke and shadows, and any shape can be filled with a picture by choosing Image under Fill. Pictures in older projects become picture-filled rectangles when opened, looking just as they did, with their actions and masks kept.",
            "Choose how the picture fills its shape: Fill covers it, Fit shows the whole picture, Crop places it by hand, and Tile repeats it at a scale. The turn button beside the choice turns it a quarter at a time, and a picture has its own opacity.",
            "Double-click a picture, or choose Crop, to crop it on the canvas: the rest of the picture shows faintly, drag it to move it, drag its corners to scale it, and drag the layer's handles to show more or less of it. Escape or a click away finishes.",
            "Replace, under the picture in Design, swaps in another picture and keeps the layer, its size and every action on it. Videos have Replace too, and a Fill or Fit choice for a clip of another shape; a play that would run past a shorter clip's end starts earlier in it.",
            "Frames, as in Figma: the Frame tool (F) draws a white frame that clips what spills over its edges, and takes in the layers it is drawn around. Arrange > Frame Selection (⌥⌘G) puts the selection in a frame.",
            "A frame has its own fill, stroke, corner radius, shadows and blurs, with its fill behind what it holds and its stroke in front. It clips to its rounded corners, and resizing it changes its size rather than stretching what is inside. Shapes, frames and text drawn inside a frame go into it, and frames take Colour, Stroke, Corner Radius and Resize actions, like rectangles.",
            "Double-clicking goes one level into a group or frame at a time, and once inside, clicks and drags stay at that level. Dragging layers into or out of a group or frame in the layers panel keeps them where they are on the canvas, with their actions.",
            "Every layer has a blend mode, under Opacity in Design: Figma's full list, from Multiply and Screen to Overlay, Difference and Luminosity. A group or frame left at Normal lets what is inside it blend through, as Figma's Pass Through does.",
            "Inner shadows, from the Effects menu on shapes and frames: a shadow cast inward from the edge, with its offset, blur, spread and colour.",
            "Shapes and frames draw every drop shadow they have, not only the first, as Figma cards often stack two. Their shadows never show through a see-through fill, and are as faint as the fill is, as in Figma.",
            "SVG import. Import an SVG file (File > Import, or drop it on the canvas) and it comes in as layers you can edit, in a frame named after the file: shapes, groups, colours, gradients, strokes, clip paths and masks, pictures inside it, and holes in shapes. Rectangles and circles stay rectangles and ellipses where they can; other outlines become paths whose points can be edited.",
            "Figma's exported shadows and blurs come in as Twine's own effects. Text, and anything else Twine cannot edit, comes in as a sharp picture of itself, in its place. An SVG larger than the composition is shrunk to fit.",
            "Paste from Figma. A Twine plugin for Figma (in the FigmaPlugin folder): select a frame or layers, press Copy, then paste in Twine with ⌘V. Frames, groups, shapes, vectors, pictures, gradients, strokes, shadows, blurs, blend modes and masks come in as editable Twine layers; text in one style comes in as Twine text, and anything Twine cannot hold comes in as a sharp picture Figma drew. It comes in centred at its exact size.",
            "A note over the canvas says which fonts are not installed (a stand-in shows until they are) and what had to be left out.",
        ], fixes: [
            "Sound no longer stutters as playback starts: it starts exactly with the playhead instead of catching up in little jumps. Sound comes back on the next loop when it ran out before the end of the scene, and no longer jumps on every frame after it ends.",
            "A group that clips keeps its shadow, and grouping a layer that masks another keeps the mask.",
        ], misc: [
            "A selected layer shows only its box and handles, and the outline under the pointer is just a line, with no light wash over the layer.",
            "Exported frames are about a fifth quicker to draw.",
        ]),
        .init(date: "27 September 2026", title: "Twine", features: [
            "The app is now called Twine, with a new icon: in the Dock, in Finder, in the menus and on the home screen. New projects end in .twine, shown in Finder as Twine projects.",
            "Twine is one window. Opening a project turns the home screen into the editor, and the Home button (or ⇧⌘H) saves the project and turns it back, with a short fade either way. One project is open at a time: opening another, from the home screen or the Finder, saves the first and takes its place. Closing the window quits Twine.",
            "Folders on the home screen, down the left under All Projects. + makes one and names it; right-click a folder to rename it, show it in Finder or move it to the Trash with its projects. Drag a project card onto a folder to put it in, or onto All Projects to take it out, or right-click a card and choose a folder under Move to. Folders are real folders inside the projects folder, so the Finder shows the same.",
            "The home screen looks like re-Flip's: plain rows down the sidebar, and a dim New Folder row under the folders, which you click and type the new folder's name into. Project cards have a bigger thumbnail, keeping the picture's own shape with nothing filling its sides, sit on the background until the pointer is over them, and show the date without the time.",
        ], misc: [
            "Projects kept their old ending and folder for this build, so everything made so far opened as before, and every setting was kept.",
        ]),
        .init(date: "27 September 2026", title: "Pen, volume and the export panel", features: [
            "The Pen (P) is back in the toolbar. Click to place points, drag to pull out curve handles, and click the first point to close the shape; Escape or Return leaves it open, as a line. The pointer shows when a click will add a point to a line, move a point, or join onto an end.",
            "Double-click a shape, or press Return, to edit its points as in Figma: pick them by clicking or with a box, drag points, handles or segments, ⌘-click to make a point sharp or smooth, ⌘-drag to pull out handles, Option-drag to move one handle alone, and Delete to take points out. Rectangles, ellipses, lines, polygons and stars turn into paths when their points change. Resizing a path stretches it, in Design and with a Resize action.",
            "A new Path action, under Shape in Animate, morphs a path into a new shape: select it and drag the end shape's points on the canvas.",
            "A new Volume action, under Media in Animate, fades a video's or a sound's level to anywhere from 0% to 100%, following its easing. It is heard as the timeline plays and in exported movies. Add Preset has Fade Sound In and Fade Sound Out, each a second long, and a Play bar's waveform tapers where the sound fades.",
            "A new export panel. Export is a blue button at the foot of the right panel, in Design and Animate. It opens a panel over the whole window: the settings on the left, and on the right a preview of exactly what will be exported, which plays with its sound (Space plays and pauses).",
            "Choose the size (50%, 100%, 200% or any percentage, such as 150% or 33.3%, up to 4K), the format, a frame rate for the movie (the composition's own, or 24, 25, 30, 50 or 60 fps), the range, and whether to include sound. Quality is always High.",
            "Exporting sends the preview up and out and brings a big percentage counter up from below, its digits stepping up once as they change. When it finishes they trade places back, and the button offers Export again, with Show in Finder under it. Cancel stops an export part way, as do the cross and Escape, which close the panel. Nothing half-written is left behind.",
        ], misc: [
            "Exports never go past 4K (3840 × 2160, either way round): a size that would is greyed out in the menu, and a larger composition exports at 4K. Movies still round to even numbers of pixels.",
            "Volume, the sound presets and the Sound section in Design only appear for sounds and for video that has a sound track. The Volume slider in Design stops at 100%, the file's own level, as the Volume action does.",
            "The export panel's settings column is as wide as the layers panel, so its edge lines up with it.",
        ]),
        .init(date: "26 September 2026", title: "Masks, snapping and presets", features: [
            "Masks. Any layer can be masked by another: press + under Mask in the inspector and pick the mask. The layer shows only where the mask draws, and the mask itself stops drawing. Invert shows it everywhere else. Shapes, text, pictures and video can all be masks, and a group can be masked by a layer inside it. Masks animate, and it all carries through to export.",
            "A mask shows its own icon in the layers panel. Select it there to move it on the canvas. Clicks on the canvas only pick what a mask lets show.",
            "Smart guides and alignment. Moving, resizing and drawing snap to the composition's edges and centre and to other layers' edges and centres, with red guides showing what lined up. Moving also snaps to even spacing, and the equal gaps show with their size. Hold ⌘ while dragging to place freely; View > Smart Guides turns snapping off.",
            "Align and distribute from the new Arrange menu, the buttons across the top of the inspector, or Figma's keys: ⌥A, ⌥H, ⌥D, ⌥W, ⌥V, ⌥S, and ⌃⌥H and ⌃⌥V to space three or more layers evenly. One layer aligns with the composition; several with each other.",
            "A new timeline. Labels down the left name each row's layer and action, with the play controls above them. Rows run in the order actions were added, and a new action goes to the bottom. Drag a row's label, or its bar, up or down to put it anywhere. The playhead is teal, with the time in a pill on the ruler, and a selected action lights up its whole row.",
            "Hovering a bar shows a handle at each end; grab one to change when the action starts or ends. A label lights up under the pointer and shows its eye, which switches the action off; an action switched off shows as a dimmed label and bar. Right-click the timeline for Stagger, Show Only Selected Layers and Show Times as Frames.",
            "A click on the ruler or on empty timeline slides the playhead to that point in a fifth of a second, rather than jumping. Dragging still scrubs directly. Adding an action plays it: the playhead runs from its start to its end and waits there, so the next action you add follows on.",
            "Presets. Add Preset, under Add Action in Animate, applies a ready-made animation at the playhead: entrances (fade, slide in from each side, scale pop, rotate in, blur in, drop in), exits (fade, slide out to each side, scale out, blur out) and emphasis (pulse, bounce, shake, wiggle). A preset only adds ordinary actions, on new rows, so every part of it can be retimed, re-eased or deleted like any other action.",
            "Hover and pointers. Hovering a layer on the canvas outlines it and lights up its row in the layers panel; hovering a row outlines its layer on the canvas. New pointers: an arrow and a crosshair for the canvas, resize arrows that follow a turned layer's handles, turn arrows that curl round each corner, and resize arrows on the timeline's bar ends, the scene's end and the timeline's top edge. Twine's own arrow is the pointer everywhere in the app.",
            "Hold Space in Design and drag to pan the canvas, with a hand pointer; the middle mouse button pans too. The playhead's pill is a handle: the open hand over it, the closed hand while it is held.",
            "In Design, hold Option and drag a layer to leave it where it is and drag away a copy, animation included, as in Figma. One Undo takes it back, and an Option-click that never moves makes no copy.",
            "Export > Range exports the whole scene or only part of it: choose Part of the scene and type where it starts and ends. The movie starts at the From time, and its sound comes with it, in step.",
            "Help > Keyboard Shortcuts (⌘/) shows every Twine shortcut on one card, grouped by where it works. Escape, ⌘/ or a click outside closes it.",
        ], fixes: [
            "Hover failed over the upper part of the canvas, worst in Animate, where a layer near the top did not respond and a tall one only answered over its lower half. The check for whether the pointer was over a panel looked at the spot mirrored top to bottom. The same mix-up could end typing in a text field when clicking inside it.",
            "When a new action's row lands below what the timeline shows, the timeline scrolls down to it, so you always see what you added.",
            "The timeline's top edge shows the up-and-down arrows, and the scene's end on the ruler the sideways arrows, reliably now: the window's SwiftUI had been putting its arrow back over them.",
        ], misc: [
            "Measured on a scene of 200 layers and 990 actions: dragging a layer is about twice as quick (15 to 7 milliseconds a step), dragging a timeline bar a fifth quicker, and scrubbing about a third quicker. Playback holds 60 frames a second. Working out a frame takes less than half as long as before.",
            "The timeline's label column is as wide as the layers panel. It stops at 0s, and the ruler labels whole seconds only, with dots between.",
        ]),
        .init(date: "26 September 2026", title: "Text, media and export", features: [
            "Text layers. Pick the Text tool (T) and click: a text layer appears ready to type over. The Text section sets the font (a searchable list of every font on this Mac, each shown in itself), weight, size, colour, alignment, letter spacing, line height, and auto or fixed width. A font this Mac does not have shows crossed out, and the text draws in SF Pro.",
            "Type straight onto the canvas: double-click a text layer to type where you clicked, or press Return with one selected to edit all of it. The caret and selection sit exactly on the letters, at any zoom and on turned text. Every Mac typing habit works, including accents by holding a key and input methods for other languages. A text left empty is removed.",
            "Text actions: Letter Spacing, Line Height, Counter and Change Text. Counter counts in the text's own style: \"$1,200.50\" counts in dollars and cents, \"007\" keeps its zeros, and it can snap, fade or slide from number to number. Change Text swaps the words with a transition out and in.",
            "Ellipses gain Start, Sweep and Ratio in Design, for pie slices and rings, and an Arc action. Stars gain a corner radius, and a Star action for points, inner radius and corners.",
            "Seven new actions under Style and Blur in Add Action: Colour, Stroke, Trim, Corner Radius, Shadow, Layer Blur and Background Blur. Each is offered only where it applies. Colour changes the first fill, to a colour or a linear or radial gradient, blending colours, stops and direction even between different numbers of stops.",
            "Design mode gains Background Blur (frosted glass, with a blend) under Effects, and Spread for drop shadows. Trim on strokes lets a line draw itself on.",
            "Import pictures, video and sound with File > Import… (⌘I), or drop them on the canvas. Each becomes a layer; the file is copied into the project, so moving or deleting the original does no harm.",
            "Video and sound get a Play bar on the timeline. Drag it to set when it plays, and drag its ends to trim the clip. Sound plays with the timeline and shows its waveform in its Play bar. Volume and mute are in Design, under Sound.",
            "Export movies: MP4 in H.264 or HEVC, or MOV in HEVC with transparency, ProRes 422 or ProRes 4444. Or save the current frame as a PNG. Export… (⌘E) asks where to save; Export Current Frame… (Shift-⌘E) saves a PNG of what the canvas shows. Exports run in the background with a progress bar and a cancel button, and Show in Finder takes you to the file.",
            "Exports include the sound (switch it off under Export > Audio) and every video frame exactly as it falls on the timeline. A transparent background stays transparent in HEVC with transparency, ProRes 4444 and PNG.",
            "Copy Easing and Paste Easing (Option-Command-C and V, in the Edit menu) give one action's easing to others.",
        ], fixes: [
            "Blurs are centred where they belong. They used to sit about 9 px off, down and to the left, on the canvas and in exports alike. Blur amounts follow Figma's measure, so existing blurs and shadows look about half as soft as before.",
        ], misc: [
            "Text boxes grow the way their alignment reads: left-aligned text to the right, centred both ways, right-aligned to the left.",
            "Every frame of an export is drawn by the same renderer as the canvas, so an export matches what you see and is the same every time. A cancelled export never leaves half a file or replaces the old one.",
            "The timeline stays quick with thousands of actions.",
            "Add Action's menu is grouped under Transform, Style and Blur.",
        ]),
        .init(date: "26 September 2026", title: "Actions", features: [
            "Animation works like Jitter underneath: a layer's properties are how it is designed, and actions (move, scale, rotate, opacity, resize, hide and show) change them over time. Keyframes, stopwatches and layer in and out bars are gone.",
            "Press M to switch modes. Design shows the layout as designed, with no animation, and only design settings. Animate shows the moment at the playhead and never shows design settings.",
            "In Animate, select a layer and use Add Action to add a move, scale, rotate, opacity, resize or hide/show at the playhead, half a second long. The canvas only selects and moves there: dragging a layer moves where it is designed, and its animation comes with it.",
            "The action timeline runs the full width of the window in Animate, with one row per action under a divider for its layer. Drag a bar to move it in time or reorder it, and drag an end to change its length. Bars snap to the playhead, the scene's ends and other actions.",
            "Click, Shift-click, Command-click or drag a box to select. Delete, copy, paste at the playhead onto the selected layers, and duplicate. Arrow keys move selected actions a frame, Shift ten. Stagger spaces selected actions by a gap you choose.",
            "Comma and full stop step a frame. Drag the end marker on the ruler to change the scene's length. The filter in the timeline's header shows only the selected layers' actions.",
            "Select an action and the inspector shows only its fields: start and length, easing, To or By, where it starts and where it ends. Several actions of one kind edit together. Easing: None, Smooth, Slow down, Accelerate, Overshoot and Spring, each with an intensity, or a Custom curve with handles to drag.",
            "A starting value can be left empty, and then it starts from wherever the layer is; the greyed number shows what that will be. Switching between To and By keeps the motion as it was.",
            "A selected Move shows its path on the canvas. Drag the layer or the end dot to set where it ends, turn on Curved path and drag its handles to bend it, and drag the start dot (with Command, over the layer) to set where it starts. A selected Resize, Scale or Rotate shows the layer as it will be at its end, with handles to drag.",
        ], fixes: [
            "Moving a layer's design position carries all of its moves along, To moves included.",
            "Clicking anywhere in a number box starts typing, not just on the number. After a click in the timeline, Delete only removes actions.",
        ], misc: [
            "Duplicating, pasting, grouping and ungrouping keep each layer's actions with it.",
            "Projects from earlier builds show a plain message and no longer open.",
            "Playback is for Animate; Space does nothing in Design.",
        ]),
        .init(date: "25 September 2026", title: "Keyframes and playback", features: [
            "Animate mode's timeline: a row per layer, with its bar from in point to out point, and its animated properties underneath when opened. Keyframes on the timeline can be selected, moved, deleted, copied, pasted at the playhead and duplicated, snapping to the playhead, other keyframes and the ends of layers.",
            "A stopwatch beside every property in the inspector keys the value at the playhead; after that, any change in Animate mode keys it there too. In Design mode a change moves the whole animation instead.",
            "Easing for the selected keyframes: linear, hold, twelve presets, a custom curve with handles to drag, or a spring with its stiffness, damping and mass.",
            "Playback in real time. Space plays and pauses, [ and ] step a frame, Home and End go to the ends, and it loops unless you switch that off. Click or drag the ruler to scrub, and click the time to read it in frames.",
            "Trim start and end on strokes, so a line can draw itself on.",
            "The app's own colour picker, drawn on the panel card like Flip's, in place of the system colour panel.",
        ], fixes: [
            "A number typed into a field and confirmed with Return no longer goes back to the old value when you click somewhere else. The same for hex colours.",
            "The Easing menu is greyed out when only a property's last keyframe is selected, since there is no next keyframe to ease to. Menus open on every click.",
        ], misc: [
            "Keyframes were replaced by actions in the next build.",
        ]),
        .init(date: "25 September 2026", title: "The foundation", features: [
            "A home screen of every project in Twine Creations, newest first, with open, rename, duplicate, show in Finder and move to Trash. Cards show each project's first frame.",
            "New projects are written to disk the moment they are made and save themselves from then on. Closing a window never asks a question, and File > Revert To browses older versions. The project file is a package: document.json with a format version, and a media folder for imported files.",
            "Every change goes through one set of commands, so every change can be undone. A drag or a colour pick undoes as one step.",
            "The editor's shell: the canvas full-bleed, the layers panel and the inspector floating over it, and the Design and Animate switch at the head of the inspector. Composition settings: size, frame rate (including 23.976, 29.97, 59.94 and custom rates), duration, and a background colour or transparency.",
            "Drawing on the canvas: rectangle, ellipse, line, polygon and star, drawn by dragging (Shift for a square, a circle or a 45 degree line, Option from the centre). Select by clicking, Shift-click or a marquee; drag to move; eight handles resize; just outside a corner turns the layer; Command-drag the anchor marker to move the anchor.",
            "The canvas draws with the real renderer: pinch or Command-scroll to zoom, scroll to pan, Command-0 to fit. The layers panel lists the tree front to back, with groups that fold, hide, lock and solo on each row, a right-click menu, renaming, and drag to restack or drop into a group.",
            "The inspector edits the selected layer: position, size, rotation, scale, anchor and opacity; corner radius, sides and points; a solid or gradient fill; a stroke with its width, alignment, caps, joins and dashes; drop shadows and blur.",
            "Every property can be worked out at any moment of the animation, between frames included. Colours blend through a perceptual colour space, so red to blue passes through purple rather than grey. The renderer that draws the canvas also draws off screen, which is how exports draw.",
            "Flip's design system, with a light blue accent, from the Figma file: its colours, type, metrics, grain and controls.",
        ], fixes: [
            "The Design and Animate switch, the Composition header and the tools answer clicks again. The inspector's list had been stretching up under the title bar and catching clicks meant for the controls above it.",
            "Nothing takes the keyboard when a window opens, so typing no longer goes into the composition's width. Clicking anywhere outside a text field ends the edit and keeps what was typed.",
            "The traffic lights stay in the left panel's corner without the loop that crashed the app when a project opened in the background. Section headers are real buttons, so a click anywhere on the row folds them.",
        ], misc: [
            "The pen and text tools are shown but switched off until their builds.",
        ]),
    ]
}

/// The list, on the same floating card as everything else.
struct VersionHistoryCard: View {
    let dismiss: () -> Void

    /// The build whose notes show; the newest when the card opens.
    @State private var shown: String = VersionHistory.builds.first?.id ?? ""
    @State private var hovered: String?
    /// Held while the card is up, so the arrow keys and Escape reach it.
    @FocusState private var focused: Bool

    private let pad: CGFloat = 18

    var body: some View {
        GeometryReader { window in card(height: window.size.height * Theme.readingCardHeight) }
    }

    private func card(height: CGFloat) -> some View {
        ZStack {
            Theme.badge
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.space6) {
                        Text("Version History")
                            .font(ThemeFont.labelStrong)
                            .foregroundStyle(Theme.inkPrimary)
                        Text(VersionHistory.release)
                            .font(ThemeFont.caption)
                            .foregroundStyle(Theme.inkTertiary.opacity(0.6))
                    }
                    Spacer(minLength: 0)
                    IconButton(icon: .close, help: "Close (Esc)", action: dismiss)
                }
                .padding(.leading, pad)
                .padding(.trailing, Theme.sheetCloseInset)
                .frame(height: Theme.sheetHeader)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }

                // The builds down the left, which stay put, and the chosen
                // one's notes on the right (the user's request, 12 December
                // 2026; every build's notes ran on in one column before).
                HStack(spacing: 0) {
                    sidebar
                    Rectangle().fill(Theme.borderHairline).frame(width: Theme.hairline)
                    notes
                }
            }
            .frame(width: Theme.readingSidebar + Theme.readingColumn, height: height)
            .floatingPanel(corner: Theme.radiusDialog)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { focused = true }
            .onExitCommand(perform: dismiss)
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                step(press.key == .upArrow ? -1 : 1)
                return .handled
            }
        }
    }

    /// Every build, newest first: its number, then its name.
    private var sidebar: some View {
        ScrollView {
            VStack(spacing: Theme.homeSidebarGap) {
                ForEach(VersionHistory.builds) { build in
                    let on = build.id == shown
                    Button { shown = build.id } label: {
                        HStack(spacing: Theme.space8) {
                            Text("\(VersionHistory.number(of: build))")
                                .font(ThemeFont.caption)
                                .monospacedDigit()
                                .foregroundStyle(Theme.inkTertiary)
                                .frame(width: Theme.readingBuildNumber, alignment: .trailing)
                            Text(build.title)
                                .font(on ? ThemeFont.labelMedium : ThemeFont.label)
                                .foregroundStyle(on ? Theme.inkPrimary : Theme.inkSecondaryStrong)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.homeRowPad)
                        .frame(height: Theme.listRow)
                        .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
                            .fill(on || hovered == build.id ? Theme.fillHighlight : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hovered = build.id } else if hovered == build.id { hovered = nil }
                    }
                    .help("Build \(VersionHistory.number(of: build)), \(build.title), \(build.date)")
                    .accessibilityLabel("Build \(VersionHistory.number(of: build)), \(build.title)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(Theme.homeSidebarInset)
        }
        .frame(width: Theme.readingSidebar)
        .background(Theme.surfaceSunken)
    }

    /// The chosen build's notes, from its top whenever another is chosen.
    @ViewBuilder private var notes: some View {
        if let build = VersionHistory.builds.first(where: { $0.id == shown }) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.readingTitleGap) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.space8) {
                        Text(build.title)
                            .displayTitle(20)
                            .foregroundStyle(Theme.inkPrimary)
                        Spacer(minLength: 0)
                        Text("Build \(VersionHistory.number(of: build)) \u{00B7} \(build.date)")
                            .font(ThemeFont.caption)
                            .foregroundStyle(Theme.inkTertiary)
                    }
                    VStack(alignment: .leading, spacing: Theme.readingSectionGap) {
                        ForEach(build.sections, id: \.heading) { section in
                            VStack(alignment: .leading, spacing: Theme.readingItemGap) {
                                Text(section.heading)
                                    .font(ThemeFont.labelStrong)
                                    .foregroundStyle(Theme.inkPrimary)
                                ForEach(section.items, id: \.self) { change in
                                    HStack(alignment: .firstTextBaseline, spacing: Theme.space8) {
                                        Circle().fill(Theme.inkTertiary).frame(width: 3, height: 3)
                                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                                        Text(change)
                                            .font(ThemeFont.label)
                                            .lineSpacing(Theme.readingLineSpacing)
                                            .foregroundStyle(Theme.inkSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(pad)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(build.id)
        }
    }

    /// The build above or below the one shown, by the arrow keys.
    private func step(_ by: Int) {
        let builds = VersionHistory.builds
        guard let i = builds.firstIndex(where: { $0.id == shown }) else { return }
        shown = builds[min(max(i + by, 0), builds.count - 1)].id
    }
}
