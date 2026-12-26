## 2.11.4

### Fixed
- **iOS:** `RemoteIOInput.swift` no longer produces the "forming UnsafeRawPointer" compiler warning.

## 2.11.3

### Fixed
- **Android:** release builds no longer fail with `missing libopusenc.a` for `x86`. The published package has no 32-bit x86 codec libraries, so the plugin now builds native code only for `armeabi-v7a`, `arm64-v8a` and `x86_64`.

## 2.11.2

### Changed
- **Android:** Media3 1.11.1 → 1.11.2.
- **Dart:** requires `jni` ^1.3.0.

### Fixed
- **iOS:** starting a recording into a directory that is missing or not writable crashed the app; it now reports a start failure.
- **iOS:** playback and recording no longer stay refused until the app restarts when iOS never reports the end of an interruption, or when deactivating the audio session fails.
- **iOS:** a player stops instead of staying `playing` after the media services restart.
- **Android, iOS:** a recording whose last pages could not be written (e.g. the disk filled up) is canceled instead of being reported as finished or crashing the app.
- **Android:** disposing a recorder no longer deletes the file of a new recorder that already records into the same path.
- **Android:** a dismissed or canceled first microphone prompt is no longer reported as `permanentlyDenied`.
- **Android:** the start of a short recording's waveform is no longer flat, an unexpected error while opening a file is reported instead of crashing the app, and a microphone that fails to start is released.
- **Dart:** `OggOpusPlayer.error` is cleared once playback recovers.

## 2.11.1

- **Docs:** added a quick start and badges to the README, added `llms.txt` (usage guide for AI assistants), expanded the package description and topics.

## 2.11.0

### Changed
- **Dart:** removed the `plugin_platform_interface` dependency; `OggRecordPlayerPlatform` is a plain abstract class with a settable static `instance`. Added `ffi` as a direct dependency (used by the generated Darwin bindings).
- **Android:** declared `media3-datasource`, `media3-extractor` and `androidx.annotation` explicitly instead of relying on transitive dependencies, dropped `package=` from the plugin manifest (the namespace lives in `build.gradle.kts`), and regenerated the JNI bindings with jnigen 1.1.1.

### Fixed
- **Android:** `createFrom*` failure strings are now released even when the callback answers after the Dart future already completed.

## 2.10.0

### Fixed
- **Dart:** `OggOpusRecorder.start()` and `stop()` now serialize pending transitions deterministically so back-to-back calls (such as `unawaited(start()); await stop();`) cannot start recording after `stop()` completes; `OggOpusPlayer.pause()` now waits for pending player creation, `getDuration()` returns `null` when disposed, and both platform adapters safely guard recorder event emissions.
- **iOS:** replaced per-buffer `malloc` in the CoreAudio recording callback with a pre-allocated `PCMBufferPool`, moved `AudioQueueStop`/`AudioQueueDispose` teardown onto a dedicated background queue while retaining playback state during disposal, guarded playback timestamps against invalid sample times, and opened `OggOpusReader` off the main thread for URL/byte sources.
- **Android:** extracted `RecorderInput` to serialize `AudioRecord` start/stop/release transitions and bound pooled PCM buffers, kept `OpusAudioRecorder` native JNI methods through R8 (`consumer-rules.pro`), bounded the in-memory `OggOpusDuration` tail search window, and parenthesized C `min`/`max` macros in `utils.h`.

### Changed
- **Dart:** reorganized `lib/src/` into `errors/`, `platform/`, `player/`, and `recorder/` modules (public exports in `lib/ogg_record_player.dart` remain unchanged).
- Lowered package SDK floor to Dart `>=3.13.0` / Flutter `>=3.47.0`, and removed the unused `audio_session` dependency from the example app.

## 2.9.0

### Fixed
- **iOS:** release builds from an archive (`flutter build ipa`, TestFlight, App Store) no longer fail to find the plugin's native symbols. Xcode's default "All Symbols" strip removed the exported `OggRecordPlayerApi` class and block wrappers that Dart looks up by name; the Swift package product is now a dynamic framework (`ogg-record-player.framework`), whose exports survive stripping.

