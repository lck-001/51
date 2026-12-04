import 'package:playback_core/playback_core.dart';

/// Read-only Core host policy, separate from binding/load/source validation.
/// Foreground playback does not require the system background-audio host.
bool observedPlaybackHostPolicy(PlaybackSnapshot snapshot) =>
    snapshot.foreground ||
    (snapshot.item?.kind == MediaKind.audio &&
        snapshot.capabilities.backgroundAudio &&
        snapshot.hostReady);
