import 'dart:async';
import 'dart:typed_data';

import 'package:client_shell/client_shell.dart';
import 'package:learning_core/learning_core.dart';
import 'package:material_core/material_core.dart';

/// Real delegates. Restore the IO zone captured in tester.runAsync; never let
/// Flutter's virtual clock own the real stores' serial actors or owner timers.
final class RealZoneNarrationPort implements NarrationReviewPort {
  RealZoneNarrationPort(this.owner, this.zone);
  final NarrationReviewPort owner;
  final Zone zone;
  @override
  Future<NarrationReviewSession> openCandidate(String id) => zone.run(
    () async => RealZoneNarrationSession(await owner.openCandidate(id), zone),
  );
}

final class RealZoneNarrationSession implements NarrationReviewSession {
  RealZoneNarrationSession(this.inner, this.zone);
  final NarrationReviewSession inner;
  final Zone zone;
  @override
  get view => inner.view;
  @override
  Future<void> refresh() => zone.run(inner.refresh);
  @override
  Future<void> save({
    required int expectedRevision,
    required List<LearningSentenceInput> sentences,
  }) => zone.run(
    () => inner.save(expectedRevision: expectedRevision, sentences: sentences),
  );
  @override
  Future<void> prepareSavedNarration() => zone.run(inner.prepareSavedNarration);
  @override
  Future<void> cancelCurrent() => zone.run(inner.cancelCurrent);
  @override
  Future<void> confirmTextOnly() => zone.run(inner.confirmTextOnly);
  @override
  Future<void> confirmReady() => zone.run(inner.confirmReady);
  @override
  Future<void> confirmExistingMedia() => zone.run(inner.confirmExistingMedia);
  @override
  Future<void> reject() => zone.run(inner.reject);
  @override
  Future<void> previewStart() => zone.run(inner.previewStart);
  @override
  Future<void> previewPlay() => zone.run(inner.previewPlay);
  @override
  Future<void> previewPause() => zone.run(inner.previewPause);
  @override
  Future<void> previewStop() => zone.run(inner.previewStop);
  @override
  Future<void> previewSeek(Duration position) =>
      zone.run(() => inner.previewSeek(position));
  @override
  void editingChanged(bool dirty) =>
      zone.run(() => inner.editingChanged(dirty));
  @override
  void disposeView() => zone.run(inner.disposeView);
}

final class RealZoneMaterials implements MaterialStore {
  RealZoneMaterials(this.inner, this.zone);
  final MaterialStore inner;
  final Zone zone;
  @override
  String get trustedOwnerId => inner.trustedOwnerId;
  @override
  RecoveryReport get recoveryReport => inner.recoveryReport;
  @override
  Future<MaterialDraft> createDraft({
    required String title,
    String text = '',
    Iterable<ArtifactRef> artifacts = const [],
  }) => zone.run(
    () => inner.createDraft(title: title, text: text, artifacts: artifacts),
  );
  @override
  Future<MaterialDraft> readDraft(String id) =>
      zone.run(() => inner.readDraft(id));
  @override
  Future<List<MaterialDraft>> listDrafts() => zone.run(inner.listDrafts);
  @override
  Future<MaterialDraft> updateDraft({
    required String materialId,
    required int expectedRevision,
    String? title,
    String? text,
    Iterable<ArtifactRef>? artifacts,
  }) => zone.run(
    () => inner.updateDraft(
      materialId: materialId,
      expectedRevision: expectedRevision,
      title: title,
      text: text,
      artifacts: artifacts,
    ),
  );
  @override
  Future<MaterialVersion> confirmVersion({
    required String materialId,
    required int expectedRevision,
  }) => zone.run(
    () => inner.confirmVersion(
      materialId: materialId,
      expectedRevision: expectedRevision,
    ),
  );
  @override
  Future<MaterialVersion> readVersion(String id) =>
      zone.run(() => inner.readVersion(id));
  @override
  Future<List<MaterialVersion>> listVersions(String id) =>
      zone.run(() => inner.listVersions(id));
  @override
  Future<ArtifactRef> importArtifact(Uint8List bytes) =>
      zone.run(() => inner.importArtifact(bytes));
  @override
  Future<Uint8List> readArtifact(ArtifactRef ref) =>
      zone.run(() => inner.readArtifact(ref));
  @override
  Future<void> close() => zone.run(inner.close);
}
