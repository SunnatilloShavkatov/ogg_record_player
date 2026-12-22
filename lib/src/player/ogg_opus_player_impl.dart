import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:ogg_record_player/src/errors/ogg_opus_exception.dart';
import 'package:ogg_record_player/src/platform/ogg_record_player_platform_interface.dart';
import 'package:ogg_record_player/src/platform/platform_event_router.dart';
import 'package:ogg_record_player/src/platform/platform_events.dart';
import 'package:ogg_record_player/src/player/ogg_opus_player.dart';
import 'package:ogg_record_player/src/player/player_state.dart';

OggRecordPlayerPlatform get _platform => OggRecordPlayerPlatform.instance;

final class OggRecordPlayerPluginImpl extends OggOpusPlayer {
  /// [_create] opens the source on the native side and returns the player id.
  new(this._create) : super.create() {
    subscribeToPlatformEventsIfNeeded();
    scheduleMicrotask(() async {
      if (_disposed) {
        _createCompleter.complete();
        return;
      }
      try {
        _playerId = await _create(_platform);
        if (_disposed) {
          // dispose() was called while we were creating - cleanup native side
          await _platform.disposePlayer(_playerId);
        } else {
          playerEventHandlers[_playerId] = _onStateChanged;
          _playerState.value = PlayerState.paused;
        }
      } on OggOpusPlayerException catch (error) {
        _fail(error);
      } on Object catch (error) {
        // Errors too: an uncompleted _createCompleter would leave every later call waiting forever.
        _fail(OggOpusPlayerException(code: OggOpusPlayerException.unknown, message: error.toString()));
      } finally {
        _createCompleter.complete();
      }
    });
  }

  final Future<int> Function(OggRecordPlayerPlatform platform) _create;

  int _playerId = -1;

  bool _disposed = false;

  OggOpusPlayerException? _error;

  final Completer<void> _createCompleter = Completer<void>();

  final ValueNotifier<PlayerState> _playerState = ValueNotifier<PlayerState>(PlayerState.idle);
  double _position = 0;

  // Monotonic time elapsed since [_position] was last updated by native.
  final Stopwatch _positionStopwatch = Stopwatch();

  double _playbackRate = 1;

  double _duration = 0;

  @override
  OggOpusPlayerException? get error => _error;

  @override
  double get duration => _duration;

  @override
  double get currentPosition {
    if (state.value != PlayerState.playing) {
      return _position;
    }
    final double elapsedSeconds = _positionStopwatch.elapsedMicroseconds / Duration.microsecondsPerSecond;
    final double position = _position + elapsedSeconds * _playbackRate;
    // Between callbacks the extrapolation can run past the end; never report more than the known duration.
    return _duration > 0 && position > _duration ? _duration : position;
  }

  @override
  ValueListenable<PlayerState> get state => _playerState;

  @override
  Future<void> play({bool waitCreate = true}) async {
    if (waitCreate) {
      await _createCompleter.future;
    }
    if (_playerId <= 0 || _disposed) {
      return;
    }
    await _platform.play(_playerId);
  }

  @override
  Future<void> pause() async {
    await _createCompleter.future;
    if (_playerId <= 0 || _disposed) {
      return;
    }
    await _platform.pause(_playerId);
  }

  @override
  Future<void> setPlaybackRate(double speed) async {
    await _createCompleter.future;
    if (_playerId <= 0 || _disposed) {
      return;
    }
    await _platform.setPlaybackSpeed(_playerId, speed);
  }

  @override
  Future<void> dispose() async {
    final bool firstDispose = !_disposed;
    _disposed = true;
    await _createCompleter.future;
    if (firstDispose) {
      // No callback reaches it any more: the create microtask checks _disposed and the handler is removed below.
      _playerState.dispose();
    }
    if (_playerId > 0 && playerEventHandlers.remove(_playerId) != null) {
      await _platform.disposePlayer(_playerId);
    }
  }

  @override
  Future<double?> getDuration() async {
    await _createCompleter.future;
    if (_playerId <= 0 || _disposed) {
      return null;
    }
    return _platform.getDuration(_playerId);
  }

  void _fail(OggOpusPlayerException error) {
    _error = error;
    if (_disposed) {
      return;
    }
    _playerState.value = PlayerState.error;
  }

  void _onStateChanged(PlayerStateEvent event) {
    _position = event.position;
    _duration = event.duration;
    _playbackRate = event.speed;
    // Cleared once a new play() recovered, so error never contradicts the state.
    _error = event.state == PlayerState.error
        ? OggOpusPlayerException(code: event.errorCode ?? OggOpusPlayerException.unknown, message: 'Playback failed')
        : null;
    _positionStopwatch.reset();
    if (event.state == PlayerState.playing) {
      _positionStopwatch.start();
    } else {
      _positionStopwatch.stop();
    }
    // Notify after the fields above so listeners read the fresh position.
    _playerState.value = event.state;
  }
}
