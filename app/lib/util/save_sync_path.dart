/// Encoding for "Save Sync" folder pushes.
///
/// Design (no protocol change — see SAVE_SYNC.md):
///
/// The normal LocalSend protocol already carries a `fileName` that may
/// contain `/` (folder transfers), and the receiver already accepts a
/// `desiredName` with a relative directory prefix. A folder push reuses
/// exactly that, with one addition: every pushed file's name is prefixed
/// with [saveSyncMarker]. The receiver strips the marker, treats the rest
/// as a path *relative to the filesystem root* (`/`), and writes the file
/// there — i.e. to the same absolute path it had on the sender — overwriting
/// any existing file.
///
/// Example:
///   sender file: /storage/emulated/0/Android/data/com.game/files/saves/slot1.dat
///   wire name:   __localsend_save_sync__/storage/emulated/0/Android/data/com.game/files/saves/slot1.dat
///   receiver:    destination "/" + "storage/emulated/0/Android/data/…/slot1.dat"
///                → /storage/emulated/0/Android/data/com.game/files/saves/slot1.dat
///
/// The marker is a reserved segment no real folder transfer produces, so a
/// normal transfer can never be mistaken for a push, and a push is only
/// honoured when the receiver has explicitly enabled it (see
/// `SettingsState.saveSyncAllowFolderPush`); otherwise the request is
/// declined outright.
library;

/// Prefix put in front of every pushed file's wire name.
const String saveSyncMarker = '__localsend_save_sync__';

/// Whether [fileName] (as received in a prepare-upload request) belongs to a
/// Save Sync folder push.
bool isSaveSyncFileName(String fileName) {
  return fileName == saveSyncMarker || fileName.startsWith('$saveSyncMarker/');
}

/// Encodes an absolute sender path as the wire name for a folder push.
/// Returns `null` when the path is not absolute.
String? encodeSaveSyncFileName(String absolutePath) {
  final normalized = absolutePath.replaceAll('\\', '/');
  if (!normalized.startsWith('/')) {
    return null;
  }
  final withoutRoot = normalized.substring(1);
  if (withoutRoot.isEmpty) {
    return null;
  }
  return '$saveSyncMarker/$withoutRoot';
}

/// Strips the marker from a received wire name, returning the path relative
/// to the filesystem root (e.g. `storage/emulated/0/Android/…`).
/// Returns `null` when [fileName] is not a Save Sync name, or when the
/// remainder is empty / tries to escape the root (`..` segment).
String? decodeSaveSyncRelativePath(String fileName) {
  if (!isSaveSyncFileName(fileName)) {
    return null;
  }
  final relative = fileName.substring(saveSyncMarker.length).replaceAll('\\', '/');
  final trimmed = relative.startsWith('/') ? relative.substring(1) : relative;
  if (trimmed.isEmpty) {
    return null;
  }
  // Defence in depth: the receiver's `sanitizeRelativeName` also rejects
  // `..`, but never let an escaped path get that far.
  if (trimmed.split('/').any((segment) => segment == '..')) {
    return null;
  }
  return trimmed;
}

/// Converts a SAF tree URI (as returned by the Android folder picker) to a
/// filesystem path, e.g.
///   `content://…/tree/primary%3AAndroid%2Fdata%2Fcom.game`
///   → `/storage/emulated/0/Android/data/com.game`
/// Returns `null` when the URI cannot be mapped (e.g. a non-primary volume
/// the app cannot address by path — the user should type the path instead).
String? treeUriToFilesystemPath(String treeUri) {
  final index = treeUri.indexOf('/tree/');
  if (index == -1) {
    return null;
  }
  final encoded = treeUri.substring(index + 6);
  final decoded = Uri.decodeComponent(encoded);
  // `primary:Android/data/…` or `<volume-id>:path/…`
  final colon = decoded.indexOf(':');
  if (colon == -1) {
    return null;
  }
  final volume = decoded.substring(0, colon);
  final subPath = decoded.substring(colon + 1);
  if (volume == 'primary') {
    return subPath.isEmpty ? '/storage/emulated/0' : '/storage/emulated/0/$subPath';
  }
  // SD card / secondary volume: /storage/<volume-id>/…
  return subPath.isEmpty ? '/storage/$volume' : '/storage/$volume/$subPath';
}
