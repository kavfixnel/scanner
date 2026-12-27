# Testing

**Every new feature must have proper unit tests**, in the same pull request. A bug fix gets a test that fails without the fix.

## Run the tests

In Xcode, select the `StrayScanner` scheme and an iPhone simulator, then press Cmd+U. Or in a terminal:

```
xcodebuild test -workspace StrayScanner.xcworkspace -scheme StrayScanner \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO
```

Add `-only-testing:StrayScannerTests` to leave out the slower UI tests. The UI tests replace all recordings in the simulator they run on.

GitHub runs all tests on every pull request, see [tests.yml](../.github/workflows/tests.yml).

## What is tested

| Where | What |
|---|---|
| `StrayScannerTests/RecordingTests.swift` | Makes complete recordings from made-up camera data, and checks every saved file |
| `StrayScannerTests/StrayScannerTests.swift` | Single parts, such as frame timing, metadata, names, the recording details, the ZIP files for sharing and the cleanup of temporary files. Also measures how fast depth images are saved. |
| `StrayScannerTests/ExposureLockTests.swift` | Locks exposure and white balance of a made-up camera, and checks the setting |
| `StrayScannerTests/RecordingZipTests.swift` | Packs folders into ZIP files and reads them again, also very large and damaged ones |
| `StrayScannerTests/RecordingPackerTests.swift` | Turns recordings into ZIP files, and checks that they can be played, renamed and deleted, also from outside the app |
| `StrayScannerUITests` | Taps through the recordings list: deleting, renaming and sharing. Also opens the About page |

To record made-up frames, use the `CapturedFrame` protocol. For UI tests, the app makes its own recordings when it is started with `-sampleRecordings 3`, which only works in debug builds in the simulator.

## What needs a device

The simulator has no camera, LiDAR or motion sensors. After changing how frames are captured, make a short recording on an iPhone and check it.