### Added
- Microphone permission without `permission_handler`: `OggOpusRecorder.permissionStatus()`, `OggOpusRecorder.requestPermission()` and `OggOpusRecorder.openAppSettings()`, returning `MicrophonePermission` (`granted`, `denied`, `permanentlyDenied`, `undetermined`). Android asks through the engine's activity over JNI; iOS uses `AVAudioApplication` (`AVAudioSession` before iOS 17) through the Objective-C runtime (ffigen).
- **Example:** no longer depends on `permission_handler`; the app and the Patrol tests use the plugin's own permission API.

### Removed
- **iOS:** CocoaPods support (`ogg_record_player.podspec`). The plugin is Swift Package Manager only; enable it with `flutter config --enable-swift-package-manager`.
- **iOS:** the duplicate `opusenc_set_bitrate.h` outside `include/`.
- **iOS:** stale copies of the opus/opusenc/opusfile headers in the C target; they now come only from the vendored xcframeworks.
- **iOS:** the `MixinServices/Queue.swift` helper.

### Changed
- **iOS:** Swift sources are grouped into `Api/`, `Player/`, `Recorder/`, `AudioSession/`, `Network/` and `Support/`; the ffigen header and block wrapper moved to `ogg_record_player_c/ffi/`.
- **iOS:** the xcframework build scripts (`build-all.sh`, `build-lib*.sh`, `function.sh`) moved to `darwin/scripts/` and resolve their paths from the script location, so they run from any directory.

## 2.8.2

### Fixed
- Apps that run more than one Flutter engine: each engine now has its own players, recorders and listeners on Android and iOS, and closing one engine no longer stops playback or recording in another.

## 2.8.1

### Fixed
- **Android:** callback and listener proxies no longer keep a JNI global reference until the next Dart GC; Dart releases its reference once Kotlin holds the proxy. A state event's error code is released even when its payload is malformed.

### Changed
- **Android:** the `OggRecordPlayerApi` JNI facade is Kotlin (`object` + `@JvmStatic`) instead of Java. Class, method and callback names are unchanged, so the Dart API and JNI signatures stay the same. `tool/jnigen.dart` reads the compiled Kotlin classes from whichever Kotlin mode built them last.
- Example: Gradle daemon on JDK 21 (AGP 9.3.1 lint needs it), foojay resolver 1.0.0, no `android.enableJetifier` or `android.nonFinalResIds=false`.

## 2.8.0

### Changed
- The method channel is gone. Dart now calls the native code directly: on Android through JNI (`jni` + `jnigen`, bindings in `lib/src/bindings/ogg_record_player_api.g.dart`), on iOS through the Objective-C runtime (`objective_c` + `ffigen`, bindings in `lib/src/bindings/ogg_record_player_darwin.g.dart`). The public API (`OggOpusPlayer`, `OggOpusRecorder`, `PlayerState`) is unchanged.
- **Android:** `OggRecordPlayerPlugin` only handles the engine lifecycle; the logic moved to `OggRecordPlayerHost`, behind the `OggRecordPlayerApi` Java facade. `consumer-rules.pro` keeps the facade through R8.
- **iOS:** `OggRecordPlayerPlugin` only handles the engine lifecycle; the logic moved to the `@objc` class `OggRecordPlayerApi`. `PlayerError` has its own file.
- `OggRecordPlayerPlatform.instance` is `AndroidOggRecordPlayer` on Android and `DarwinOggRecordPlayer` elsewhere; `MethodChannelOggRecordPlayer` was removed.
- Listener callbacks are delivered asynchronously, so native code never waits for Dart.

### Added
- Dependencies `jni` and `objective_c`; dev dependencies `jnigen` and `ffigen`. Regenerate the bindings with `dart run tool/jnigen.dart` and `dart run tool/ffigen.dart`.

## 2.7.1

### Changed
- Raised the SDK floor to Dart `>=3.14.0` and Flutter `>=3.50.0`; `analysis_lints` is now `^1.1.1`.
- Example app: moved from the deprecated `package:flutter/material.dart` to `package:material_ui/material_ui.dart`.

## 2.7.0

