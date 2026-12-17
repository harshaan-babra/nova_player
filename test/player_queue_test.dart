import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:nova_player/player_controller.dart';
import 'package:nova_player/song.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song song(String id) => Song(
  id: id,
  title: id,
  artist: 'A',
  album: 'B',
  duration: const Duration(minutes: 3),
  uri: Uri.parse('content://$id'),
  fileName: '$id.flac',
  mimeType: 'audio/flac',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // No Android equalizer: the fake player has none.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    SharedPreferences.setMockInitialValues({});
    JustAudioPlatform.instance = _FakeJustAudio();
    final files = Directory.systemTemp.createTempSync('nova_test').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.novaplayer/music_library'),
          (call) async => call.method == 'getFilesDir' ? files : null,
        );
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('queued songs still play next after shuffle and a removal', () async {
    final library = [for (var i = 0; i < 20; i++) song('s$i')];
    final controller = PlayerController()
      ..songs = library
      ..library = library;
    await controller.playAt(3, autoplay: false);
    await controller.addToQueue(song('q1'));
    await controller.addToQueue(song('q2'));
    await controller.addToQueue(song('q3'));

    await controller.toggleShuffle();
    expect(controller.currentSong!.id, 's3');
    expect(ids(controller.upNext.take(3)), ['q1', 'q2', 'q3']);
    // The rest is the whole list, each song once, the playing one left out.
    expect(
      ids(controller.upNext.skip(3)).toSet(),
      {for (final s in library) s.id}..remove('s3'),
    );

    await controller.removeUpcomingAt(1);
    expect(ids(controller.upNext.take(2)), ['q1', 'q3']);

    await controller.toggleShuffle();
    expect(ids(controller.upNext.take(3)), ['q1', 'q3', 's4']);
  });
}

List<String> ids(Iterable<Song> songs) => [for (final s in songs) s.id];

/// Keeps a playlist's length and the playing index, like the real player.
class _FakeJustAudio extends JustAudioPlatform {
  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      _FakePlayer(request.id);

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();
}

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id);

  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final _data = StreamController<PlayerDataMessage>.broadcast();
  int _length = 0;
  int? _index;

  void _emit() => _events.add(
    PlaybackEventMessage(
      processingState: _length == 0
          ? ProcessingStateMessage.idle
          : ProcessingStateMessage.ready,
      updateTime: DateTime.now(),
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
      duration: const Duration(minutes: 3),
      icyMetadata: null,
      currentIndex: _index,
      androidAudioSessionId: null,
    ),
  );

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => _data.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final source = request.audioSourceMessage;
    _length = source is ConcatenatingAudioSourceMessage
        ? source.children.length
        : 1;
    _index = request.initialIndex ?? 0;
    _emit();
    return LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
    ConcatenatingInsertAllRequest request,
  ) async {
    final count = request.children.length;
    if (_index != null && request.index <= _index!) _index = _index! + count;
    _length += count;
    _emit();
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    ConcatenatingRemoveRangeRequest request,
  ) async {
    final count = request.endIndex - request.startIndex;
    if (_index != null && request.endIndex <= _index!) {
      _index = _index! - count;
    }
    _length -= count;
    _emit();
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    if (request.index != null) _index = request.index;
    _emit();
    return SeekResponse();
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async => PlayResponse();

  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async => SetAutomaticallyWaitsToMinimizeStallingResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async => SetShuffleOrderResponse();

  @override
  Future<AudioEffectSetEnabledResponse> audioEffectSetEnabled(
    AudioEffectSetEnabledRequest request,
  ) async => AudioEffectSetEnabledResponse();

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async =>
      DisposeResponse();
}
