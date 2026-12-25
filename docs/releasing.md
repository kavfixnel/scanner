# Releasing

New versions go to TestFlight.

## Version numbers

Spolia uses [semantic versioning](https://semver.org), `MAJOR.MINOR.PATCH`:

- **MAJOR**: recordings change so that software made for the old ones can't read them anymore
- **MINOR**: new features, such as 1.5.0
- **PATCH**: only fixes, such as 1.5.1

Set it as `MARKETING_VERSION` of the `StrayScanner` target. Raise `CURRENT_PROJECT_VERSION`, the build number, for every upload, also when the version stays the same.

## Before an upload

- Run [all tests](testing.md) on `main`.
- If the app uses a new API from [Apple's list](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api), add the reason to `PrivacyInfo.xcprivacy`.

## After an upload

Tag the uploaded commit with its version, and push the tag:

```
git tag -a v1.5.0 -m "Spolia 1.5.0 (build 2)" <commit>
git push origin v1.5.0
```
