import 'package:client_runtime/client_runtime.dart';
import 'package:learning_core/learning_core.dart';

import 'client_n3_public_narration_scope.dart';
import 'client_narration_dependencies.dart';
import 'loopback_public_narration_worker.dart';

ClientNarrationOwnerDependencies n3PublicNarrationDependencies(
  N3PublicNarrationScope scope,
) {
  final gate = N3PublicNarrationGate(scope);
  return ClientNarrationOwnerDependencies(
    gate: gate,
    worker: _N3PublicSlotWorker(gate, [
      for (final slot in scope.slots)
        LoopbackPublicNarrationWorker(
          endpoint: slot.endpoint,
          capability: slot.capability,
        ),
    ]),
    configuration: NarrationOwnerConfiguration(
      voiceConfig: n3PublicVoice(),
      processingChoice: n3PublicProcessing(),
    ),
  );
}

final class _N3PublicSlotWorker implements NarrationWorker {
  _N3PublicSlotWorker(this.gate, this.workers);
  final N3PublicNarrationGate gate;
  final List<NarrationWorker> workers;
  @override
  Future<NarrationWorkerOutput> run(
    NarrationWorkerInput input, {
    required Future<void> stopRequested,
  }) {
    final slot = gate.claimRun(input);
    return workers[slot].run(input, stopRequested: stopRequested);
  }
}