### Fixed
- A recording that cannot form a valid file (shorter than 250 ms at 16 kHz, or with encoder write errors such as a full disk) is now deleted and reported as `onRecorderCanceled` with reason `4`, instead of being reported as a finished recording with a broken file. `stop()` completes and `duration()` stays `0.0`. On Android a write error cancels the recording as soon as it happens.
- **Android:** Phone calls are detected through the audio focus instead of `PhoneStateListener`, which silently stopped working on Android 12+ without `READ_PHONE_STATE`. No extra permission is needed; a recording cannot start during a call, and another app taking the focus cancels it. Removed unused code (the global recorder `state` and an unused loudness sum in the read loop).
- An `OggOpusRecorder` can record again after `stop()`. On Android a second `start()` used to do nothing and the following `stop()` waited 10 seconds for `STOP_TIMEOUT`; on iOS the second recording's duration and waveform included the first one. `start()` now clears the previous results, and waits for a `stop()` that is still finishing.
- **iOS:** Recordings stop by themselves after 3 minutes, like on Android. A second `start()` while recording no longer opens another audio unit on the same file.
- **Android:** `play()` does nothing while a recording is in progress, like on iOS.
- **iOS:** Microphone buffers still queued when the recorder stops are freed instead of leaked.
- **iOS:** `OggOpusRecorder.dispose()` completes only after the recording released the audio session. A `play()` sent right after disposing an active recorder used to be refused, as if the recording were still running.
- **iOS:** Playback no longer crashes on iOS 15/16 with `EXC_BREAKPOINT` in `CADeprecated::XMachPortServicer::DispatchImpl::~DispatchImpl()` ("dispatch_sync called on queue already owned by current thread") when a player is disposed. The AudioQueue is created with a run loop on a dedicated callback thread instead of `AudioQueueNewOutputWithDispatchQueue`; decoding stays off the main thread.

### Added
- On-device end-to-end tests with Patrol in `example/patrol_test/` (playback, URL errors, recording, reuse, cancel, background, the 3-minute cap), run on a real Android device and the iOS simulator.

- First release on pub.dev: install with `flutter pub add ogg_record_player`. The published package includes the example app's code.
- `LICENSE` includes the BSD notices of the bundled libogg, libopus, libopusenc and opusfile, so Flutter lists them on the app's license page.

### Changed
- **Android:** A player creates its ExoPlayer (playback thread, decoder, AudioTrack) only when first played, or when `getDuration()` cannot read the duration from the Ogg container. Screens with many voice messages no longer hold a decoder per message. The first `play()` of a message now includes the short prepare.
- **iOS:** Recording uses 20 ms audio buffers instead of 5 ms: 4x fewer real-time callbacks and allocations.
- URL downloads fail with `NETWORK_ERROR` after 120 seconds in total on both platforms, not only after 30 seconds without data. Android reads a download with a known length straight into one array instead of copying it at the end.

## 2.6.0

### Fixed
- `getDuration()` now returns `null` instead of `0` when the duration is unknown, on Android and iOS. On Android it waits for the source to be prepared, so it no longer answers too early.
- **Android:** A missing or unwritable recording directory no longer crashes the app from the recorder thread; it surfaces as a start failure.
- **Android:** `onRecorderStartFailed` is now sent, so `startError` is set when the microphone or the output file cannot be opened. A recording that dies because the microphone stops delivering audio now cancels instead of leaving `stop()` waiting.
- **Android:** Local files that are not Ogg streams are rejected with `INVALID_FILE` when the player is created, like on iOS. Playback failures after creation now move the player to `PlayerState.error` with `error` set.
- **iOS:** Recordings shorter than 250 ms (or with encoder write errors) are no longer drained, matching Android, which avoids a libopusenc assertion. A failed recorder start no longer leaks the encoder, its half-written file or the audio unit.
- `OggOpusRecorder.start()` throws, and `startError` is set, when the native recorder could not be created.
- Downloads larger than 32 MiB are rejected with `IO_ERROR` instead of exhausting memory.
- `createRecorder` with an empty path fails with `INVALID_ARGUMENT` on both platforms (Android used to crash on a null path; iOS used code `"3"`).
- **Android:** `onRecorderCanceled` reports a real `reason` (interruption or lost microphone) instead of always `0`. The waveform is built from a snapshot taken on the recording thread, and read buffers are reused instead of allocated on every read.

### Added
- `OggOpusRecorder.stop()` throws `OggOpusRecorderException` with code `STOP_TIMEOUT` if the native recorder never reports the finished file (10 seconds).

