# TwinKO

Finds photos of the same moment, lets you keep the best and sends the rest to the trash. Built for phones (Android first) and for photo backups on Linux and Windows. Everything runs on the device.

| Home | Keep one | Keep several |
|---|---|---|
| ![Home, with an album picked](docs/screenshots/home.jpg) | ![Keep one: tap the photo to keep](docs/screenshots/keep-one.jpg) | ![Keep several: two photos picked](docs/screenshots/keep-several.jpg) |

| Full screen | Full screen, kept | All groups | Tour with Ko |
|---|---|---|---|
| ![Full screen: Tap to keep](docs/screenshots/viewer.jpg) | ![Full screen: kept photo](docs/screenshots/viewer-kept.jpg) | ![All groups](docs/screenshots/groups.jpg) | ![Tutorial](docs/screenshots/tutorial.jpg) |

## Download

Get the Android APK from the [latest release](https://github.com/Dhia-dbh/twinko/releases/latest):

- `TwinKO-<version>-arm64.apk`: most phones from 2019 on.
- `TwinKO-<version>-armv7.apk`: older or budget phones that run 32-bit Android.
- `TwinKO-<version>.apk`: works on any phone, but is larger.

Android asks you to allow installs from your browser or file manager the first time.

## How it works

1. **Scan** a phone gallery (all photos, or one album such as Camera or Screenshots) or a backup folder (subfolders included). Each album keeps its own review. On Android the scan keeps going with the app in the background, with its progress in a notification.
   - Photos are scanned newest first, and each group is ready as soon as no photo still to come could join it. The review opens by itself once 5 groups are found (or after 200 photos, if at least one group turned up); new groups keep arriving while you review, and if you catch up it waits for the next one.
   - Every group is saved as it is found. If the app closes mid-scan, the scan picks up where it stopped on the next launch: grouped photos are skipped and analysed ones come from the feature cache. **Pause** stops it until **Resume scan**.
2. **Group** look-alike photos:
   - **Bursts:** taken within 90 s of each other and look alike, unless their GPS positions are over 150 m apart.
   - **Look-alikes:** very similar anywhere in the library, for backups whose dates were lost.
3. **Review** one group at a time:
   - **Keep one:** tap a photo to keep it and move on.
   - **Keep several:** tap to keep or un-keep, then **Keep 2 of 5** (**Keep all 5** once every photo is picked).
   - **Double-tap** a photo for full screen (swipe on phones, arrows on desktop). There, tap the photo to keep or drop it: kept photos get a white outline and a check, the others say **Tap to keep**. The bar below shows the time, the folder it came from (Camera, WhatsApp, Screenshots…), the place and the size, next to the same **Keep** button. Double-tap zooms in on that spot, and again zooms back out. The thumbnail strip follows the photo on screen; tapping a thumbnail jumps straight there.
   - **Delete all** marks the whole group; in **Keep one**, the main button keeps them all.
4. **Trash together:** each choice only marks photos, and progress is saved after every group. Everything marked goes to the system trash (Android trash, Linux trash, Windows Recycle Bin) in one go when the review is finished or you choose **Continue later**, so Android asks once rather than once per group.
   - **Undo** takes back the last group (restoring it from the trash if it already went).
   - A reviewed group can be changed until its photos leave.
   - If the trash request is refused, the photos stay marked; the home screen offers to move them later. **Continue later** returns to the review, even after a crash.
5. **All groups:** tap the group counter (or **All groups** on the home screen) to see every group, reviewed ones first. Open any group to change what you kept, skip ahead, or mark a whole group from its thumbnail. **To review** jumps back to the groups left.

Each group shows when and where it was taken. Places are looked up offline (GeoNames towns of 5,000+ people), so locations never leave the device. Times follow the 24-hour or 12-hour setting.

On first launch Ko, the app icon brought to life, gives a one-minute tour: double-tap for full screen, swipe, keep one or several, all groups, and undo. Replay it from **Settings → Help**.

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

On Android 12+, Android confirms every trip to the trash unless the app may manage media. TwinKO makes one trip per review session, and offers to turn the confirmation off before the first one (also in Settings). Android 11 has no such setting, so it always asks.

## Desktop keys

| Key | Action |
|---|---|
| `←` `→` `↑` `↓` | move the highlight between photos (in full screen: previous, next) |
| `Space` | keep or un-keep the highlighted photo (Keep one: keep it and move on) |
| `F` | full screen for the highlighted photo, and back |
| `Shift` | switch between Keep one and Keep several |
| `1`–`9` / `Shift`+`1`–`9` | toggle / un-keep photo |
| `Enter` | next group (keep several; in full screen also keep one, and full screen stays open) |
| `A` / `Delete` | keep all / delete all |
| `M` | switch mode |
| `G` | all groups |
| `Ctrl`+`Z` | undo: bring back the previous group (in full screen too) |
| `Esc` | close full screen / continue later |

The highlight appears with the first key press and hides on any mouse click. In full screen, choosing is off while zoomed in.

## Layout

```
app/lib/core      grouping and review logic
app/lib/engine    models, image prep, feature cache, scanner, saved progress
app/lib/sources   phone gallery and folder sources (trash and restore)
app/lib/ui        screens
tools/            model preparation and evaluation
```

Demo photos in the screenshots are Unsplash images shipped with Pop!_OS, with made-up times and places. Place names: [GeoNames](https://www.geonames.org/) (CC BY 4.0), built with `app/tool/make_places.py`.
