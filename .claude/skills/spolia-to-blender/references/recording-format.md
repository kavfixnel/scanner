# What a Spolia recording contains

The tools read all of this. You need it only when something looks wrong or when you write your own analysis.

| File | Content |
| --- | --- |
| `metadata.json` | `format_version` and the size of the video. Missing in version 1 |
| `odometry.csv` | One row per video frame: time, frame number, position, rotation (quaternion x, y, z, w), `fx fy cx cy` in pixels of the video. The last columns may be empty |
| `rgb.mp4` | The video |
| `depth/000000.png` | 16 bit, millimeters, low resolution, named by the frame number |
| `confidence/000000.png` | 0 low, 1 medium, 2 high, same size as depth |
| `photos.csv`, `photos/000000.jpg` | Photos taken while recording, each with its own pose and camera values. Optional |
| `imu.csv`, `gps.csv`, `distortion/` | Motion sensors, location, lens distortion. Not used here |

- Pictures and depth are stored the way the sensor lies, so an upright phone gives pictures on their side. Poses belong
  to the stored picture. Only turn pictures for looking at them.
- Camera axes: x right, y down, z forward. World axes: ARKit's, with y up. `spolia.Z_UP` turns that into z up.
- Version 1: most decoders lose the first video frame, so decoded frame 0 belongs to row 1. `prepare` handles it.
- Depth reaches about 4.5 to 5 m. It is weak on glass, mirrors, black and shiny surfaces, and in direct sun.
- The position drifts by 1 to 3 cm over a few minutes. More than that is reported by `prepare`.

`WORK/scan.json` holds the camera of every numbered picture in scene coordinates, and the list of flat surfaces.
`WORK/cloud.npz` holds points, colors, normals and the times at which each point was first and last seen.
`WORK/cloud.ply` opens in Blender, MeshLab and CloudCompare.
