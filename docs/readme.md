# Spolia

Spolia is an iOS app for collecting RGB-D datasets, based on [Stray Scanner](https://github.com/strayrobots/scanner) by Stray Robots. The [README](/README.md) explains how to install it.

The recorded datasets contain:
- color images
- depth frames from the LiDAR sensor
- depth confidence maps
- camera position estimates for each frame
- camera calibration matrix
- IMU measurements
- high-resolution photos and GPS locations, if turned on

The datasets can be exported using the instructions found [here](/docs/export.md).

The data format is described in [this document](/docs/format.md).

[Releasing](/docs/releasing.md) explains the version numbers and what to do before an upload.
