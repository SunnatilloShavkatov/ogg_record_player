import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ogg_record_player/ogg_record_player.dart';
import 'package:ogg_record_player/src/player/ogg_opus_player_impl.dart';

import 'support/fake_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final FakeOggRecordPlayerPlatform platform = FakeOggRecordPlayerPlatform();
  OggRecordPlayerPlatform.instance = platform;

  test('error is cleared once playback recovers', () async {
    final OggOpusPlayer player = OggRecordPlayerPluginImpl(
      (OggRecordPlayerPlatform platform) => platform.createPlayerFromBytes(Uint8List(0)),
    );
    addTearDown(player.dispose);
    await player.play();

    void emit(PlayerState state, {String? errorCode}) => platform.emit(
      PlayerStateEvent(
        playerId: platform.lastId,
        state: state,
        position: 0,
        duration: 1,
        speed: 1,
        errorCode: errorCode,
      ),
    );

    emit(PlayerState.error, errorCode: OggOpusPlayerException.ioError);
    expect(player.error?.code, OggOpusPlayerException.ioError);

    emit(PlayerState.playing);
    expect(player.state.value, PlayerState.playing);
    expect(player.error, isNull);
  });
}
