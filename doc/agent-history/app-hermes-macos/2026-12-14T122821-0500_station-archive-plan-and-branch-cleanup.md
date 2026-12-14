# Station Archive Plan and Branch Cleanup
<!-- markdownlint-disable MD013 -->

## Prompt

> is there a max number of stations allowed

Follow-up:

> couldn't we keep our own station list based on what pandora has?

Follow-up:

> put this into a plan file first

Follow-up:

> why do we have a Hermes-merge folder

Follow-up:

> what's next

Follow-up:

> are all hermes music plans/todos up to date? I'm planning to start a new session

## Agent

- Agent: Claude Code
- Model: claude-opus-5-5
- Session: <https://claude.ai/code/session_01Rr64GrBZEwUQucsivkDS4R>

## Commands Executed

1. Wrote `Documentation/StationArchivePlan.md` and committed it as `add station archive plan` (69082de), then ran `git pull --rebase` and `git push`.
2. Removed the `Hermes-merge` worktree, copied the git-ignored `Config/DebugSigning.local.xcconfig` into the main checkout, folded `merge/djspaceg-master` into `master`, deleted that branch locally and on the fork, and pushed `master` to `fork/master`.
3. Ran:

   ```bash
   git status -sb && git log --oneline -5 && git fetch fork -q && git rev-parse HEAD fork/master && ls doc/agent-history/app-hermes-macos/ && ls Documentation/ && git ls-files | grep -iE 'todo|roadmap|plan' ; git branch -a; sed -n '/[Oo]pen [Qq]uestions/,$p' Documentation/StationArchivePlan.md | head -30
   ```

   - `master` equals `fork/master` at 69082de and the tree is clean.

## Summary of Work Performed

- Pandora caps accounts at 250 stations and silently drops the least-recently-played one. `Documentation/StationArchivePlan.md` describes a local archive that keeps station names and seeds so a dropped station can be recreated.
- All work now lives on `master` in the main checkout; the merge worktree and branch are gone.

## Notes

Open work for the next session, in suggested order:

1. Build step 1 of the station archive. The three open questions at the end of `Documentation/StationArchivePlan.md` are still unanswered; the proposed defaults are start archiving automatically, Archived section collapsed, background seed capture.
2. Bump the app version from 1.3.2d1 with the next user-facing change.
3. The user has not yet tried station search (⌘F) by hand.
4. Investigate "No last station saved" at startup: the last station may only be saved on ⌘Q.
5. `AudioStreamerCoreTests.testNormalCompletionAllowsCachedPacketsToDrainAfterTaskClears` crashes about 1 run in 4 (upstream test).
6. Housekeeping: delete the `fix/playback-and-error-handling` branch (fully in `master`) locally and on the fork, and delete the revoked duplicate Apple Development certificate in Keychain Access.
