# Sign Builds with the Developer Certificate
<!-- markdownlint-disable MD013 -->

## Prompt

> I got an auth prompt

Follow-up:

> look into that

Context: each Hermes build was signed ad hoc, so macOS treated every rebuild as a different app and asked before letting it read the saved Pandora password from the Keychain. Continues `2026-12-11T154948-0500_verify-merge-and-polish-login-and-stations.md`.

## Agent

- Agent: Claude Code
- Model: claude-opus-5-5
- Session: <https://claude.ai/code/session_01Rr64GrBZEwUQucsivkDS4R>

## Commands Executed

1. Ran:

   ```bash
   codesign -dvv /Applications/Hermes.app 2>&1 | grep -E 'Identifier|Authority|TeamIdentifier|Signature|Info.plist'
   security find-identity -v -p codesigning
   ```

   - Both the installed app and the Debug build were ad hoc. Two "Apple Development" identities exist; `security find-identity -p codesigning` showed the older one is revoked.

2. Read `Config/*.xcconfig`, `Config/Hermes.entitlements`, `HermesWidget/HermesWidget.entitlements`, the `install` target in `Makefile`, and the signing settings in `Hermes.xcodeproj/project.pbxproj`.
   - The app group `4D22XL743H.com.alexcrichton.hermes` was hard-coded with the upstream maintainer's team ID in both entitlements files and in `Sources/Shared/NowPlayingSnapshot.swift`.

3. Edited both entitlements files to use `$(TeamIdentifierPrefix)com.alexcrichton.hermes`; added `HermesAppGroupIdentifier` with the same value to `Resources/Hermes-Info.plist` and `HermesWidget/Info.plist`; edited `NowPlayingWidgetConfiguration.appGroupIdentifier` to read that key, falling back to the old constant.

4. Created the git-ignored `Config/DebugSigning.local.xcconfig` (manual signing with the valid certificate's SHA-1 and the user's team). The first attempts failed: the revoked certificate was picked, then the person ID from the certificate name was used instead of the real team ID (OU).

5. Ran:

   ```bash
   xcodebuild -project Hermes.xcodeproj -configuration Release -xcconfig Config/LocalInstallSigning.xcconfig -scheme Hermes build -quiet
   ```

   - Exit 0. App and widget are signed by the developer certificate, entitlements and Info.plist agree on the app group, `codesign --verify --deep --strict` passes, and the designated requirement is certificate-based rather than a per-build hash.

6. Edited `Hermes.xcodeproj/project.pbxproj` to remove the widget's Debug `CODE_SIGN_STYLE = Automatic`, which conflicted with manual signing from the local config.

7. Ran a plain Debug build with the local config moved aside (ad-hoc default) and with it in place; both exit 0.

8. Ran:

   ```bash
   cd /Users/rob.light/Sandbox/github/Hermes-merge && make test >| /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/test-sign.log 2>&1; echo exit=$?
   ```

   - Exit 0: 352/352 Swift Testing, 152/152 XCTest.

9. Committed `fc3eadc take the app group team prefix from the signing team`; the local signing file stays uncommitted.

## Summary of Work Performed

- The app group now follows whichever team signs the build, so the app and widget can share data under any developer's signature, not only the upstream maintainer's.
- Local builds on this Mac are signed with the user's Apple Development certificate through the git-ignored local config, giving every build the same identity, so the Keychain stops asking after each rebuild.
- The default ad-hoc build without a local config still works.

## Notes

- Keychain items saved by ad-hoc builds are tied to that one build. The first launch of a developer-signed build asks once more; choosing "Always Allow" covers all later builds signed with the same certificate.
- The revoked duplicate certificate can be deleted from the login keychain to avoid confusion.