## 2.5.0

### Added
- `OggOpusPlayer.warmUp()` pays the native playback setup ahead of the first player without activating the audio session: AudioQueue setup on iOS, the Opus decoder lookup on Android.

### Fixed
- **iOS:** Stop AudioQueue outside its callback queue and stop asynchronously on start failure to avoid blocking pending callbacks and freezing the UI.
- **iOS:** Stop every player and cancel every recorder when the Flutter engine detaches, matching Android.

### Changed
- URL playback downloads fresh audio into memory for every new player on Android and iOS. Removed the 7-day disk cache and shared downloads, and disabled HTTP caching for expiring signed URLs.
- Removed all plugin logging on Dart, iOS and Android, including Android's native `liblog` link.
- **Android:** No longer forces `useLegacyPackaging` on host apps; native libraries follow the app's own packaging setting.
- **Android:** Stripped debug info from the prebuilt opus/ogg static libraries (about 75% smaller package) and compile the JNI glue with `-Os`.
- **iOS:** Vendored codec xcframeworks now ship stripped machine code instead of LTO bitcode with debug info (about 75% smaller), so they no longer depend on the building Xcode's LLVM version. The Darwin build scripts drop `-flto` and run `strip -S`.

## 2.4.1

### Fixed
- Preserve fractional seconds in `getDuration()` on Android and iOS, and return `null` when the player was not created or duration is unavailable.

### Changed
- **Breaking:** `getDuration()` returns `Future<double?>` instead of `Future<int?>`. Update callers and platform implementations to use `double?`.

## 2.4.0

### Fixed
- Improved playback duration reporting and the example app's position and total duration display.
- **iOS:** Resume an interrupted player when iOS permits it, unless the user paused or disposed it during the interruption. Release the session synchronously to avoid a stale deactivation silencing resumed playback.
- **iOS:** Decode into fixed stereo buffers off the main thread, handle Ogg discontinuities without corrupting buffer offsets, and retain the last samples through completion. Remove a player callback retain cycle.
- **Android:** Keep the final playback position at completion and rewind only when replay is requested. Publish coherent state snapshots for buffering, audio focus and speed changes.

### Changed
- Removed unnecessary native playback and recording logs.
- Refreshed the example UI, moved the page into its own file, and removed the example's direct `path` dependency.
- **Android:** Use audio-only Media3 renderers and Ogg-only extraction for release code shrinking; discard unused native codec sections and exports. Arbitrate players within the plugin and release players/recorders on engine detach.
- **Darwin build scripts:** Omit debug information from future release codec builds, retaining LTO and optimized hot paths. Existing vendored archives are unchanged.

## 2.3.0

### Added
- `OggOpusPlayer.file(File)`, `OggOpusPlayer.url(url)` and `OggOpusPlayer.bytes(bytes)`, backed by separate native methods (`createFromFile`, `createFromUrl`, `createFromBytes`; the old `create` is gone). `OggOpusPlayer(path)` picks `url` or `file` from the scheme.
- `OggOpusPlayer.bytes` plays a whole Ogg Opus stream from memory, without a temporary file: `op_open_memory` on iOS, Media3 `ByteArrayDataSource` on Android.
- `OggOpusPlayer.url` downloads `http`/`https` URLs with the same flow on Android and iOS: the file is downloaded once into the cache directory (`ogg_record_player/<sha256 of the URL>.ogg`), played from disk and reused for 7 days, then deleted and downloaded again. Expired files are purged in the background when the plugin starts; concurrent players for the same URL share one download. Downloads that are not Ogg streams are rejected.
- `OggOpusPlayer.error`: an `OggOpusPlayerException` with a platform-independent `code` (`INVALID_ARGUMENT`, `FILE_NOT_FOUND`, `NETWORK_ERROR`, `HTTP_ERROR`, `INVALID_FILE`, `IO_ERROR`, `UNKNOWN`) when the player could not be created.
- `OggRecordPlayerPlatform` (a `PlatformInterface`) with the default `MethodChannelOggRecordPlayer`; `OggOpusPlayer` and `OggOpusRecorder` no longer talk to the method channel directly.
- **Android**: the plugin declares the `INTERNET` permission. A missing local file now fails `create` with `FILE_NOT_FOUND` instead of producing an idle player.
- **Android**: Playback now takes audio focus (`USAGE_MEDIA`, speech content) instead of ignoring it. Starting a voice message pauses other apps' audio, and the player pauses when it loses the focus. A transient loss (for example a call) reports `PlayerState.paused` until playback resumes, so `currentPosition` no longer keeps advancing while the player is silent.
- **iOS**: Playback activates the shared `AVAudioSession` itself (`playback` category, `spokenAudio` mode) when it starts and deactivates it, notifying other apps, when it pauses, stops or ends. An interruption, a recording or another player taking the session pauses it, and `play()` does nothing while a recording owns the session. Apps no longer need `audio_session` (or their own `setActive`) before playing.

