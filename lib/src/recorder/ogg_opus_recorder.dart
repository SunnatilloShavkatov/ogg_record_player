import 'package:ogg_record_player/src/errors/ogg_opus_exception.dart';
import 'package:ogg_record_player/src/platform/ogg_record_player_platform_interface.dart';
import 'package:ogg_record_player/src/platform/supported_platform.dart';
import 'package:ogg_record_player/src/recorder/microphone_permission.dart';
import 'package:ogg_record_player/src/recorder/ogg_opus_recorder_impl.dart';

abstract class OggOpusRecorder {
  factory(String path) {
    ensureSupportedPlatform();
    return OggOpusRecorderPluginImpl(path);
  }

  new create();

  /// The microphone permission recording needs, without asking the user.
  static Future<MicrophonePermission> permissionStatus() {
    ensureSupportedPlatform();
    return OggRecordPlayerPlatform.instance.microphonePermission();
  }

  /// Shows the system prompt when it still can (the status is [MicrophonePermission.undetermined] or
  /// [MicrophonePermission.denied]) and answers the resulting permission; otherwise answers the current one.
  /// After [MicrophonePermission.permanentlyDenied] only [openAppSettings] can help.
  static Future<MicrophonePermission> requestPermission() {
    ensureSupportedPlatform();
    return OggRecordPlayerPlatform.instance.requestMicrophonePermission();
  }

  /// Opens the app's page in the system settings, where a refused microphone permission can be granted.
  /// Returns `false` when the page could not be opened.
  static Future<bool> openAppSettings() {
    ensureSupportedPlatform();
    return OggRecordPlayerPlatform.instance.openAppSettings();
  }

  /// Starts recording. Throws an [OggOpusRecorderException] if the platform rejects the request, e.g. with
  /// code [OggOpusRecorderException.permissionDenied] when the microphone permission has not been granted (ask for
  /// it first with [requestPermission]), or
  /// if the native recorder could not be created.
  ///
  /// The same recorder can record again after [stop]: the new recording replaces the file and the previous
  /// [duration] and [getWaveformData]. A call made while a [stop] is still finishing waits for it first.
  Future<void> start();

  /// Stops recording. Returns immediately without a result when [start] failed;
  /// check [startError] to tell that case apart from an empty recording. Throws an
  /// [OggOpusRecorderException] with code [OggOpusRecorderException.stopTimeout] if the native recorder
  /// never reports the finished file.
  ///
  /// A canceled recording (interruption, lost microphone, or a file too short or damaged to keep) also
  /// completes this, with no file, a [duration] of `0.0` and an empty waveform.
  Future<void> stop();

  Future<void> dispose();

  /// The reason [start] failed (the thrown exception, or [OggOpusRecorderException.startFailed] when the native
  /// recorder failed afterwards), or `null` if it has not failed.
  OggOpusRecorderException? get startError;

  /// get the recorded audio waveform data.
  /// must be called after [stop] is called.
  Future<List<int>> getWaveformData();

  /// get the recorded audio duration.
  /// must be called after [stop] is called.
  Future<double> duration();
}
