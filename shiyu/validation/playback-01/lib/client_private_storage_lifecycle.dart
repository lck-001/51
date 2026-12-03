/// Actual storage close implementation shared by the production factory and
/// pure integration tests. No picker, Windows lease constructor or native host.
import 'dart:async';

import 'package:learning_core/learning_core.dart';

enum ClientStorageErrorCode {
  notDrained,
  learningNotClosed,
  storesNotClosed,
  shutdownUnconfirmed,
}

final class ClientStorageException implements Exception {
  const ClientStorageException(this.code);
  final ClientStorageErrorCode code;
  @override
  String toString() => 'ClientStorageException(${code.name})';
}

final class ClientPrivateStorageLifecycle {
  ClientPrivateStorageLifecycle({
    required this.learning,
    required this.retireOwner,
    required this.drainOtherWriters,
    required this.closeMaterialStore,
    required this.releaseRootAuthority,
  });
  final FileLearningStore learning;
  final void Function() retireOwner;
  final Future<void> Function() drainOtherWriters,
      closeMaterialStore,
      releaseRootAuthority;
  final List<AsyncError> errors = [];
  String? _mode;
  bool _writersSettled = false,
      _learningClosed = false,
      _materialsClosed = false,
      _authorityReleased = false;
  Future<void>? _draining,
      _learningClosing,
      _materialsClosing,
      _releasing,
      _closing;
  Future<NarrationDrainReport>? _reportingDrain;
  Future<NarrationStoreCloseReceipt>? _learningReporting, _reportingClose;
  NarrationStoreCloseReceipt? _receipt;
  NarrationFailureCloseIntent? _failureCloseIntent;
  bool get writersDrained => _mode == 'normal' && _writersSettled;
  bool get writersSettled => _writersSettled;
  bool get storesClosed => _learningClosed && _materialsClosed;
  bool get authorityReleased => _authorityReleased;
  void _choose(String mode) {
    if (_mode != null && _mode != mode)
      throw const ClientStorageException(
        ClientStorageErrorCode.shutdownUnconfirmed,
      );
    _mode = mode;
  }

  Future<void> drainWriters() {
    _choose('normal');
    return _draining ??= () async {
      retireOwner();
      try {
        await Future.wait([
          drainOtherWriters(),
          learning.drainNarrationOperations(),
        ]);
      } catch (e, s) {
        errors.add(AsyncError(e, s));
        throw const ClientStorageException(
          ClientStorageErrorCode.shutdownUnconfirmed,
        );
      }
      _writersSettled = true;
    }();
  }

  Future<NarrationDrainReport> drainWritersWithReport({
    NarrationFailureCloseIntent? failureCloseIntent,
  }) {
    _choose('settled-report');
    if (_reportingDrain != null &&
        !identical(_failureCloseIntent, failureCloseIntent))
      throw const ClientStorageException(
        ClientStorageErrorCode.shutdownUnconfirmed,
      );
    _failureCloseIntent = failureCloseIntent;
    return _reportingDrain ??= () async {
      retireOwner();
      final core = learning.drainNarrationOperations().catchError((
        Object e,
        StackTrace s,
      ) {
        errors.add(AsyncError(e, s));
      });
      await Future.wait([drainOtherWriters(), core]);
      final report = await learning.readNarrationDrainReport();
      if (!report.coreDrainSettled ||
          (report.unresolvedOperations.isNotEmpty &&
              (failureCloseIntent == null ||
                  report.unresolvedOperations.length != 1 ||
                  report.unresolvedOperations.single !=
                      failureCloseIntent.operationId)))
        throw const ClientStorageException(
          ClientStorageErrorCode.shutdownUnconfirmed,
        );
      _writersSettled = true;
      return report;
    }();
  }

  Future<void> closeLearning() {
    if (_mode != 'normal' || !_writersSettled)
      return Future.error(
        const ClientStorageException(ClientStorageErrorCode.notDrained),
      );
    return _learningClosing ??= () async {
      await learning.close();
      _learningClosed = true;
    }();
  }

  Future<NarrationStoreCloseReceipt> closeLearningWithReport() {
    if (_mode != 'settled-report' || !_writersSettled)
      return Future.error(
        const ClientStorageException(ClientStorageErrorCode.notDrained),
      );
    return _learningReporting ??= () async {
      final intent = _failureCloseIntent;
      final permit = intent == null
          ? await learning.prepareNarrationClose()
          : await learning.prepareNarrationFailureClose(intent);
      final receipt = await learning.closeWithNarrationReport(permit);
      if (!learning.isNarrationCloseReceiptCurrent(receipt))
        throw const ClientStorageException(
          ClientStorageErrorCode.shutdownUnconfirmed,
        );
      _receipt = receipt;
      _learningClosed = true;
      return receipt;
    }();
  }

  Future<void> closeMaterials() {
    if (!_writersSettled || !_learningClosed)
      return Future.error(
        const ClientStorageException(ClientStorageErrorCode.learningNotClosed),
      );
    return _materialsClosing ??= () async {
      await closeMaterialStore();
      _materialsClosed = true;
    }();
  }

  Future<void> releaseAuthority() {
    if (!_writersSettled ||
        !storesClosed ||
        (_mode == 'settled-report' &&
            (_receipt == null ||
                !learning.isNarrationCloseReceiptCurrent(_receipt!)))) {
      return Future.error(
        const ClientStorageException(ClientStorageErrorCode.storesNotClosed),
      );
    }
    return _releasing ??= () async {
      await releaseRootAuthority();
      _authorityReleased = true;
    }();
  }

  Future<void> closeStoresAndAuthority() {
    if (_mode != 'normal' || !_writersSettled)
      return Future.error(
        const ClientStorageException(ClientStorageErrorCode.notDrained),
      );
    return _closing ??= () async {
      await closeLearning();
      await closeMaterials();
      await releaseAuthority();
    }();
  }

  Future<NarrationStoreCloseReceipt> closeStoresAndAuthorityWithReport() {
    if (_mode != 'settled-report' || !_writersSettled)
      return Future.error(
        const ClientStorageException(ClientStorageErrorCode.notDrained),
      );
    return _reportingClose ??= () async {
      final receipt = await closeLearningWithReport();
      await closeMaterials();
      await releaseAuthority();
      return receipt;
    }();
  }
}
