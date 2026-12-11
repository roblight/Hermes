# Station Archive Plan
<!-- markdownlint-disable MD013 -->

Status: proposed, not started. Branch: `merge/djspaceg-master`.

## Problem

Pandora allows 250 stations per account, free or paid. According to Pandora community moderators, creating a station at the limit makes Pandora silently delete the least-recently-played station. Thumbs are said to come back if the station is recreated, but Hermes forgets a removed station completely, so the user can't tell what was lost or get it back.

## Goal

Hermes keeps its own record of every station it has seen. A station that disappears from Pandora stays visible in an **Archived** section and can be restored with one click.

The plan has two steps. Only step 1 is in scope now; step 2 is described so step 1 doesn't block it.

1. **Archive and restore (this plan).** Snapshot stations locally, show removed ones as archived, recreate one on request.
2. **Seamless swap (later, optional).** Show active and archived stations as one list; playing an archived station recreates it automatically.

## Constraints

- Songs only stream from stations that exist on Pandora. An archived station must be recreated before it can play, which takes a few seconds.
- A recreated station gets a new station ID and token. The archive keeps its own stable ID and links it to the current Pandora station.
- Seeds have to be saved **before** Pandora deletes the station. A station's seeds need one `station.getStation` call each, so they are captured gradually, not all at once.
- Hermes can't tell why a station disappeared (Pandora's limit, or deleted in Pandora's own app or website). Every disappearance is treated as "archived", and the user can delete an archived entry permanently.
- Pandora's API is unofficial. Restoring uses calls Hermes already uses: `station.createStation`, `station.addMusic` and `station.renameStation`.

## Design

### Data stored

A JSON file at `~/Library/Application Support/Hermes/StationArchive.json`, next to the existing playback state written by `PlaybackStateStore`. Tests use the isolated home that `make test` sets up.

```json
{
  "version": 1,
  "stations": [
    {
      "archiveId": "UUID",
      "pandoraStationId": "4359709336671671609",
      "name": "Last Christmas Radio",
      "createdAt": "2024-12-01T00:00:00Z",
      "lastSeenAt": "2026-12-11T21:00:00Z",
      "lastPlayedAt": "2026-12-11T21:05:00Z",
      "seedsCapturedAt": "2026-12-11T21:01:00Z",
      "seeds": [
        { "kind": "artist", "musicToken": "R123", "name": "Wham!" },
        { "kind": "song", "musicToken": "S456", "name": "Last Christmas", "artist": "Wham!" }
      ],
      "artUrl": "https://content-images.p-cdn.com/...",
      "state": "active"
    }
  ]
}
```

`state` is `active` (currently on Pandora) or `archived` (gone from Pandora). QuickMix/Shuffle and shared stations are not archived.

### New pieces

| Piece | Where | Job |
| --- | --- | --- |
| `StationArchive` model and `StationArchiveStore` | `Sources/Swift/Services/StationArchiveStore.swift` | Load, merge and save the JSON file atomically; injectable for tests, like `PlaybackStateStore`. |
| Reconcile step | `StationsViewModel`, after each successful `user.getStationList` | Mark listed stations `active` and update name, art and `lastSeenAt`; mark missing ones `archived`. Never archive everything at once from an empty or failed list. |
| Seed capture | `StationsViewModel` plus `fetchStationInfo` | After a list loads, fetch seeds for up to 5 stations per launch: stations with no seeds first, then least-recently-played, since those are the ones Pandora removes first. Also capture when a station's edit sheet loads its info. |
| Restore | `StationsViewModel.restoreArchivedStation(_:)` | `station.createStation` with the first seed's `musicToken`, then `station.addMusic` for the other seeds, then `station.renameStation` to the saved name, then refresh the list and link the new Pandora station ID. |
| UI | `SidebarView`, `StationsListView` | Collapsible **Archived (N)** section below the active stations, also filtered by station search. Row actions: Restore, Restore and Play, Delete Permanently. Archived stations without seeds show "Can't restore: seeds weren't saved". |

### Edge cases

- **Empty or failed station list:** no reconciling, so a network error can't archive every station.
- **Station deleted in Hermes:** remove it from the archive too. The user chose to delete it.
- **Station renamed:** the archive takes the new name on the next reconcile.
- **Restore when already at 250:** Pandora removes another least-played station. The next reconcile archives it, which is the intended rotation.
- **Restore fails partway** (station created, but adding seeds fails): keep the new station, report which seeds didn't apply, and leave the archive entry linked so a retry adds the rest.
- **Seed tokens no longer valid:** report the failure and keep the entry.
- **Station limit error 1005 on restore:** show "Station limit reached".

## Testing

- Store: round-trip, atomic write, unknown future version ignored safely, corrupt file moved aside rather than lost.
- Reconcile: new, renamed, missing and returning stations; an empty list archives nothing; QuickMix excluded.
- Seed capture: priority order, limit of 5 per launch, no duplicate requests.
- Restore: create, then add music, then rename, using `MockPandora`; partial failure; error 1005.
- UI: source-level checks in the style of `AppStateFactoryTests`, plus search filtering of archived rows.
- Manual: create, delete in Pandora's web app, relaunch Hermes, see it archived, restore and play.

## Out of scope (step 1)

- Seamless swap (step 2).
- Syncing the archive between Macs.
- Backing up thumbs. Pandora keeps them per its moderators; to be verified during manual testing.

## Open questions

1. Should Hermes start archiving every station right away, or only after the user turns it on in Preferences?
2. Should the Archived section be visible by default or start collapsed?
3. Five seed captures per launch fills in about 60 stations over 12 launches. Faster capture, such as one request every few seconds in the background, is possible if that's too slow.
