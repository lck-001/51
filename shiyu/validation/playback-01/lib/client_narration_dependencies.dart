import 'package:client_runtime/client_runtime.dart';
import 'package:learning_core/learning_core.dart';

/// Trusted AppOwner assembly only. No UI, document or Agent payload can build
/// this configuration or obtain the worker's capability through a review port.
/// Absence means ordinary materials have no installed narration provider.
final class ClientNarrationOwnerDependencies {
  const ClientNarrationOwnerDependencies({
    required this.gate,
    required this.worker,
    required this.configuration,
  });
  final NarrationResourceGate gate;
  final NarrationWorker worker;
  final NarrationOwnerConfiguration configuration;
}
