import 'package:localsend_app/util/save_sync_path.dart';
import 'package:test/test.dart';

void main() {
  test('encode/decode round-trips a game save path', () {
    const absolute = '/storage/emulated/0/Android/data/com.example.game/files/saves/slot1.dat';
    final encoded = encodeSaveSyncFileName(absolute);
    expect(encoded, '__localsend_save_sync__/storage/emulated/0/Android/data/com.example.game/files/saves/slot1.dat');
    expect(isSaveSyncFileName(encoded!), isTrue);
    expect(decodeSaveSyncRelativePath(encoded), 'storage/emulated/0/Android/data/com.example.game/files/saves/slot1.dat');
  });

  test('normal file names are not mistaken for a folder push', () {
    expect(isSaveSyncFileName('photo.jpg'), isFalse);
    expect(isSaveSyncFileName('folder/photo.jpg'), isFalse);
    expect(isSaveSyncFileName('__localsend_save_sync__photo.jpg'), isFalse);
    expect(decodeSaveSyncRelativePath('photo.jpg'), isNull);
  });

  test('path traversal in a pushed name is rejected', () {
    expect(decodeSaveSyncRelativePath('__localsend_save_sync__/../etc/passwd'), isNull);
    expect(decodeSaveSyncRelativePath('__localsend_save_sync__/storage/../etc/passwd'), isNull);
    expect(decodeSaveSyncRelativePath('__localsend_save_sync__'), isNull);
  });

  test('relative paths cannot be encoded', () {
    expect(encodeSaveSyncFileName('Android/data/game/save.dat'), isNull);
  });

  test('SAF tree URI maps to a filesystem path', () {
    expect(
      treeUriToFilesystemPath('content://com.android.externalstorage.documents/tree/primary%3AAndroid%2Fdata%2Fcom.game'),
      '/storage/emulated/0/Android/data/com.game',
    );
    expect(treeUriToFilesystemPath('content://com.android.externalstorage.documents/tree/primary%3A'), '/storage/emulated/0');
    expect(treeUriToFilesystemPath('/storage/emulated/0/Download'), isNull);
  });
}
