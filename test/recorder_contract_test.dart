import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ogg_record_player/ogg_record_player.dart';
import 'package:ogg_record_player/src/recorder/ogg_opus_recorder_impl.dart';

import 'support/fake_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // One instance for the whole file: the plugin subscribes to the platform's streams once, on first use.
  final FakeOggRecordPlayerPlatform platform = FakeOggRecordPlayerPlatform();
  OggRecordPlayerPlatform.instance = platform;

  setUp(platform.reset);

  OggOpusRecorderPluginImpl createRecorder() {
    final OggOpusRecorderPluginImpl recorder = OggOpusRecorderPluginImpl('/tmp/a.ogg');
    addTearDown(recorder.dispose);
    return recorder;
  }

  group('recorder', () {
    test('start throws and startError is set when the native recorder cannot be created', () async {
      platform.createRecorderError = const OggOpusRecorderException(
        code: OggOpusRecorderException.unknown,
        message: 'no recorder',
      );
      final OggOpusRecorder recorder = createRecorder();

      await expectLater(
        recorder.start(),
        throwsA(
          isA<OggOpusRecorderException>().having((OggOpusRecorderException e) => e.message, 'message', 'no recorder'),
        ),
      );
      expect(recorder.startError?.message, 'no recorder');
      await expectLater(recorder.stop(), completes);
    });

    test('a start failure reported after start() is exposed as startError and ends stop()', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      await recorder.start();
      final int recorderId = platform.lastId;

      platform.emitRecorder(RecorderStartFailedEvent(recorderId: recorderId, error: 'microphone busy'));

      expect(recorder.startError?.code, OggOpusRecorderException.startFailed);
      expect(recorder.startError?.message, 'microphone busy');
      await expectLater(recorder.stop(), completes);
    });

    test('stop waits for the finished event and exposes the recording', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      platform.onStopRecord = (int recorderId) => scheduleMicrotask(
        () => platform.emitRecorder(
          RecorderFinishedEvent(recorderId: recorderId, duration: 1500, waveform: Uint8List.fromList(<int>[1, 2])),
        ),
      );
      await recorder.start();

      await recorder.stop();

      expect(await recorder.duration(), 1.5);
      expect(await recorder.getWaveformData(), <int>[1, 2]);
    });

    test('the same recorder records again after stop and reports the new recording', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      int finishedDuration = 1500;
      platform.onStopRecord = (int recorderId) => scheduleMicrotask(
        () => platform.emitRecorder(
          RecorderFinishedEvent(
            recorderId: recorderId,
            duration: finishedDuration,
            waveform: Uint8List.fromList(<int>[finishedDuration ~/ 500]),
          ),
        ),
      );
      await recorder.start();
      await recorder.stop();

      finishedDuration = 2500;
      await recorder.start();
      await recorder.stop();

      expect(await recorder.duration(), 2.5);
      expect(await recorder.getWaveformData(), <int>[5]);
    });

    test('starting again clears the previous recording until the new one finishes', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      platform.onStopRecord = (int recorderId) => scheduleMicrotask(
        () => platform.emitRecorder(
          RecorderFinishedEvent(recorderId: recorderId, duration: 1500, waveform: Uint8List.fromList(<int>[1])),
        ),
      );
      await recorder.start();
      await recorder.stop();

      await recorder.start();

      expect(await recorder.duration(), 0.0);
      expect(await recorder.getWaveformData(), isEmpty);
    });

    test('start() while the previous recording is still finishing waits for it first', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      final List<String> calls = <String>[];
      platform.onStopRecord = (int recorderId) => Future<void>.delayed(const Duration(milliseconds: 10), () {
        calls.add('finished');
        platform.emitRecorder(
          RecorderFinishedEvent(recorderId: recorderId, duration: 1500, waveform: Uint8List.fromList(<int>[1])),
        );
      });
      platform.onStartRecord = (int recorderId) => calls.add('start');
      await recorder.start();
      calls.clear();

      final Future<void> stopping = recorder.stop();
      await recorder.start();
      await stopping;

      expect(calls, <String>['finished', 'start']);
    });

    test('stop() right after unawaited start() runs after startRecord completes', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      final List<String> calls = <String>[];
      platform
        ..onStartRecord = (int _) async {
          calls.add('start');
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        ..onStopRecord = (int recorderId) {
          calls.add('stop');
          scheduleMicrotask(
            () => platform.emitRecorder(
              RecorderFinishedEvent(recorderId: recorderId, duration: 500, waveform: Uint8List.fromList(<int>[1])),
            ),
          );
        };

      unawaited(recorder.start());
      await recorder.stop();

      expect(calls, <String>['start', 'stop']);
      expect(await recorder.duration(), 0.5);
    });

    test('start() -> stop() -> start() while queued preserves chronological order', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      final List<String> calls = <String>[];
      platform
        ..onStartRecord = (int _) {
          calls.add('start');
        }
        ..onStopRecord = (int recorderId) {
          calls.add('stop');
          scheduleMicrotask(() {
            calls.add('finished');
            platform.emitRecorder(
              RecorderFinishedEvent(recorderId: recorderId, duration: 500, waveform: Uint8List.fromList(<int>[1])),
            );
          });
        };

      unawaited(recorder.start());
      unawaited(recorder.stop());
      await recorder.start();

      expect(calls, <String>['start', 'stop', 'finished', 'start']);
    });

    test('a canceled recording ends stop() instead of leaving it waiting', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      platform.onStopRecord = (int recorderId) =>
          scheduleMicrotask(() => platform.emitRecorder(RecorderCanceledEvent(recorderId: recorderId, reason: 0)));
      await recorder.start();

      await expectLater(recorder.stop(), completes);
    });

    test('stop throws stopTimeout when the native recorder never answers', () async {
      final Duration original = OggOpusRecorderPluginImpl.stopTimeout;
      OggOpusRecorderPluginImpl.stopTimeout = const Duration(milliseconds: 50);
      addTearDown(() => OggOpusRecorderPluginImpl.stopTimeout = original);
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      await recorder.start();

      await expectLater(
        recorder.stop(),
        throwsA(
          isA<OggOpusRecorderException>().having(
            (OggOpusRecorderException e) => e.code,
            'code',
            OggOpusRecorderException.stopTimeout,
          ),
        ),
      );
    });

    test('concurrent stop calls send stopRecord once and dispose during pending stop cancels start', () async {
      final OggOpusRecorderPluginImpl recorder = createRecorder();
      int stopCalls = 0;
      int startCalls = 0;
      final Completer<int> stopCompleter = Completer<int>();
      platform
        ..onStopRecord = (int recorderId) {
          stopCalls++;
          if (!stopCompleter.isCompleted) {
            stopCompleter.complete(recorderId);
          }
        }
        ..onStartRecord = (_) => startCalls++;
      await recorder.start();
      startCalls = 0;

      final Future<void> firstStop = recorder.stop();
      final Future<void> secondStop = recorder.stop();
      final int id = await stopCompleter.future;
      platform.emitRecorder(
        RecorderFinishedEvent(recorderId: id, duration: 1000, waveform: Uint8List.fromList(<int>[1])),
      );
      await Future.wait(<Future<void>>[firstStop, secondStop]);
      expect(stopCalls, 1);

      platform.onStopRecord = (_) {};
      await recorder.start();
      startCalls = 0;
      final Future<void> pendingStop = recorder.stop();
      final Future<void> delayedStart = recorder.start();
      await recorder.dispose();
      await Future.wait(<Future<void>>[pendingStop, delayedStart]);

      expect(startCalls, 0);
    });
  });
}
