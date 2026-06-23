# Auth And Loading Repair History

Date: 2026-06-23

This file records the loading and login repair work performed after Hermes
showed a persistent `Loading...` spinner, timed out, then returned to login
with another spinner and repeated authentication errors.

## Reported Symptoms

- App launched through `make dev`.
- Main window stayed on the `Loading...` spinner.
- After a timeout, the app showed a signing-in timeout.
- Login then reported `Invalid username and/or password`.
- Retrying login spun again and eventually showed the same invalid-credentials message.
- The credentials were believed to be correct.

## Log Findings

- `make-dev.log` did not show an app crash.
- The log showed repeated CFNetwork request pairs.
- Small request bodies, around 133 bytes, returned quickly with HTTP 200.
  These matched partner-login style requests.
- Larger request bodies, around 384 bytes, returned after roughly 10 seconds
  with HTTP 200 and small response bodies. These matched user-login style
  requests returning API-level failures, not transport failures.
- The app continued auth/network work after the UI had already timed out.
- The repeated request pattern indicated an auth retry loop rather than a
  one-off UI rendering issue.

## First Fix: Prevent Global Loading From Spinning Forever

Files changed:

- `Sources/Swift/ViewModels/AppState.swift`
- `Sources/Swift/Services/Pandora/PandoraStations.swift`
- `Sources/Swift/ViewModels/StationsViewModel.swift`
- `Sources/Swift/Views/StationsListView.swift`

What was wrong:

- `AppState` could enter `.loading` and wait indefinitely for stations/auth callbacks.
- Station fetch failures could fail to produce a state transition.
- Some station response failures were silently ignored.

How it was fixed:

- Added a loading watchdog in `AppState`.
- Added `enterLoadingState(reason:)` so loading states consistently start a
  timeout.
- Added `cancelLoadingTimeout()` when stations load, logout happens, or an
  error is handled.
- Made station refresh report whether the request actually started.
- Posted a Pandora error for malformed station responses instead of silently returning.
- Made station refresh clear loading/refreshing flags when startup fails.

Expected result:

- The app should not stay on the global `Loading...` screen forever.
- If auth or station loading does not complete, the user should see a concrete
  error instead of an infinite spinner.

## Second Fix: Prevent Login Button Spinner From Sticking

Files changed:

- `Sources/Swift/ViewModels/LoginViewModel.swift`
- `Sources/Swift/ViewModels/AppState.swift`
- `HermesTests/Tests/LoginViewModelTests.swift`
- `HermesTests/Tests/AppStateFactoryTests.swift`

What was wrong:

- `LoginViewModel.authenticate()` treated `pandora.authenticate(...) == true`
  as success, but that only meant the request was started.
- The method returned while `isLoading` remained true.
- If Pandora later failed or never posted a completion notification, the login
  spinner stayed active.
- Old auth callbacks could arrive after the UI had already timed out and
  reopen `.loading`.
- Credentials were being persisted before Pandora had confirmed authentication.

How it was fixed:

- Changed `LoginViewModel.authenticate()` to wait for an actual auth success,
  auth error, or timeout notification.
- Added `LoginAuthenticationWaiter` to bridge Pandora notifications into the
  async login flow.
- Added a 30-second login timeout.
- Cleared `isLoading` on success, failure, and timeout.
- Persisted credentials only after verified authentication success.
- Added stale-auth guarding in `AppState.handleAuthentication()`.
- Cleared login loading state when auth errors arrive.

Expected result:

- The login spinner should clear on success, failure, or timeout.
- A late auth callback from a timed-out request should not reopen the loading screen.
- Failed credentials should not be saved as if login had succeeded.

## Third Fix: Stop Recursive Auth Retry Loops

Files changed:

- `Sources/Swift/Services/Pandora/PandoraNetwork.swift`
- `Sources/Swift/ViewModels/LoginViewModel.swift`
- `Sources/Swift/ViewModels/AppState.swift`
- `HermesTests/Tests/APIResponseParsingTests.swift`
- `HermesTests/Tests/LoginViewModelTests.swift`
- `HermesTests/Tests/AppStateFactoryTests.swift`

What was wrong:

- `PandoraNetwork` retried some auth-related API failures by reading saved
  credentials from `UserDefaults` and Keychain.
- That retry path could run even when the failing request was already
  `auth.userLogin` or `auth.partnerLogin`.
