# Login Failure Repair History

Date: 2026-06-24

This file records the investigation and fixes applied after Hermes consistently
failed to log into Pandora with error code 1001 ("Invalid username and/or
password"), even when the user believed their credentials were correct.

## Reported Symptoms

- App launched and showed the loading spinner.
- Auto-login failed with "Invalid username and/or password".
- Manually entering the password on the login screen failed with the same error.
- `make-dev.log` showed partner login succeeding (partnerId received, syncTime
  valid) but user login returning code 1001 every time.
- The app did not prompt for a fresh password — it silently retried the same
  stored credentials on every launch.

## Investigation

### Logging was invisible

The existing `NSLog` calls in `PandoraAuth` and `PandoraNetwork` appeared as
`(Foundation) <private>` in `log stream` output because macOS privacy rules
redact NSLog string interpolations by default. `print()` statements in
`AppState` were also silent because GUI apps do not write to the captured
stdout in `log stream`.

Fix: replaced diagnostic paths with `Logger` (OSLog) using `privacy: .public`
so auth flow events and Pandora API error codes appear clearly in `log stream`.

### The actual Pandora error code

Once logging was visible, the error showed:

```
Pandora API error: method=auth.userLogin code=1001 message=Invalid username and/or password
```

Partner login was succeeding on every run (partnerId=42, syncTime matched
current clock). The failure was specific to user login.

### Stale credentials were never cleared

Code 1001 (`invalidAuthToken`) was not in the `shouldClearCredentials` check
in `LoginViewModel`. The check only cleared saved credentials for codes 1002,
1011, and 1012. Code 1001 from `auth.userLogin` also indicates a credential
rejection, so the Keychain password was never removed after a failed login.

As a result, every app launch auto-retried the same wrong Keychain password
indefinitely, and the user never got a clean login form to type a fresh one.

### The partner auth token contained special characters

Logging the partner auth token metadata revealed `authTokenHasSpecialChars=true`
(length 26, base64-standard encoding with `/`, `+`, and `=` characters). Two
separate encoding issues were found:

**Issue 1 — JSON slash escaping.**
`JSONSerialization.data(withJSONObject:options:)` with `options: []` (the
default) escapes forward slashes as `\/`. When the partner auth token contained
a `/`, the encrypted request body included `\/` rather than `/`. Pandora's
JSON parser may not handle `\/` correctly, causing the token in the body to
differ from what Pandora issued, resulting in a rejected request reported as a
credential error.

**Issue 2 — URL query encoding.**
The `auth_token` URL parameter was encoded with `.urlQueryAllowed`, which
includes `+`, `=`, and `/` as allowed characters. In a URL query value, `+`
must be percent-encoded as `%2B` (not sent as `+`, which decodes as a space),
and `=` and `/` must also be encoded to avoid being parsed as delimiters.

### Whitespace in token values

Defensive trimming was added when extracting `partnerAuthToken`, `partnerId`,
`userAuthToken`, and `userId` from Pandora JSON responses, guarding against
stray whitespace characters that would silently corrupt token comparisons.

## Fixes Applied

### 1. Visible auth logging (`PandoraAuth.swift`, `PandoraNetwork.swift`)

Replaced `NSLog` in diagnostic paths with `Logger` using `privacy: .public`.
Added log points for:
- Partner login start, success, and syncTime value
- User login start and success
- Pandora API error code and message on any `stat=fail` response

### 2. Credential clearing on code 1001 (`LoginViewModel.swift`)

Added `invalidAuthToken` (code 1001) to the `shouldClearCredentials` check.
When `auth.userLogin` returns 1001, the saved username and Keychain password
are now removed, and the password field is cleared so the next attempt uses
freshly entered credentials.

### 3. JSON slash escaping (`PandoraNetwork.swift`)

Changed the `JSONSerialization` call to use `options: [.withoutEscapingSlashes]`
when building request bodies. This ensures that `/` in partner auth tokens is
sent as a literal `/` in the JSON rather than as `\/`.

### 4. URL query encoding (`PandoraNetwork.swift`)

Replaced `.urlQueryAllowed` with a custom character set that additionally
encodes `+`, `&`, `=`, `?`, and `/`. This ensures all base64 characters in
the `auth_token` query parameter are correctly percent-encoded.

### 5. Token whitespace trimming (`PandoraAuth.swift`)

Applied `.trimmingCharacters(in: .whitespacesAndNewlines)` to all token and ID
values extracted from Pandora JSON responses.

## Root Cause

The immediate root cause was a stale Keychain password. The user's Pandora
account password had been changed externally, but `shouldClearCredentials` did
not handle code 1001, so the wrong password was retried on every launch with no
way for the user to intervene.

The encoding fixes (JSON slash escaping, URL query encoding) are correctness
improvements that would have caused intermittent failures depending on whether
the partner auth token happened to contain `/`, `+`, or `=` on a given run.

## Verification

After applying the fixes:
- The next auto-login failure cleared the Keychain password.
- The login screen appeared with an empty password field.
- The user typed the correct current Pandora password and logged in successfully.
