# Verify Merge and Polish Login and Station Selection
<!-- markdownlint-disable MD013 -->

## Prompt

> do 1 and 2; how do I test 3

Follow-up:

> do both; can I run it now?

Context: item 1 was keeping `ImageCacheTests` off the network, item 2 the manual login test of the merged build; "do both" covered a clearer sign-in error message, single-click station play, and pushing `merge/djspaceg-master` to the user's fork. Continues `2026-12-11T133311-0500_merge-djspaceg-master.md`.

## Agent

- Agent: Claude Code
- Model: claude-opus-5-5
- Session: <https://claude.ai/code/session_01Rr64GrBZEwUQucsivkDS4R>

## Commands Executed

1. Edited `Sources/Swift/Utilities/ImageCache.swift` to add an `init(session:cache:)` so tests can inject a session; the shared instance is built exactly as before.
2. Edited `HermesTests/Tests/ImageCacheTests.swift` to add `OfflineImageURLProtocol` (404 for most hosts, connection errors for `localhost` and the made-up domain) and use an injected offline cache in all loading tests.
3. Ran:

   ```bash
   cd /Users/rob.light/Sandbox/github/Hermes-merge && xcodebuild -project Hermes.xcodeproj -scheme Hermes build-for-testing -quiet > /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/bft.log 2>&1; echo exit=$?; grep -E ' error: |ImageCache.*warning' /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/bft.log | head
   ```

   - Exit 0.

4. Ran (after the user quit their regular Hermes):

   ```bash
   pgrep -x Hermes; pgrep -x xcodebuild; cd /Users/rob.light/Sandbox/github/Hermes-merge && make test > /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/test.log 2>&1; echo exit=$?
   ```

   - Exit 0: 352/352 Swift Testing, 152/152 XCTest.

5. Ran:

   ```bash
   cd /Users/rob.light/Sandbox/github/Hermes-merge && git add Sources/Swift/Utilities/ImageCache.swift HermesTests/Tests/ImageCacheTests.swift && git commit -q -m "keep image cache tests off the network" && git log --oneline -1 && make run > /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/run.log 2>&1; echo exit=$?; tail -3 /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/run.log; pgrep -x Hermes | while read p; do ps -ww -p $p -o pid=,command=; done
   ```

   - Committed `7917e74`; opened the merged Debug build for the user's manual login test.

6. Ran:

   ```bash
   /usr/bin/log show --last 30m --style compact --info --predicate 'processID == 79899 AND subsystem == "com.alexcrichton.Hermes"' 2>&1 | grep -vE '^(Timestamp|Filtering)' | tail -30
   ```

   - Wrong password: `auth.userLogin` returned code 1002 with Pandora's text "An unexpected error occurred"; password field cleared, no hang. Correct password: login succeeded, stations loaded. Double-click played a station. Username appears only hashed.

7. Edited `Sources/Swift/Services/Pandora/PandoraNetwork.swift` so codes 1001/1002/1011/1012 on `auth.userLogin` show "Incorrect email or password." instead of Pandora's text.
8. Edited `Sources/Swift/Views/SidebarView.swift` to pass `onStationSelected` to `StationsListView`, so a single click plays a station (clicking the station already playing only selects it).
9. Ran:

   ```bash
   cd /Users/rob.light/Sandbox/github/Hermes-merge && make test >| /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/test3.log 2>&1; echo exit=$?
   ```

   - Exit 2: the test host crashed in `AudioStreamerCoreTests.testNormalCompletionAllowsCachedPacketsToDrainAfterTaskClears()` (SIGABRT in `swift_deallocClassInstance` from `Array.removeAll`). This test is from upstream and unrelated to these changes; the crash raised a "Hermes quit unexpectedly" dialog for the `/tmp` test copy.

10. Ran:

    ```bash
    cd /Users/rob.light/Sandbox/github/Hermes-merge && for i in 1 2; do make test >| /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/test-r$i.log 2>&1; echo "run$i exit=$?"; grep -E 'Executed [0-9]+ tests, with|Test run with [0-9]+ tests|^\s+[A-Za-z]+Tests\.test.*\(\)$|TEST EXECUTE' /private/tmp/claude-501/-Users-rob-light-Sandbox-github-Hermes/a549b55b-0e3d-45ad-ada2-2b6cf5ea9c99/scratchpad/test-r$i.log | tail -4; done
    ```

    - Both runs exit 0: 352/352 and 152/152. The audio streamer crash is intermittent.

11. Ran:

    ```bash
    cd /Users/rob.light/Sandbox/github/Hermes-merge && git add Sources/Swift/Services/Pandora/PandoraNetwork.swift && git commit -q -m "show a clear message when pandora rejects a sign-in" && git add Sources/Swift/Views/SidebarView.swift && git commit -q -m "play a station with a single click" && git status -sb | head -3 && f=doc/agent-history/app-hermes-macos/tmp2.md && touch $f && stat -f '%SB' -t '%Y-%m-%dT%H%M%S%z' $f
    ```

12. Ran:

    ```bash
    cd /Users/rob.light/Sandbox/github/Hermes-merge && npx markdownlint-cli2 doc/agent-history/app-hermes-macos/2026-12-11T154948-0500_verify-merge-and-polish-login-and-stations.md 2>&1 | tail -3 && git add doc/agent-history && git commit -q -m "add verification history log" && git push -u fork merge/djspaceg-master 2>&1 | tail -3; git status -sb | head -1; git log --oneline -6
    ```

    - Pushed `merge/djspaceg-master` to the fork. The log file was still empty at that point (a write had failed), so it was filled in and pushed in a follow-up commit.

## Summary of Work Performed

- `ImageCacheTests` no longer reach the internet, which removes the LuLu firewall prompts and the 5-second timeout failure they caused.
- Manual login test of the merged build passed: wrong password rejected and cleared, correct password signed in, stations loaded, playback worked.
- Rejected sign-ins now show "Incorrect email or password." rather than Pandora's vague server text.
- A single click on a station in the main sidebar now plays it.
- `merge/djspaceg-master` pushed to `fork` (roblight/Hermes).

## Notes

- `AudioStreamerCoreTests.testNormalCompletionAllowsCachedPacketsToDrainAfterTaskClears()` crashes intermittently (1 of 4 runs today). It is upstream test code; worth a separate fix.
- The two UI changes passed the test suite but have not yet been tried by hand.
