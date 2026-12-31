# Release status — source preview candidate

As of 2026-12-31, validation on an Intel x86_64 Mac under macOS 14.8.9:

- Swift syntax parse for the app and test sources: exit 0.
- Compiled offline synthetic Swift tests: 139/139 passed, including request format, response handling, exact release gating, recorder-stop rejection, cleanup-blocked normal termination, focus decisions and real synthetic private-file cleanup/foreign inode checks. No recorded human audio, credentials or provider connection.
- Local source-package audit: 91/91 passed.
- Full optimized app built for x86_64-apple-macosx12.0 and ad-hoc signature verified. The app has **not** been launched or installed for this release validation. No live UI/AX permission, real microphone, insertion, network/provider, or Apple Silicon tests have been performed.
- The host's default Command Line Tools has duplicate SwiftBridging module maps and a compiler/SDK build mismatch; an initial normal build/test failed before source compilation. A process-local temporary VFS overlay suppressing only the duplicate module map allowed the actual test compile and app build with the existing MacOSX15.2 SDK. No global toolchain changes. The repository build script assumes a compatible standard macOS toolchain and does not apply this machine-specific workaround.
- Original own Golos HUD and modifier definitions from the 2026-12-07 archived cloud source are retained. The public preview has a separate bundle ID and explicitly does not claim binary parity with the separately installed Golos 1.8.

This package is a clean unpublished source candidate. No prior private git history, application configuration, credentials, real audio, activity logs, models, vendor binaries, or installed applications belong in the public repository. Independent source/privacy review and explicit publishing authorization must be complete before release. No prebuilt app artifact is included.
