import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../lib/material_core.dart';
import '../lib/src/directory_listing.dart';
import 'support.dart';

const owner = 'synthetic-long-directory-owner';

Directory longRoot(Directory parent, String name) {
  var path = '${parent.path}/$name/中文 % #';
  while (Directory(path).absolute.path.length < 196) {
    final remaining = 196 - Directory(path).absolute.path.length;
    if (remaining == 1) {
      path += 'x';
    } else {
      path += '/${List.filled(remaining > 61 ? 60 : remaining - 1, 'p').join()}';
    }
  }
  return Directory(path);
}

final class FailingDirectory implements Directory {
  FailingDirectory(this.path, this.failure);
  @override
  final String path;
  final Object failure;
  @override
  Directory get absolute => this;
  @override
  Stream<FileSystemEntity> list({bool recursive = false, bool followLinks = true}) {
    expectThat(!recursive && !followLinks, 'listing must never follow links or recurse');
    return Stream<FileSystemEntity>.error(failure);
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> main() async {
  final cases = Cases();
  await cases.run('Windows drive, UNC and extended paths preserve spelling', () async {
    expectThat(windowsMaterialListingPath(r'C:/资料 % #/cache') ==
        r'\\?\C:\资料 % #\cache', 'drive backend must use backslashes');
    expectThat(windowsMaterialListingPath(r'\\server\share\资料/cache') ==
        r'\\?\UNC\server\share\资料\cache', 'UNC conversion');
    expectThat(windowsMaterialListingPath(r'\\?\C:\cache') ==
        r'\\?\C:\cache', 'extended drive must be idempotent');
    expectThat(windowsMaterialListingPath(r'\\?\UNC\server\share\cache') ==
        r'\\?\UNC\server\share\cache', 'extended UNC must be idempotent');
    for (final ambiguous in [r'\\.\pipe\name', r'C:\a\..\b',
        r'C:\a.\b', r'C:\a \b', r'C:\a:stream', r'relative\cache',
        r'C:\NUL\cache', r'C:\aux.txt\cache', r'C:\COM1\cache',
        r'C:\LPT².txt\cache', r'C:\CONIN$\cache', r'C:\a?b\cache']) {
      expectThat(windowsMaterialListingPath(ambiguous) == null,
          'ambiguous path must retain original OS semantics');
    }
  });
  await cases.run('Native listing entities retain logical paths, URI and type', () async {
    final parent = Directory(r'C:\资料 % #\cache');
    const native = r'\\?\C:\资料 % #\cache';
    final file = materialListingEntry(File('$native/file % #.blob'), parent, native);
    final dir = materialListingEntry(Directory('$native/artifacts'), parent, native);
    final link = materialListingEntry(Link('$native/a-link'), parent, native);
    expectThat(file is File && dir is Directory && link is Link,
        'entity types must survive mapping');
    expectThat(dir.uri == Directory('${parent.path}/artifacts').uri,
        'fresh Store compares logical Directory URI');
    expectThat(file.uri.pathSegments.last == 'file % #.blob',
        'basename must not be URI decoded twice');
    for (final bad in [r'\\?\C:\other\file', '$native/..',
        '$native/name.', '$native/name ', '$native/name:stream']) {
      var rejected = false;
      try {
        materialListingEntry(File(bad), parent, native);
      } on FileSystemException {
        rejected = true;
      }
      expectThat(rejected, 'listing must reject an escaping or ambiguous leaf');
    }
  });
  await cases.run('Directory stream errors propagate without becoming empty lists', () async {
    for (final code in [3, 5]) {
      final failure = FileSystemException('synthetic listing failure', null,
          OSError('synthetic OS error', code));
      final logical = FailingDirectory(r'C:\synthetic\cache', failure);
      Object? caught;
      try {
        await IOOverrides.runZoned(
          () => materialDirectoryEntries(logical).toList(),
          createDirectory: (path) => FailingDirectory(path, failure),
        );
      } catch (error) {
        caught = error;
      }
      expectThat(identical(caught, failure), 'preserve original OS error object');
    }
  });
  await cases.run('Real long Store initializes, registers, confirms and reopens', () =>
      inSandbox((sandbox) async {
    final root = longRoot(sandbox, 'lifecycle');
    final partition = '${root.absolute.path}/${sha256.convert(utf8.encode('owner:$owner'))}';
    expectThat(partition.length > 260 && '$partition/artifacts'.length > 270,
        'fixture must reach the actual Windows enumeration failure lengths');
    FileMaterialStore? active;
    try {
      active = await FileMaterialStore.open(root: root, trustedOwnerId: owner);
      expectThat(active.recoveryReport.status == RecoveryStatus.initialized,
          'freshness must use logical URIs');
      final bytes = Uint8List.fromList([0, 1, 128, 255]);
      final operation = '1'.padLeft(64, '0');
      final ref = await active.registerArtifactOnce(
          operationKey: operation, expectedSha256: sha256.convert(bytes).toString(), bytes: bytes);
      // A second operation enumerates an existing blob and exercises native
      // entry.path -> logical FileSystemEntity.type/File.length accounting.
      final secondBytes = Uint8List.fromList([3, 2, 1]);
      final secondRef = await active.registerArtifactOnce(
          operationKey: '2'.padLeft(64, '0'),
          expectedSha256: sha256.convert(secondBytes).toString(), bytes: secondBytes);
      final draft = await active.createDraft(title: 'Synthetic long directory',
          text: 'A blue paper boat.', artifacts: [ref]);
      final updated = await active.updateDraft(materialId: draft.materialId,
          expectedRevision: draft.revision, text: 'The blue paper boat floats.');
      final version = await active.confirmVersion(materialId: updated.materialId,
          expectedRevision: updated.revision);
      await active.close();
      active = null;
      active = await FileMaterialStore.open(root: root, trustedOwnerId: owner);
      expectThat((await active.readVersion(version.versionId)).text == updated.text,
          'persisted version must survive reopening');
      expectThat((await active.readArtifact(ref)).join(',') == bytes.join(','),
          'artifact listing and readback must preserve bytes');
      expectThat((await active.readArtifact(secondRef)).join(',') == secondBytes.join(','),
          'existing-blob capacity enumeration must preserve the second registration');
      final same = await active.registerArtifactOnce(operationKey: operation,
          expectedSha256: sha256.convert(bytes).toString(), bytes: bytes);
      expectThat(same.artifactId == ref.artifactId,
          'long-path recovery must preserve idempotent registration');
    } finally {
      await active?.close();
    }
  }));
  await cases.run('Long fresh Store rejects unexpected on-disk content', () =>
      inSandbox((sandbox) async {
    final root = longRoot(sandbox, 'contaminated');
    final partition = Directory('${root.path}/${sha256.convert(utf8.encode('owner:$owner'))}');
    await partition.create(recursive: true);
    await File('${partition.path}/unexpected.txt').writeAsString('synthetic', flush: true);
    FileMaterialStore? store;
    var rejected = false;
    try {
      store = await FileMaterialStore.open(root: root, trustedOwnerId: owner);
    } on MaterialStoreException catch (error) {
      rejected = error.code == MaterialErrorCode.corruptStore;
    } finally {
      await store?.close();
    }
    expectThat(rejected, 'listing failure must not become an empty/fresh Store');
  }));
  cases.finish();
}
