# Performance

How fast the slow steps of the app are, to compare with later changes. Measured on an iPhone 17 Pro with iOS 27.2.1 and Release builds, on 2026-12-24. Before is commit `260edfd`, after is `37ee9c1`. The earlier test ran on a warm device and the later one on a cool one, so a part of the difference can come from that.

| | Before | After |
|---|---|---|
| Longest block of the main thread when a recording ends | 83 ms | 21 ms |
| Longest block when the resolution changes | 15 ms | 18 ms |
| Camera picture frozen when the resolution changes | 0.6 to 0.9 s | 0.7 to 0.9 s |
| Recording screen closed after Stop | 0.55 s, at most 0.71 s | 0.55 s, at most 0.56 s |

The camera has to restart for another resolution, which takes most of that time.

Saving the depth and confidence maps of one frame, with real recordings, after the change:

| Resolution | Typical | Slowest |
|---|---|---|
| 1080p | 17.0 ms | 19.6 ms |
| 2K | 13.9 ms | 22.6 ms |
| 4K | 16.9 ms | 19.9 ms |

There are 33 ms for each frame at 30 fps, but only 17 ms at 60 fps. The app skips frames when saving falls behind.

## Measuring

- The app marks its slow steps with signposts. Profile it on a device with the os_signpost instrument in Instruments, and look for the subsystem `StrayScanner`: "Start camera", "Draw frame", "Save frame", "Save recording" and "Skipped frame".
- `SpeedTests` in the test target times saving depth and confidence maps. It also runs in the simulator. Only compare results from the same device and build configuration.

Always measure Release builds. A Debug build needs about twice as long to save a frame.
