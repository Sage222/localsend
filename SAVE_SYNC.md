# Save Sync — one-way manual folder push (Android only)

Push game save folders from one Android device to another, in one tap,
with files landing in the **same folder on the target device, overwriting**
what is already there. This is a **manual push, not a sync**: nothing is
pulled back, nothing runs automatically, and files that exist only on the
target are never deleted.

## Setup (do this on both devices)

1. Install this build on both devices (see "Getting the APK" below).
2. On **both** devices, open the **Save Sync** tab and:
   - Turn on **Allow folder pushes to this device** on the device that will
     *receive* pushes. It is off by default, and a push to a device with it
     off is declined — this is the safety switch, because a push can
     overwrite files anywhere on the device.
   - Tap **All Files Access** and grant it in the system settings. The
     sender needs it to list save folders by path, and the receiver needs
     it to write files back to those same paths.
3. On the **sending** device, create a preset:
   - **New preset** → name it (e.g. "Game X saves").
   - Add folders. Either **Pick folder…** (system picker) or type the full
     path, e.g. `/storage/emulated/0/Android/data/com.example.game/files`.
   - Pick the target device (it must be on the same network with LocalSend
     open at setup time).
   - **Save preset**.

## Pushing

Open the **Save Sync** tab and tap **Push now** on a preset. The normal
LocalSend progress screen shows per-file progress and success/failure.
That is the whole flow — the folders and the target are saved, so a repeat
push is one tap.

If the target is offline, the preset stays saved and shows **Offline**; a
push will try its last known address (fingerprint-pinned, so the files
still cannot go to a different device). If that address is stale the
transfer fails with "unreachable" and nothing is sent anywhere else.

## What happens on the target

- Files are written to the **same absolute path** they had on the sender
  (e.g. sender
  `/storage/emulated/0/Android/data/com.game/files/saves/slot1.dat` →
  target `/storage/emulated/0/Android/data/com.game/files/saves/slot1.dat`).
- Missing folders on the target are created.
- An existing file at that path is **overwritten** (truncated and replaced).
  There is no backup and no "file (1)" copy.
- Files that exist only on the target are left alone.
- Empty folders are not sent (a folder with no files in it produces
  nothing to push).
- If a file cannot be written (e.g. permission denied), that file fails
  and is reported; the other files still transfer.

## Permissions — read this before expecting Android/data to work

Android is the limiting factor here, not LocalSend:

- **Most shared-storage folders work** with All Files Access:
  `/storage/emulated/0/<game>/…`, `/storage/emulated/0/Games/…`,
  `/storage/emulated/0/Android/obb/…` (usually), and similar.
- **`Android/data/<other-app>/…` is restricted by Android itself.**
  Since Android 11, even All Files Access does not let one app read or
  write another app's `Android/data` folder, and the system folder picker
  will not let you select it either. If your game's saves live there,
  this push will fail for those files with a permission error. That is an
  Android platform restriction, not a bug in this feature. Workarounds
  that exist in the wider Android world — root, or Shizuku — are **not**
  implemented here.
- **SD-card targets** (`/storage/XXXX-XXXX/…`): writing goes through the
  Storage Access Framework path in LocalSend, which creates a new document
  rather than truncating in place, so overwriting there may produce a
  renamed copy instead of replacing the file. Primary storage
  (`/storage/emulated/0`) is the tested path.

## How it works (for developers)

No new protocol and no Rust changes. The existing LocalSend v2 protocol
already carries a `fileName` that may contain `/` (folder transfers), and
the receiver already accepts a `desiredName` with a relative directory
prefix.

- **Sender** (`app/lib/provider/save_sync_provider.dart`): enumerates each
  saved folder recursively with `dart:io`, builds normal `CrossFile`s
  whose wire name is
  `__localsend_save_sync__/<absolute path without the leading />`, and
  starts a normal session via `sendProvider.startSession` — so checksums,
  progress, retry and the progress page are all the stock ones.
- **Receiver** (`app/lib/provider/network/server/controller/receive_controller.dart`):
  a request where *every* file name carries the marker is a folder push.
  If `SettingsState.saveSyncAllowFolderPush` is off, the request is
  declined before any session is created. If it is on, the request is
  auto-accepted with destination directory `/` and the marker stripped,
  so `storage/emulated/0/…` resolves to the same absolute path.
- **Overwrite** (`packages/localsend_isolates/lib/src/task/server/file_saver.dart`,
  `…/isolate/child/server_isolate.dart`): folder pushes pass
  `overwriteExisting: true` through `HttpServerReceiveConfig` into
  `prepareFileSaveTarget`/`digestFilePathAndPrepareDirectory`, which
  skips the normal "save as `file (1)`" numbered-name behaviour and
  returns the exact path. Normal receives are untouched (default `false`).
- **Presets** (`app/lib/model/save_sync_preset.dart`,
  `app/lib/provider/save_sync_provider.dart`): stored as JSON in
  SharedPreferences (`ls_save_sync_presets`). The target is stored by
  **fingerprint** (the stable identity LocalSend already uses for
  favourites) plus alias and last-known IP/port/HTTPS for the offline
  fallback. The UI resolves the fingerprint against currently discovered
  devices and shows the preset as Offline — never deleted — when it is
  not found.
- **UI** (`app/lib/pages/tabs/save_sync_tab.dart`, `HomeTab.saveSync`):
  a dedicated tab; the existing Send/Receive UI is untouched. Strings are
  hardcoded English rather than slang keys (adding slang keys needs the
  slang codegen run).
- **Android** (`app/android/app/src/main/AndroidManifest.xml`):
  `MANAGE_EXTERNAL_STORAGE` ("All Files Access") declared. Note: Google
  Play restricts this permission for store-distributed apps — this build
  is meant to be sideloaded from the APK below, not published to Play.

## Getting the APK

No signing setup is needed. The workflow
`.github/workflows/build-save-sync-apk.yml` builds a **debug** APK on
every push to `main` (and on demand):

1. GitHub repo → **Actions** tab → **Build Save Sync APK (Android debug)**.
2. Open the latest run (or **Run workflow** to start one).
3. Scroll to **Artifacts** → download **`save-sync-apk`**, unzip it,
   install `app-debug.apk` on your Android device (allow "Install unknown
   apps" for your browser/files app if asked).

Install the same APK on both devices — a folder push only works when the
*receiver* also runs this build (stock LocalSend would treat the files as
a normal transfer into its download folder).

## Manual test steps

1. On device B, enable "Allow folder pushes" + All Files Access.
2. On device A, create a preset with a small test folder (a few small
   files, not a real save yet) and device B as target. Push → files
   appear at the same path on B.
3. Change a file on A, push again → the file on B is replaced, no
   `file (1)` copy appears.
4. Turn off "Allow folder pushes" on B, push from A → the push is
   declined.
5. Turn B's Wi-Fi off (or close the app), push from A → preset shows
   Offline; the push tries the last known address and reports
   unreachable; the preset is still there afterwards.
6. Try a folder under `Android/data/<another app>/` → expect a
   permission failure for those files (see "Permissions" above).

## Known limitations / not implemented

- No automatic sync, scheduling, or pull-back — manual push only, by design.
- No backup of overwritten files on the target.
- No root/Shizuku support, so other apps' `Android/data` folders are
  generally not writable on Android 11+.
- SD-card destinations may not overwrite cleanly (see above).
- No iOS/Desktop support; the tab shows an Android-only notice elsewhere.
- Folder pushes only work between two devices running this build.
