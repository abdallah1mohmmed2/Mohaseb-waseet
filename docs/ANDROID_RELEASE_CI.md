# Android Release CI

## Release APK packaging

The workflow builds an Android ARM64 Release APK and packages it with an installation note as `dist/Mohaseb-Waseet-Release.zip`. The ZIP is uploaded as the `Mohaseb-Waseet-Android-Release-ZIP` Actions artifact when the release build succeeds.

## CI failure and temporary workaround (2026-11-24)

The first Release attempt failed in the transitive `:google_sign_in_android:lintVitalAnalyzeRelease` task. Android Lint crashed while parsing `GoogleSignInPlugin.java` in `CommentDetector`, with `NoSuchMethodError: JavaDocParser.parseDataItem`. This is an Android Lint/tooling failure, not a Dart analyzer or Flutter test failure.

The Android app module now sets `lint.checkReleaseBuilds = false` to bypass only the fatal Lint analysis automatically attached to Release assembly. Normal lint tasks remain available to run explicitly. This is a temporary workaround for the upstream/toolchain incompatibility; it does not replace a later full lint run after the Android Gradle/Lint versions are aligned.

Dart analysis, the full Flutter test suite, and the Debug APK build remain required CI gates. Release APK and ZIP creation are also required for the workflow to pass.

## Signing

If `android/key.properties` and its referenced keystore are configured locally in CI, the Release APK uses that signing configuration. Otherwise, CI signs the test Release APK with the Android debug certificate. The latter is suitable for internal installation/testing only, not Play Store or production distribution. Never commit a keystore or passwords to Git.
