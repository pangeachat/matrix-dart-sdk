@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';

import 'package:matrix/src/database/database_file_storage_io.dart';

class _Storage with DatabaseFileStorage {
  _Storage(Uri location) {
    fileStorageLocation = location;
    deleteFilesAfterDuration = const Duration(days: 30);
  }
}

/// A directory whose listing is taken a moment before another sweeper deletes
/// [goneBeforeDelete]: what a second store on the same cache folder does.
class _RacedDirectory implements Directory {
  _RacedDirectory(this._inner, this.goneBeforeDelete);

  final Directory _inner;
  final String goneBeforeDelete;

  @override
  String get path => _inner.path;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    final entities = await _inner.list().toList();
    await File(goneBeforeDelete).delete();
    yield* Stream.fromIterable(entities);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('database_file_storage_io');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  File oldFile(String name) {
    final file = File('${dir.path}/$name')..writeAsBytesSync([0]);
    file.setLastModifiedSync(
      DateTime.now().subtract(const Duration(days: 60)),
    );
    return file;
  }

  test(
    'deleteOldFiles tolerates a file another sweeper already deleted',
    () async {
      final gone = oldFile('a_gone');
      final stillThere = oldFile('b_still_there');
      final fresh = File('${dir.path}/c_fresh')..writeAsBytesSync([0]);

      // Built outside the zone, so the real directory is not itself raced.
      final real = Directory(dir.path);
      await IOOverrides.runZoned(
        () => _Storage(dir.uri).deleteOldFiles(0),
        createDirectory: (_) => _RacedDirectory(real, gone.path),
      );

      expect(gone.existsSync(), isFalse);
      expect(
        stillThere.existsSync(),
        isFalse,
        reason: 'the sweep goes on past the missing file',
      );
      expect(fresh.existsSync(), isTrue);
    },
  );
}
