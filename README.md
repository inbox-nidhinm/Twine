# Twine

A native macOS app for motion design with Figma import via plugin.

## Running it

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
