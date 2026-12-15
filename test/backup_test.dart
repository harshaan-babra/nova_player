import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nova_player/backup.dart';
import 'package:nova_player/m3u.dart';
import 'package:nova_player/song.dart';

Song song(String file) => Song(
  id: file,
  title: 'Title $file',
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(seconds: 61),
  uri: Uri.parse('content://$file'),
  fileName: file,
  mimeType: '',
  path: '/storage/3738-3432/Music/$file',
);

void main() {
  test('backups keep every setting type and the history', () {
    final backup = decodeBackup(
      encodeBackup({
        'theme_id': 'hades',
        'shuffle': true,
        'position_ms': 42,
        'text_scale': 1.0,
        'queue': ['1', '2'],
      }, 'line\n'),
    );
    expect(backup.settings, {
      'theme_id': 'hades',
      'shuffle': true,
      'position_ms': 42,
      'text_scale': 1.0,
      'queue': ['1', '2'],
    });
    expect(backup.settings['text_scale'], isA<double>());
    expect(backup.history, 'line\n');
  });

  test('other files are refused', () {
    for (final text in ['', 'hello', '{"a":1}', '[1]', '{"nova_backup":2}']) {
      expect(() => decodeBackup(text), throwsFormatException, reason: text);
    }
    expect(
      () => decodeBackup(
        '{"nova_backup":1,"settings":{"x":{"y":1}},"history":""}',
      ),
      throwsFormatException,
    );
  });

  test('m3u round trip matches by file name, skipping missing songs', () {
    final library = [song('a.flac'), song('b.mp3'), song('100% Love.mp3')];
    final text = toM3u([library[1], library[0], library[2]]);
    expect(text, contains('#EXTINF:61,Artist - Title b.mp3'));
    expect(text, contains('/storage/3738-3432/Music/b.mp3'));
    expect(fromM3u(text, library), [library[1], library[0], library[2]]);
    expect(fromM3u('C:\\Music\\A.FLAC\r\nmissing.mp3\n#comment\n', library), [
      library[0],
    ]);
    expect(fromM3u('file:///x/b%2Emp3', library), [library[1]]);
    expect(fromM3u('x/C%20%26%20D.mp3', [song('C & D.mp3')]), hasLength(1));
    expect(fromM3u('x/caf%E9.mp3', library), isEmpty); // not UTF-8
  });

  test(
    'restore replaces settings and history, or changes no setting',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final dir = Directory.systemTemp.createTempSync('nova_restore');
      addTearDown(() => dir.deleteSync(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.novaplayer/music_library'),
            (call) async => call.method == 'getFilesDir' ? dir.path : null,
          );
      SharedPreferences.setMockInitialValues({'theme_id': 'old', 'gone': 1});
      final backup = encodeBackup({'theme_id': 'new', 'shuffle': true}, 'l\n');

      // A folder where the log goes makes the history write fail.
      final log = Directory('${dir.path}/listening_history.jsonl')
        ..createSync();
      await expectLater(restoreBackup(backup), throwsA(anything));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_id'), 'old');
      expect(prefs.getInt('gone'), 1);

      log.deleteSync();
      await restoreBackup(backup);
      expect(prefs.getKeys(), {'theme_id', 'shuffle'});
      expect(prefs.getString('theme_id'), 'new');
      expect(File(log.path).readAsStringSync(), 'l\n');
    },
  );

  test('automatic backups are dated, weekly', () {
    expect(
      autoBackupName(DateTime(2026, 12, 9, 15)),
      'nova-auto-backup-2026-12-09.json',
    );
    final now = DateTime(2026, 12, 9);
    expect(autoBackupDue(null, now), isTrue);
    expect(autoBackupDue(DateTime(2026, 12, 3), now), isFalse);
    expect(autoBackupDue(DateTime(2026, 12, 2), now), isTrue);
  });
}
