
# Data Specification

This document describes the data format recorded by the app.

Each recording is one ZIP file, named like the recording in the app, for example `Scan 1.zip`. The files in it are not compressed. A new recording is a folder until the app has packed it, which it does right after recording. Recordings from version 1.6 and earlier are packed when a newer version is opened. If there is not enough free storage for the ZIP file, the recording stays a folder.

The ZIP file contains one folder, named after a random hash, for example `71de12f9ab`. The folder has the following directory structure:

```
metadata.json        (missing in recordings from before format version 2)
camera_matrix.csv
odometry.csv
imu.csv
gps.csv              (optional, present when GPS is on and a fix was available)
depth/
  - 000000.png
  - 000001.png
  - ...
confidence/
  - 000000.png
  - 000001.png
  - ...
distortion/          (optional, present when lens distortion data is available)
  - 000000.bin
  - 000001.bin
  - ...
photos.csv           (optional, present when photos were taken)
photos/              (optional, present when photos were taken)
  - 000000.jpg
  - 000001.jpg
  - ...
rgb.mp4
```

## Format versions

`format_version` in `metadata.json` tells how to read a recording. This document describes version 2.

| Version | Differences |
|---|---|
| 1 | There is no `metadata.json`. The video is one frame out of step, and acceleration is in g. |
| 2 | Adds `metadata.json`. The video starts at time zero, and acceleration is in m/s^2. |

To read a version 1 recording like a version 2 one:

- **Video:** its first frame has a negative time, so most software skips it. The first frame you get then belongs to the second row of `odometry.csv` and to `depth/000001.png`, and so on. Leave out the first row and the first depth and confidence map, and the rest lines up. If your software returns as many video frames as there are rows, it did not skip the first one, and nothing has to be left out.
- **Acceleration:** multiply `a_x`, `a_y` and `a_z` in `imu.csv` by 9.80665.

## Files

`metadata.json` describes how the recording was made. It contains no location. For example:

```json
{
  "app" : {
    "build" : "1",
    "name" : "Spolia",
    "version" : "1.4"
  },
  "depth_size" : {
    "height" : 144,
    "width" : 256
  },
  "device" : {
    "model" : "iPhone18,1",
    "system_version" : "27.2.1"
  },
  "duration_seconds" : 62.4,
  "format_version" : 2,
  "frames" : {
    "saved" : 1861,
    "skipped" : 12
  },
  "image_orientation" : "landscape_sensor",
  "photos" : {
    "saved" : 31,
    "size" : {
      "height" : 2376,
      "width" : 4224
    }
  },
  "settings" : {
    "exposure_locked" : false,
    "frames_per_second" : 30,
    "gps" : false,
    "photos" : true,
    "resolution" : "4K"
  },
  "started_at" : "2026-12-24T19:30:00+01:00",
  "units" : {
    "acceleration" : "m/s^2",
    "depth" : "mm",
    "position" : "m",
    "rotation_rate" : "rad/s",
    "timestamp" : "s"
  },
  "video_size" : {
    "height" : 2160,
    "width" : 3840
  }
}
```

