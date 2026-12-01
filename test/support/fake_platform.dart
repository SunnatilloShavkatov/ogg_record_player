import 'dart:async';
import 'dart:typed_data';

import 'package:ogg_record_player/ogg_record_player.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

final class FakeOggRecordPlayerPlatform extends OggRecordPlayerPlatform with MockPlatformInterfaceMixin {
  final StreamController<PlayerStateEvent> _playerEvents = StreamController<PlayerStateEvent>.broadcast(sync: true);
  final StreamController<RecorderEvent> _recorderEvents = StreamController<RecorderEvent>.broadcast(sync: true);

  /// Ids are never reused: the plugin keeps its player and recorder maps for the whole test file.
  int _nextId = 1;

  int get lastId => _nextId - 1;

  Exception? createRecorderError;
  double? duration;

  /// Runs after `stopRecord`; a real recorder answers with a finished or canceled event.
  void Function(int recorderId)? onStopRecord;

  FutureOr<void> Function(int recorderId)? onStartRecord;

  void Function(int playerId)? onPause;

  void Function(int playerId)? onGetDuration;

  void reset() {
    createRecorderError = null;
    duration = null;
    onStopRecord = null;
    onStartRecord = null;
    onPause = null;
    onGetDuration = null;
  }

  void emit(PlayerStateEvent event) => _playerEvents.add(event);

  void emitRecorder(RecorderEvent event) => _recorderEvents.add(event);

  @override
  Stream<PlayerStateEvent> get playerStateChanges => _playerEvents.stream;

  @override
  Stream<RecorderEvent> get recorderEvents => _recorderEvents.stream;

  @override
  Future<int> createPlayerFromBytes(Uint8List bytes) async => _nextId++;

  @override
  Future<double?> getDuration(int playerId) async {
    onGetDuration?.call(playerId);
    return duration;
  }

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async => onPause?.call(playerId);

  @override
  Future<void> disposePlayer(int playerId) async {}

  @override
  Future<int> createRecorder(String path) async {
    final Exception? error = createRecorderError;
    if (error != null) {
      throw error;
    }
    return _nextId++;
  }

  @override
  Future<void> startRecord(int recorderId) async => onStartRecord?.call(recorderId);

  @override
  Future<void> stopRecord(int recorderId) async => onStopRecord?.call(recorderId);

  @override
  Future<void> destroyRecorder(int recorderId) async {}
}
