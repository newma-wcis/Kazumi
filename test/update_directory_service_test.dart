import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/update/update_directory_service.dart';
import 'package:kazumi/services/update/update_downloader.dart';
import 'package:logger/logger.dart';
import 'package:path/path.dart' as p;

void main() {
  setUpAll(() => Logger.level = Level.off);

  group('getDefaultUpdateDirectory', () {
    test('returns the temporary directory path by default', () async {
      final temp = Directory(p.join('user', 'Temp'));

      final result = await getDefaultUpdateDirectory(
        temporaryDirectory: () async => temp,
      );

      expect(result, temp.path);
    });
  });

  group('UpdateDirectoryService', () {
    test('returns default directory until a custom directory is selected',
        () async {
      var storedDirectory = '';
      final tempRoot = await Directory.systemTemp.createTemp('kazumi-upd-');
      addTearDown(() => tempRoot.delete(recursive: true));
      final chosenDir = Directory(p.join(tempRoot.path, 'custom'));
      final defaultDir = p.join(tempRoot.path, 'downloads');

      final service = UpdateDirectoryService.forTesting(
        supportsCustomDirectory: true,
        isMacOS: false,
        readDirectory: () => storedDirectory,
        writeDirectory: (value) async => storedDirectory = value,
        writeBookmark: (_) async {},
        defaultDirectory: () async => defaultDir,
        pickDirectory: (_) async => chosenDir.path,
      );

      expect(await service.getUpdateDirectory(), defaultDir);

      final selected = await service.selectDirectory();
      expect(selected, chosenDir.path);
      expect(storedDirectory, chosenDir.path);
      expect(await service.getUpdateDirectory(), chosenDir.path);
      expect(await chosenDir.exists(), isTrue);

      await service.resetDirectory();
      expect(storedDirectory, isEmpty);
      expect(await service.getUpdateDirectory(), defaultDir);
    });

    test('returns null without modifying settings when picker is cancelled',
        () async {
      var storedDirectory = p.join('existing', 'updates');
      final service = UpdateDirectoryService.forTesting(
        supportsCustomDirectory: true,
        isMacOS: false,
        readDirectory: () => storedDirectory,
        writeDirectory: (value) async => storedDirectory = value,
        defaultDirectory: () async => p.join('default', 'downloads'),
        pickDirectory: (_) async => null,
      );

      expect(await service.selectDirectory(), isNull);
      expect(storedDirectory, p.join('existing', 'updates'));
    });

    test('does not persist directory when writability check fails', () async {
      var storedDirectory = '';
      final service = UpdateDirectoryService.forTesting(
        supportsCustomDirectory: true,
        isMacOS: false,
        readDirectory: () => storedDirectory,
        writeDirectory: (value) async => storedDirectory = value,
        defaultDirectory: () async => p.join('default', 'downloads'),
        pickDirectory: (_) async => p.join('readonly', 'updates'),
        ensureWritable: (_) async =>
            throw const FileSystemException('Access denied'),
      );

      await expectLater(
        service.selectDirectory(),
        throwsA(isA<FileSystemException>()),
      );
      expect(storedDirectory, isEmpty);
    });

    test('throws on unsupported platforms when selecting a directory',
        () async {
      final service = UpdateDirectoryService.forTesting(
        supportsCustomDirectory: false,
        isMacOS: false,
        readDirectory: () => '',
        defaultDirectory: () async => p.join('app', 'cache'),
      );

      await expectLater(
        service.selectDirectory(),
        throwsA(isA<UpdateDirectoryException>()),
      );
    });

    test('persists macOS bookmark when selecting a custom directory', () async {
      var storedDirectory = '';
      var storedBookmark = '';
      final chosenPath = p.join('user', 'CustomUpdates');

      final service = UpdateDirectoryService.forTesting(
        supportsCustomDirectory: true,
        isMacOS: true,
        readDirectory: () => storedDirectory,
        writeDirectory: (value) async => storedDirectory = value,
        readBookmark: () => storedBookmark,
        writeBookmark: (value) async => storedBookmark = value,
        defaultDirectory: () async => p.join('default', 'downloads'),
        pickDirectory: (_) async => chosenPath,
        ensureWritable: (_) async {},
        createBookmark: (dir) async {
          expect(dir, chosenPath);
          return 'new-bookmark';
        },
      );

      expect(await service.selectDirectory(), chosenPath);
      expect(storedDirectory, chosenPath);
      expect(storedBookmark, 'new-bookmark');
    });

    test('restores macOS bookmark and updates path when folder moved',
        () async {
      var storedDirectory = p.join('old', 'updates');
      var storedBookmark = 'saved-bookmark';
      final movedDir = Directory(p.join('new', 'updates'));

      final service = UpdateDirectoryService.forTesting(
        supportsCustomDirectory: true,
        isMacOS: true,
        readDirectory: () => storedDirectory,
        writeDirectory: (value) async => storedDirectory = value,
        readBookmark: () => storedBookmark,
        writeBookmark: (value) async => storedBookmark = value,
        defaultDirectory: () async => p.join('default', 'downloads'),
        resolveBookmark: (bookmark) async {
          expect(bookmark, 'saved-bookmark');
          return movedDir;
        },
        startAccessingResource: (_) async => true,
      );

      await service.restoreAccess();
      expect(storedDirectory, movedDir.path);
      expect(await service.getUpdateDirectory(), movedDir.path);
    });

    test('fails with UpdateDirectoryException when macOS access is lost',
        () async {
      var storedDirectory = p.join('custom', 'updates');
      var storedBookmark = 'stale-bookmark';

      final service = UpdateDirectoryService.forTesting(
        supportsCustomDirectory: true,
        isMacOS: true,
        readDirectory: () => storedDirectory,
        writeDirectory: (value) async => storedDirectory = value,
        readBookmark: () => storedBookmark,
        writeBookmark: (value) async => storedBookmark = value,
        defaultDirectory: () async => p.join('default', 'downloads'),
        resolveBookmark: (_) async => throw StateError('stale bookmark'),
      );

      await service.restoreAccess();
      await expectLater(
        service.getUpdateDirectory(),
        throwsA(isA<UpdateDirectoryException>()),
      );

      await service.resetDirectory();
      expect(storedBookmark, isEmpty);
      expect(storedDirectory, isEmpty);
      expect(
        await service.getUpdateDirectory(),
        p.join('default', 'downloads'),
      );
    });
  });

  group('getUpdateDownloadErrorMessage', () {
    test('returns UpdateDirectoryException message directly', () {
      const error = UpdateDirectoryException('更新保存位置访问权限已失效');
      expect(getUpdateDownloadErrorMessage(error), error.message);
    });

    test('reports permission error for update directory', () {
      final code = Platform.isWindows ? 5 : 13;
      final error = FileSystemException(
        'Cannot create file',
        p.join('updates', 'Kazumi.msix'),
        OSError('Permission denied', code),
      );
      expect(
        getUpdateDownloadErrorMessage(error),
        '无法写入更新文件，请检查更新保存位置权限',
      );
    });
  });
}
