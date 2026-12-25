<img src="StrayScanner/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="Spolia app icon">

# Spolia

Spolia records video together with LiDAR depth and the movement of the camera, on an iPhone or iPad with a LiDAR scanner. You get the raw files, so that software on a computer can rebuild the place in 3D.

It is based on [Stray Scanner](https://github.com/strayrobots/scanner) by Stray Robots, and records in the same format, with a few extra files and [two corrections](docs/format.md#format-versions): the video lines up with the depth maps, and acceleration is in m/s².

<img src="images/spolia.webp" alt="Design of the app: the camera screen, its settings menu, a running recording, and the list of recordings">

*The design of the app, with drawn example pictures.*

## What's new compared to Stray Scanner

- See the camera image, the LiDAR depth, or a blend of both while recording.
- Record in 1080p, 2K or 4K, with 1 to 60 frames per second (up to 30 in 4K).
- Optionally take a high-resolution photo every 2 seconds while recording.
- Optionally save your GPS location.
- Get a short hint while recording when you move too fast, the room is too dark, or everything is too far away for the LiDAR.
- Optionally lock exposure and white balance while recording, so that brightness and colors change less. iOS still adjusts the brightness a little by itself.
- Every recording includes a `metadata.json` with its settings, sizes and units.
- See the size of a recording while it runs, and an estimate per minute before you start.

Photos, GPS and the exposure lock are off until you turn them on.

## Install

Spolia is not on the App Store. To build it, you need a Mac with Xcode 26 or later, [Git LFS](https://git-lfs.com), and a device with LiDAR and iOS 18.6 or later.

1. Clone the repository and run `git lfs pull` in it.
2. Open `StrayScanner.xcworkspace` in Xcode. The project still has the original name.
3. Select the `StrayScanner` target. Under Signing & Capabilities, choose your team and set a bundle identifier of your own.
4. Select your device and the `StrayScanner` scheme, then press Run.

With a free Apple account, the app stops opening after 7 days. Install it again over the old one to keep your recordings.

## Usage

[docs/export.md](docs/export.md) explains how to copy recordings to a computer, and [docs/format.md](docs/format.md) describes the files. [docs/performance.md](docs/performance.md) lists how fast the app is, and how to measure it.

## Contributing

Every new feature must have proper unit tests. [docs/testing.md](docs/testing.md) explains how to run them.

## Related projects

These were made for Stray Scanner recordings:

- [StrayVisualizer](https://github.com/kekeblom/StrayVisualizer): a project to visualize the raw data collected by the app
- [MATLAB Scripts](https://github.com/PyojinKim/StrayScannerVisualizer): a set of tools to work with the data format in Matlab
- [Autolabel](https://github.com/ethz-asl/autolabel): an interactive volumetric labeling tool

## License

[MIT](LICENSE.md). Copyright 2023 Stray Robots, Inc.
