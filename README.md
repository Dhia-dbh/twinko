# TwinKO

Finds photos of the same moment, lets you keep the best and sends the rest to the trash. Built for phones (Android first) and for photo backups on Linux and Windows. Everything runs on the device.

| Review: keep several | Review: keep one | Phone width |
|---|---|---|
| ![Keep several](docs/screenshots/keep-several.png) | ![Keep one](docs/screenshots/keep-one.png) | ![Phone](docs/screenshots/phone.png) |

| Home, with a saved review | Full screen | Done |
|---|---|---|
| ![Home](docs/screenshots/home.png) | ![Viewer](docs/screenshots/viewer.png) | ![Done](docs/screenshots/done.png) |

## How it works

1. **Scan** a phone gallery or a backup folder (subfolders included).
2. **Group** look-alike photos:
   - **Bursts:** taken within 90 s of each other and look alike, unless their GPS positions are over 150 m apart.
   - **Look-alikes:** very similar anywhere in the library, for backups whose dates were lost.
3. **Review** one group at a time:
   - **Keep one:** tap a photo to keep it and move on.
   - **Keep several:** tap to keep or un-keep, then **Next**.
   - **Double-tap** a photo for full screen (swipe on phones, arrows on desktop).
   - **Keep all** or **Delete all** decide the whole group.
4. **Trash at once:** each choice goes to the system trash (Android trash, Linux trash, Windows Recycle Bin) as you make it, and progress is saved after every group.
   - **Undo** restores the last group from the trash.
   - **Continue later** returns to the review, even after a crash.
5. **All groups:** tap the group counter (or **All groups** on the home screen) to see every group, reviewed ones first. Open any group to change what you kept, skip ahead, or trash a whole group from its thumbnail. **To review** jumps back to the groups left.

Each group shows when and where it was taken. Places are looked up offline (GeoNames towns of 5,000+ people), so locations never leave the device.

## Models

Open models from Hugging Face (Apache-2.0), run with ONNX Runtime:

| Setting | Model | Size | Where |
|---|---|---|---|
| Fast | MobileNetV4-conv-small | 5 MB | phone default |
| Balanced | DINOv2-small, 8-bit | 25 MB | phone and desktop |
| Accurate | DINOv2-base | ~350 MB | desktop, downloaded on first use |

A 64-bit perceptual hash also catches exact and resized copies. `tools/prepare_models.py` builds the model files; `tools/eval_similarity.py` measures how well they separate near-duplicates.

## Build

Flutter 3.50, from `app/`:

```sh
flutter test
flutter build apk --release --split-per-abi   # Android
flutter build linux --release                 # Linux: needs clang, cmake, GTK 3
flutter build windows --release               # Windows
```

Run the desktop app with a folder preselected: `build/linux/x64/release/bundle/twinko <folder>`.

On Android 12+, allow **media management** from the home screen, so trashing a group doesn't ask for confirmation each time.

## Desktop keys

| Key | Action |
|---|---|
| `1`–`9` / `Shift`+`1`–`9` | toggle / un-keep photo |
| `Enter` | next (keep several) |
| `A` / `Delete` | keep all / delete all |
| `M` | switch mode |
| `G` | all groups |
| `Ctrl`+`Z` | undo |
| `←` `→` / `Esc` | full screen: previous, next / close |
| `Esc` | continue later |

## Layout

```
app/lib/core      grouping and review logic
app/lib/engine    models, image prep, feature cache, scanner, saved progress
app/lib/sources   phone gallery and folder sources (trash and restore)
app/lib/ui        screens
tools/            model preparation and evaluation
```

Demo photos in the screenshots are Unsplash images shipped with Pop!_OS. Place names: [GeoNames](https://www.geonames.org/) (CC BY 4.0), built with `app/tool/make_places.py`.