| Field | <div style="width: 500px">Meaning</div> |
|---|---|
| format_version | See [Format versions](#format-versions) |
| device | Apple's identifier of the model, and the iOS version. The name of the device is left out. |
| started_at | Local time when the recording was started, with the time zone |
| duration_seconds | Time from the first to the last saved frame |
| settings | What was chosen on the recording screen. `gps` can be true without a `gps.csv`, when there was no fix or no location access. `exposure_locked` is true if exposure and white balance were locked when the recording started. It is false if the camera did not allow it, and missing in recordings from before this setting was added. Even with the lock, iOS adjusts the brightness of the picture by itself, so the same surface can look slightly brighter or darker. |
| video_size, depth_size | In pixels. The confidence maps are as large as the depth maps. |
| frames | Number of saved frames, and how many are missing for the chosen frame rate because the camera or the app was too slow |
| photos | Number of saved photos, and their size in pixels if there are any |
| image_orientation | Always `landscape_sensor`: the video, depth maps, confidence maps and photos are all stored as the camera sensor delivers them. If the device was held upright, turn them 90 degrees clockwise to view them. The intrinsics and poses are for the images as stored. |

If the app was closed in the middle of a recording, `duration_seconds`, `depth_size`, `frames` and `photos` are missing.

`rgb.mp4` is an HEVC encoded video, which contains the recorded data from the iPhone's camera. It is stored in the landscape orientation of the camera sensor. The size of the video, and of the depth and confidence maps, depends on the resolution chosen in the app:

| Resolution | Video | Depth and confidence maps |
|---|---|---|
| 1080p | 1920 x 1080 | 256 x 144 |
| 2K (default) | 1920 x 1440 | 256 x 192 |
| 4K | 3840 x 2160 | 256 x 144 |

The camera records 1080p and 2K at 60 frames per second, and 4K at 30. For lower frame rates, the app skips frames.

The first video frame belongs to the first row of `odometry.csv` and to `depth/000000.png`, the second one to the second row, and so on. The times in the video start at zero and have gaps where frames were skipped, so read the frames in their order and don't let the software fill the gaps. With FFmpeg, use `-fps_mode passthrough`.

The intrinsics in `camera_matrix.csv` and `odometry.csv` are in pixels of the recorded video.

The `depth/` directory contains the depth maps. One `.png` file per rgb frame. Each of these is a 16 bit grayscale png image. Their size is in the table above. The values are the measured depth in millimeters, for that pixel position. In [OpenCV](https://docs.opencv.org/4.5.5/), these can be read with `cv2.imread(depth_frame_path, -1)`.

The `confidence/` directory contains confidence maps corresponding to each depth map. They are grayscale png files of the same size. The values are either 0, 1 or 2. A higher value means a higher confidence.

The `camera_matrix.csv` is a 3 x 3 matrix containing the [camera intrinsic parameters](https://en.wikipedia.org/wiki/Camera_resectioning#Intrinsic_parameters) from the final recorded frame. This file is kept for backwards compatibility; for per-frame intrinsics use the `fx`, `fy`, `cx`, `cy` columns in `odometry.csv`.

The `odometry.csv` file contains the camera pose and intrinsics for each frame. The first line is a header. The meaning of the fields are:

| Field | <div style="width: 500px">Meaning</div> |
|---|---|
| timestamp | Timestamp in seconds |
| frame | Frame number to which this pose corresponds to e.g. `000005` |
| x | x coordinate in meters from when the session was started |
| y | y coordinate in meters from when the session was started |
| z | z coordinate in meters from when the session was started |
| qx | x component of quaternion representing camera pose rotation |
| qy | y component of quaternion representing camera pose rotation |
| qz | z component of quaternion representing camera pose rotation |
| qw | w component of quaternion representing camera pose rotation |
| fx | Horizontal focal length in pixels |
| fy | Vertical focal length in pixels |
| cx | Principal point x coordinate in pixels |
| cy | Principal point y coordinate in pixels |
| distortion_center_x | x coordinate of the lens distortion center in pixels (empty if unavailable) |
| distortion_center_y | y coordinate of the lens distortion center in pixels (empty if unavailable) |

The `distortion/` directory contains per-frame lens distortion lookup tables, present only when the device exposes calibration data. Each `.bin` file is a raw array of little-endian `float32` values mapping radial distance from the distortion center to a correction factor. The number of entries is `file_size_in_bytes / 4`. The filenames correspond to the `frame` field in `odometry.csv`.

The `imu.csv` file contains timestamps, linear acceleration readings and angular rotation readings. The first line is a header. The meaning of the fields are:

| Field | <div style="width: 500px">Meaning</div> |
|---|---|
| timestamp | Timestamp in seconds |
| a\_x | Acceleration in m/s^2 in x direction |
| a\_y | Acceleration in m/s^2 in y direction |
| a\_z | Acceleration in m/s^2 in z direction |
| alpha\_x | Rotation in rad/s around the x-axis |
| alpha\_y | Rotation in rad/s around the y-axis |
| alpha\_z | Rotation in rad/s around the z-axis |

The axes are those of the device held upright: x points to the right of the screen, y to its top, and z out of the screen towards you. The acceleration includes gravity, with the signs that iOS uses: a device lying still with its screen up measures about -9.81 in z. Most other software expects the opposite signs, +9.81 in this case. For that, negate all three acceleration values, but not the rotation.

The `gps.csv` file contains the location fixes received from iOS during the recording. How often they arrive is up to iOS and varies, typically from one to several seconds apart. It is only present when GPS is turned on, the app is allowed to access the device's location and a fix was available. The first line is a header. The meaning of the fields are:

| Field | <div style="width: 500px">Meaning</div> |
|---|---|
| timestamp | Timestamp in seconds, on the same clock as `odometry.csv` and `imu.csv` |
| unix_timestamp | Time of the fix in seconds since January 1st 1970 (UTC) |
| latitude | Latitude in degrees (WGS 84) |
| longitude | Longitude in degrees (WGS 84) |
| altitude | Altitude above mean sea level in meters (empty if unavailable) |
| ellipsoidal_altitude | Altitude above the WGS 84 ellipsoid in meters (empty if unavailable) |
| horizontal_accuracy | Uncertainty radius of the latitude and longitude in meters |
| vertical_accuracy | Uncertainty of the altitudes in meters (empty if unavailable) |

The first row can be a fix from up to 15 seconds before the recording started, in which case its timestamp is earlier than the first frame in `odometry.csv`. Fixes come from whatever source iOS has available, so check `horizontal_accuracy` before relying on them, especially indoors.

The `photos/` directory contains high resolution photos, taken about every two seconds while recording. They are only present when photos are turned on in the recording settings, which is off by default. The photos are in the landscape orientation of the camera sensor, like the video. `photos.csv` contains the camera pose and intrinsics of each photo. The first line is a header. The meaning of the fields are:

| Field | <div style="width: 500px">Meaning</div> |
|---|---|
| timestamp | Timestamp in seconds, on the same clock as `odometry.csv` |
| photo | Name of the photo without its extension e.g. `000005` |
| x, y, z, qx, qy, qz, qw | Camera pose, as in `odometry.csv` |
| fx, fy, cx, cy | Focal lengths and principal point, in pixels of the photo |
| width, height | Size of the photo in pixels |

GPS is off by default. Turn it on or off in the settings menu of the recording screen before recording. The app remembers the setting, and asks for location access the first time GPS is turned on. While GPS is on, the recording screen shows its status:

| Status | Meaning |
|---|---|
| GPS ±5 m | GPS is recorded, with the current horizontal accuracy |
| GPS coarse | Precise Location is turned off for the app in the iOS settings, so fixes are rare and can be off by kilometers |
| No GPS | There is no recent fix, or the app has no location access |
