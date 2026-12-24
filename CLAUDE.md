# Spolia

An iPhone app that records video with LiDAR depth. The Xcode project still has its original name, `StrayScanner`.

## Rules

- **Every new feature must have proper unit tests**, in the same pull request. They check what the feature does, including its edge cases, and fail without it. A bug fix gets a test that fails without the fix.
- Run all tests before opening a pull request, and only merge when they pass. See [docs/testing.md](docs/testing.md).
- When the recorded files change, update [docs/format.md](docs/format.md) and `RecordingTests`.
