
# Data Specification

This document describes the data format recorded by the app.

The collected datasets are each contained in a folder, named after a random hash, for example `71de12f9`. A dataset folder has the following directory structure:

```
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

`rgb.mp4` is an HEVC encoded video, which contains the recorded data from the iPhone's camera. It is stored in the landscape orientation of the camera sensor. The size of the video, and of the depth and confidence maps, depends on the resolution chosen in the app:

| Resolution | Video | Depth and confidence maps |
|---|---|---|
| 1080p | 1920 x 1080 | 256 x 144 |
| 2K (default) | 1920 x 1440 | 256 x 192 |
| 4K | 3840 x 2160 | 256 x 144 |

The camera records 1080p and 2K at 60 frames per second, and 4K at 30. For lower frame rates, the app skips frames. The intrinsics in `camera_matrix.csv` and `odometry.csv` are in pixels of the recorded video.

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

The GPS button on the recording screen shows the current state. GPS is off by default. Tap the button before recording to turn GPS on or off. The app remembers the setting, and asks for location access the first time GPS is turned on.

| Button | Meaning |
|---|---|
| GPS ±5 m | GPS is recorded, with the current horizontal accuracy |
| GPS coarse | Precise Location is turned off for the app in the iOS settings, so fixes are rare and can be off by kilometers |
| No GPS | There is no recent fix, or the app has no location access |
| GPS off | GPS is turned off, and no location is saved with the recording |
