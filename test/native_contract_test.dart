import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ogg_record_player/ogg_record_player.dart';
import 'package:ogg_record_player/src/player/ogg_opus_player_impl.dart';

import 'support/fake_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // One instance for the whole file: the plugin subscribes to the platform's streams once, on first use.
  final FakeOggRecordPlayerPlatform platform = FakeOggRecordPlayerPlatform();
  OggRecordPlayerPlatform.instance = platform;

  setUp(platform.reset);

  OggRecordPlayerPluginImpl createPlayer() {
    final OggRecordPlayerPluginImpl player = OggRecordPlayerPluginImpl(
      (OggRecordPlayerPlatform platform) => platform.createPlayerFromBytes(Uint8List(0)),
    );
    addTearDown(player.dispose);
    return player;
  }

  group('getDuration', () {
    test('returns null when the native player does not know the duration', () async {
      platform.duration = null;

      expect(await createPlayer().getDuration(), isNull);
    });

    test('keeps a real zero-second duration apart from an unknown one', () async {
      platform.duration = 0;

      expect(await createPlayer().getDuration(), 0.0);
    });

    test('preserves fractional seconds', () async {
      platform.duration = 12.5;

      expect(await createPlayer().getDuration(), 12.5);
    });
  });

  group('player errors', () {
    test('a native playback failure sets the error state and its code', () async {
      final OggRecordPlayerPluginImpl player = createPlayer();
      await player.getDuration();
      expect(player.state.value, PlayerState.paused);

      platform.emit(
        PlayerStateEvent(
          playerId: platform.lastId,
          state: PlayerState.error,
          position: 0,
          duration: 0,
          speed: 1,
          errorCode: OggOpusPlayerException.invalidFile,
        ),
      );

      expect(player.state.value, PlayerState.error);
      expect(player.error?.code, OggOpusPlayerException.invalidFile);
    });

    test('pause called while player is still creating waits and reaches native pause', () async {
      final List<int> pausedIds = <int>[];
      platform.onPause = pausedIds.add;
      final OggRecordPlayerPluginImpl player = createPlayer();

      await player.pause();

      expect(pausedIds, <int>[platform.lastId]);
    });

    test('getDuration returns null after dispose without calling native getDuration', () async {
      int nativeCalls = 0;
      platform
        ..duration = 5
        ..onGetDuration = (_) => nativeCalls++;
      final OggRecordPlayerPluginImpl player = createPlayer();
      await player.dispose();

      expect(await player.getDuration(), isNull);
      expect(nativeCalls, 0);
    });

    test('currentPosition stops advancing after transitioning to paused', () async {
      final OggRecordPlayerPluginImpl player = createPlayer();
      await player.getDuration();
      final int playerId = platform.lastId;

      platform
        ..emit(PlayerStateEvent(playerId: playerId, state: PlayerState.playing, position: 1, duration: 5, speed: 1))
        ..emit(PlayerStateEvent(playerId: playerId, state: PlayerState.paused, position: 1.5, duration: 5, speed: 1));
      await Future<void>.delayed(const Duration(milliseconds: 25));

      expect(player.currentPosition, 1.5);
    });
  });
}
