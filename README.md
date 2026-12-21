# Twine

A native macOS app for motion design with Figma import via plugin.

## Installing

Twine needs **macOS 26 (Tahoe) or later**, on Apple silicon or Intel. Each release on the [Releases page](https://github.com/inbox-nidhinm/Twine/releases/latest) has the app as `Twine-vX.zip`, ready to run, and the Figma plugin as `Twine-Figma-Plugin-vX.zip`.

From Terminal, with the [GitHub CLI](https://cli.github.com):

```bash
gh release download --repo inbox-nidhinm/Twine --pattern 'Twine-v*.zip' --dir /tmp/twine
ditto -x -k /tmp/twine/Twine-v*.zip /Applications
open /Applications/Twine.app
```

Or with curl alone:

```bash
url=$(curl -fsSL https://api.github.com/repos/inbox-nidhinm/Twine/releases/latest | grep -o 'https://[^"]*/Twine-v[^"]*\.zip' | head -1)
curl -fsSL -o /tmp/Twine.zip "$url"
ditto -x -k /tmp/Twine.zip /Applications
open /Applications/Twine.app
```

A copy downloaded this way opens straight away. Twine is not notarised by Apple, so a copy downloaded in a web browser is stopped the first time it opens: click Done, then open System Settings > Privacy & Security, click **Open Anyway** beside the message about Twine, and confirm. After that it opens normally. (Right-clicking and choosing Open no longer gets past this since macOS 15.)

WebM export uses [ffmpeg](https://ffmpeg.org) when it is installed (`brew install ffmpeg`); the other formats need nothing extra.


## Building from source

Building needs Xcode 26 or later.

```bash
./make-app.sh
open build/Twine.app
```

`./make-app.sh debug` makes a debug build. `./test.sh` runs the unit tests. The project also opens in Xcode (`Twine.xcodeproj`), where Run works as usual.


## Where things are

Projects live in `~/Documents/Twine Creations`. A new project is written there the moment it is made and saves itself about a second after every change, so nothing is ever unsaved and closing a window never asks a question. File > Revert To browses older versions.

A project file (`Name.twine`) is a folder that the Finder shows as one file.

```
Name.twine/
    document.json    the project, with a formatVersion
    media/           imported images, video and audio
    thumbnail.png    for the home screen
```


## License

[MIT](LICENSE). The bundled AA Bridge Slab font (also embedded in the Figma plugin's panel) is not covered: it is under the SIL Open Font License (`Packages/MotionKit/Sources/Theme/Resources/Fonts/AABridgeSlab-OFL.txt`).