### Changed
- **Breaking**: `OggOpusRecorder.start()` throws `OggOpusRecorderException` instead of `PlatformException`, and `startError` is typed `OggOpusRecorderException?` (a native start failure is reported with code `START_FAILED`).

### Removed
- **Breaking**: macOS is no longer supported. The macOS platform, its xcframework slices, `example/macos` and the `AppKit` code paths are gone.

## 2.1.0

### Changed
- **macOS**: Minimum deployment target raised from 10.15 to 11.0 (podspec, `Package.swift`, and the default for `darwin/build-all.sh`).
- Removed the `system_clock` dependency (and its transitive `ffi` dependency). `OggOpusPlayer.currentPosition` is now extrapolated with a Dart `Stopwatch` reset on each native state callback, instead of comparing native and Dart uptime clocks over FFI.
- The native `onPlayerStateChanged` payload no longer includes `updateTime` (Android and iOS/macOS).

### Fixed
- `state` listeners now read the updated `currentPosition` and `duration`; previously the state was notified before the new position was stored.

## 2.0.2

### Fixed
- **Android**: Fixed native abort in `ope_encoder_drain` (`assert(enc->streams == NULL)`) by rebuilding the prebuilt `libopusenc.a` (all ABIs) from libopusenc 0.2.1 with `-DNDEBUG`, and by skipping `ope_encoder_drain` for recordings shorter than 0.25 s or after an encoder write error.

### Added
- `OggOpusRecorder.startError` exposes why `start()` failed (e.g. `PERMISSION_DENIED`), so a failed start can be told apart from an empty recording.
- Example app now requests the microphone permission on Android and surfaces start failures instead of ignoring them.

## 2.0.1

### Fixed
- **Android**: Fixed native crash in `silk_resampler_private_down_FIR` by replacing process-wide global encoder state in C with thread-safe, per-instance native handles (`OpusRecorderContext` with mutex synchronization).
- **Android**: Fixed use-after-free and race conditions occurring during rapid start/stop/cancel recording cycles.
- **Android**: Prevented thread leaks by terminating background `Looper` worker threads (`recordQueue` and `fileEncodingQueue`) upon recorder disposal.
- **Android**: Fixed potential unaligned memory writes in waveform packing and guarded against `Int16.min` integer overflow in `getWaveform2`.

## 2.0.0

### Added
- **macOS**: Added full macOS playback and recording support (`OggOpusPlayer` and `OggOpusRecorder`).
- **macOS**: Configured AudioUnit (`HALOutput`) to capture audio from the system default input device and encode to Opus at 48 kHz.
- **Darwin / SPM**: Migrated from `ios/` to a unified `darwin/` directory (`sharedDarwinSource: true`), enabling Swift Package Manager (SPM) and CocoaPods support for both iOS and macOS from a single package configuration.
- **Darwin**: Rebuilt universal multi-platform xcframeworks (`libogg`, `libopus`, `libopusenc`, `libopusfile`) including iOS (device + simulator) and macOS (`arm64` + `x86_64`) slices.
- **Example**: Added macOS platform runner with audio input entitlements to `example/`.

### Changed
- **BREAKING (Android)**: Migrated to Flutter's built-in Kotlin. The plugin no longer applies the Kotlin Gradle Plugin (`org.jetbrains.kotlin.android`), which removes the "plugins that apply Kotlin Gradle Plugin (KGP)" build warning. Consuming apps must set `android.builtInKotlin=true` in `android/gradle.properties`; otherwise the plugin's Kotlin sources are not compiled. Requires AGP 8.13+ (AGP 9+ recommended).

