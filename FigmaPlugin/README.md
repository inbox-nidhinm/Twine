# Twine for Figma

A Figma plugin that copies the selected frames and layers so Twine can paste them as editable layers.

## Adding it to Figma (once)

1. Open the Figma desktop app (development plugins only run there, not in the browser).
2. Open any design file, then choose **Plugins > Development > Import plugin from manifest…**
3. Pick `manifest.json` in this folder.

It then appears under **Plugins > Development > Twine**.

Changes to the plugin show the next time it is run: Figma reads these files from this folder each time, so there is nothing to add again. Only moving or renaming this folder means importing `manifest.json` once more (and removing the old entry under **Plugins > Development > Manage plugins in development**).

## Its icon

Figma has no icon setting for a plugin run from a folder, so a development plugin always shows Figma's plain plugin icon. An icon is set only when publishing (privately to an organisation, or to the Community), in the publish dialog, which asks for 128 by 128: `icon.png` here is the app icon at that size, made with `sips -z 128 128 Artwork/AppIcon.png --out FigmaPlugin/icon.png`.

## Using it

Select a frame or some layers, run the plugin, and press **Copy**. In Twine, press ⌘V.

Twine also pastes Figma's own copy, with no plugin: select, press ⌘C in Figma, ⌘V in Twine (it needs the internet for pictures, and Figma can change its copy with any update). The plugin is for when that fails, and for what only Figma can draw: text Twine cannot set comes in as letter shapes without the plugin, but as a picture Figma drew with it. The panel shows a picture of what is selected, with its size and how many layers it holds.

- It comes in centred, at its exact size. The composition keeps its own size, empty or not: change it yourself if you want it to match.
- Text in one style comes in as Twine text. If its font is not on the Mac, a stand-in shows until it is installed, and Twine says which fonts are missing.
- Skewed layers, frames and text come in as themselves, slanted as in Figma.
- Linear, radial and angular gradients come in as Twine gradients, with their handles where Figma had them.
- A text's stroke and OpenType features, picture adjustments (exposure, contrast and the rest), luminance masks and progressive blurs come in as Twine's own.
- What Twine cannot hold comes in as a sharp picture Figma drew: text with a stretch painted in a gradient, or small capitals on only part of it; FigJam items. Vectors painted region by region come in through Figma's own SVG.
- Corner smoothing and borders with a different width on each side come in as Twine's own.
- Diamond gradients, arrowheads, turned crops, several pictures on one layer, Noise and Texture come in as Twine's own.

## Files

- `code.js` reads the selection (Figma's plugin sandbox).
- `ui.src.html` is the panel. After editing it, run `python3 build.py` here, which writes `ui.html` with `AABridgeSlab.woff2` and `mark.png` embedded (Figma wants the panel as one file). It is the web copy of the app's display face, `Packages/MotionKit/Sources/Theme/Resources/Fonts/AABridgeSlab.ttf`. Both come from the AA-Bridge repo (the submodule at `Vendor/AA-Bridge`): when it is checked out, `build.py` first refreshes them with `Tools/update-fonts.sh`; when it is not, the copies already here are used. AA Bridge Slab is under the SIL Open Font License, in `Packages/MotionKit/Sources/Theme/Resources/Fonts/AABridgeSlab-OFL.txt`.
- `icon.png` is the icon to give Figma when publishing. `mark.png` is the app icon at 80, shown in the panel when nothing is selected (made with `sips -z 80 80 Artwork/AppIcon.png --out FigmaPlugin/mark.png`); `build.py` embeds it.
- The panel is light or dark as Figma is.
- `test/run.js` runs `code.js` against a stand-in for Figma and writes `test/sample-payload.json`, which Twine's tests read, so the two halves are checked against each other: `node FigmaPlugin/test/run.js`.

The copy is JSON on the clipboard, `{"format": "twine.figma", "version": 1, ...}`, read by `FigmaImport` in `Packages/MotionKit/Sources/MotionImport/FigmaImport.swift`.