- If saved credentials were stale from a previous failed attempt, Hermes could
  replay stale credentials and loop.
- `AppState.handleAuthenticationFailure()` sent the app to a global error
  screen, which made retry behavior less direct for auth failures.

How it was fixed:

- Added `shouldRetryAuthFailure(code:for:)`.
- Blocked auth retries for `auth.partnerLogin` and `auth.userLogin`.
- Kept retry behavior for non-auth requests with expired tokens or bad sync
  time, capped by the existing retry count.
- Changed auth failures to return directly to `.login`.
- On explicit credential failure codes, cleared the saved username and Keychain
  password for that username.
- On explicit credential failure codes, cleared the password field so the next
  attempt must use freshly entered credentials.

Expected result:

- User-login failures should surface as login errors, not recursive
  saved-credential retries.
- A bad stored password should be removed after an explicit credential failure.
- The user should be able to manually re-enter credentials on the login screen
  without fighting stale auto-login state.

## Fourth Fix: Avoid Silent Auth Callback Failures

Files changed:

- `Sources/Swift/Services/Pandora/PandoraAuth.swift`

What was wrong:

- Several auth callbacks returned early when responses were malformed or
  missing fields.
- Silent returns left the UI waiting for auth completion that would never arrive.

How it was fixed:

- Added `postAuthenticationError(_:)`.
- Posted explicit errors for missing partner login data.
- Posted explicit errors for missing partner tokens.
- Posted explicit errors for invalid sync time.
- Posted explicit errors for missing user login data.
- Posted explicit errors for missing user auth token or user ID.
- Posted explicit errors when subscriber re-login fails to start.
- Posted explicit errors when retry request copying fails after re-authentication.

Expected result:

- Auth parse failures produce a UI-visible error.
- Auth callbacks should not silently strand the app in a loading state.

## Test Updates

Files changed:

- `HermesTests/Mocks/MockPandora.swift`
- `HermesTests/Tests/APIResponseParsingTests.swift`
- `HermesTests/Tests/AppStateFactoryTests.swift`
- `HermesTests/Tests/LoginViewModelTests.swift`
- `HermesTests/Tests/StationsViewModelTests.swift`

Tests added or updated:

- Login success clears loading.
- Login synchronous failure clears loading.
- Login timeout clears loading.
- Credential API error clears password and loading state.
- Loading timeout exits the spinner.
- Stale auth notifications are ignored when not actively authenticating.
- Auth requests do not reset retry counters.
- Auth failures do not retry auth requests.
- Non-auth expired-token failures still retry within the retry limit.
- Station fetch startup failure clears refresh/loading flags.

## Verification Commands Run

The following commands passed during the repair:

```bash
xcodebuild test -scheme Hermes -configuration Debug \
  -destination 'platform=macOS' \
  -only-testing:HermesTests/LoginViewModelTests \
  -only-testing:HermesTests/AppStateFactoryTests \
  -only-testing:HermesTests/APIResponseParsingTests
```

```bash
xcodebuild test -scheme Hermes -configuration Debug \
  -destination 'platform=macOS' \
  -only-testing:HermesTests/StationsViewModelTests \
  -only-testing:HermesTests/MockPandoraTests \
  -only-testing:HermesTests/MockPandoraConfigurationTests
```

```bash
xcodebuild -scheme Hermes -configuration Debug -destination 'platform=macOS' build
```

## Current Run Procedure

Use a clean process and capture logs:

```bash
pkill -x Hermes || true
make dev 2>&1 | tee make-dev.log
```

If Hermes sees an explicit credential failure from Pandora, it should clear the
saved password and return to the login form. Re-enter the password manually
once after that.

## Remaining Notes

- These fixes address UI spinner state, silent auth failures, stale-auth
  callbacks, and local retry loops.
- They do not prove that Pandora still accepts the current device credentials
  or API behavior.
- If valid credentials still fail after stale credentials are cleared, the next
  investigation should inspect the exact Pandora API response code and request
  parameters with safe redaction.
- The app currently uses the `android` Pandora device config by default and
  switches to `desktop` for subscriber re-login.
- The Keychain service is `org.hermesapp.Hermes`, while the app bundle
  identifier is `com.alexcrichton.Hermes`. That difference can matter when
  migrating old saved credentials.