## 1.5.0

### Added
- **iOS**: Swift Package Manager support (`ios/ogg_record_player/Package.swift`); CocoaPods integration kept working.

### Changed
- **iOS**: Removed duplicate `ios/Frameworks` and stale `ios/Headers`; xcframeworks now live only in `ios/ogg_record_player/Frameworks` (build scripts output there).
- **iOS**: Rebuilt the vendored xcframeworks with libopus 1.5.2 (was 1.3.1) and a 15.0 minimum deployment target.
- **iOS (example)**: Deintegrated CocoaPods from `example/ios` (removed `Podfile`); the example app now builds via Swift Package Manager only, which is what Flutter recommends when every plugin supports SwiftPM. The `ogg_record_player.podspec` itself still ships and is validated with `pod lib lint` — CocoaPods consumers are unaffected.

### Fixed
- **iOS**: `getDuration` is implemented instead of always returning `null`; it reports the file duration in seconds via `op_pcm_total`, matching Android.
- **iOS**: `build-lib*.sh` no longer hardcode the iOS SDK version (resolved via `xcrun`) and build arm64 with `--host=aarch64-apple-darwin`, which fixes the ARMv7 GNU assembly build failure in libopus.
- **iOS**: Replaced the deprecated `AVAudioSession.CategoryOptions.allowBluetooth` with `allowBluetoothHFP` on Swift 6.2+ toolchains.

## 1.4.3

### Fixed
- **Android**: Fixed memory leaks in `PhoneStateListener`, `OggOpusPlayerPlugin` recorders map, and native C encoder on cancel path.
- **Android**: Fixed waveform sampling divisor calculation bug.

## 1.4.2

### Changed
- Package renamed from `one.mixin.oggOpusPlayer` to `uz.plugin.ogg_opus_player`.

## 1.4.1

### Fixed
- **iOS (example)**: Fixed `pod install` error by removing the non-existent `RunnerTests` target from the Podfile.

## 1.4.0


### Changed
- **iOS**: Migrated from CocoaPods to Swift Package Manager (SPM).
- **iOS**: Unified source structure — `Classes/` removed, sources consolidated under `ios/ogg_record_player/Sources/`.
- **iOS**: Replaced direct `import libopus/libopusfile/libopusenc` with `ogg_record_player_c` module (conditional import, compatible with both SPM and CocoaPods).
- **iOS**: Added `opusfile_wrapper.h` — minimal `libopusfile` C interface without `ogg/ogg.h` dependency.
- **iOS (example)**: Removed CocoaPods integration from example app.

## 1.3.0

### Fixed
- **Android**: Fixed native memory leaks in JNI waveform generation (`getWaveform2`) - `bytes` buffer was not freed.
- **Android**: Fixed JNI string leak in `startRecord` - `pathStr` was not released after use.
- **Android**: Fixed ExoPlayer resource leak - added `player.release()` in `destroy()` method.
- **Android**: Made player/recorder maps thread-safe using `Collections.synchronizedMap()`.
- **Android**: Made `generatePlayerId()` thread-safe with `@Synchronized` annotation.
- **Dart**: Fixed player/recorder instances not being removed from global maps on `dispose()`.
- **Dart**: Fixed create-dispose race condition - added `_disposed` flag to prevent zombie objects.
- **Dart/Android**: Prevented `OggOpusRecorder.stop()` from hanging after `startRecord` method-channel failures (for example, permission denial on Android).
- **Dart**: Fixed potential `StateError` from double-completing `_stopCompleter` - added `isCompleted` guard.
- **iOS**: `destroyRecorder` now cancels an active recording before removing it from the plugin dictionary, matching Android cleanup semantics more closely.
- **iOS**: Recorder cancellation now deactivates the shared audio session during cleanup.

### Improved
- Player and recorder lifecycle management is now more robust and prevents memory leaks.
- Better error handling for recorder start failures.

## 1.2.0

- Fixed an iOS recorder crash caused by waveform sample overflow on `Int16.min`.
- Improved waveform generation for empty and constant-amplitude recordings.
- Updated package SDK constraints and development tooling.

## 1.1.0

Ogg voice record package.
