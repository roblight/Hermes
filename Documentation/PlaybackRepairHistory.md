# Playback and Error Handling Repair

## Summary

Hermes displayed a generic error in station dialogs and could select a station
without starting its audio stream. This work traced both behaviors through the
Swift notification and playback paths, fixed their root causes, and added a
one-command development launch path.

## Investigation

`make-dev.log` showed successful Pandora requests with HTTP 200 responses. It
did not contain a Pandora API failure or application crash. The final entries
showed a normal AppKit termination, so the visible failures came from local UI
and playback state handling rather than network connectivity.

The error notification bridge only accepted string values. Pandora and test
code can also provide bridged `Error` or `NSError` values, which left station
dialogs without a useful message.

Playback also depended on the static `playOnStart` flag. On the first station
selection, that branch could update the selected and playing state without
calling `Station.play()`, leaving the UI looking active while no stream began.

## Changes

* Added a shared notification error extractor for `err` and `error` payloads.
* Supported `String`, `Error`, and `NSError` notification values.
* Updated station add and edit dialogs to display the extracted Pandora error.
* Made explicit station selection always call `Station.play()`.
* Restored the saved station after stations finish loading.
* Kept automatic startup playback controlled by the existing user preference.
* Reset station and playback state when Pandora logs out.
* Removed the redundant logout observer from `MinimalAppDelegate`.
* Added dependency injection for station playback to make startup behavior
  directly testable.
* Removed the obsolete local `Frameworks` search path from the Xcode project.
* Updated the Makefile so `make run` builds and opens the app.
* Added `make dev` to clean, build, launch, and stream Hermes logs.

## Verification

Focused tests cover notification error extraction, playback controller behavior,
startup station restoration with automatic playback enabled and disabled, and
logout state reset.

The focused test suite passed, the Debug build succeeded, and `make run`
successfully opened the generated Hermes app bundle.

## Running Hermes

Build and launch the app with:

```bash
make run
```

For a clean build with live unified logging, use:

```bash
make dev
```
