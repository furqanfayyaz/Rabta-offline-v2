import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

class Recording {
  Recording(this.path, this.durationMs);
  final String path;
  final int durationMs;
}

class AudioService extends ChangeNotifier {
  static const Duration maxRecording = Duration(seconds: 30);
  static const Duration _minRecording = Duration(milliseconds: 500);

  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _voicePlayer = AudioPlayer();
  final AudioPlayer _fxPlayer = AudioPlayer();
  final AudioPlayer _alarmPlayer = AudioPlayer();

  late final String _startTone;
  late final String _rogerTone;
  late final String _alarmTone;
  late final Directory _tempDir;

  final Stopwatch _clock = Stopwatch();
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _limitTimer;
  Future<bool>? _starting;

  final List<(String id, String path)> _queue = [];
  bool _draining = false;

  bool isRecording = false;
  String? playingId;

  /// Recent microphone levels, 0..1, newest last.
  final List<double> levels = [];

  Duration get elapsed => _clock.elapsed;

  /// True while the microphone is starting or recording.
  bool get busy => isRecording || _starting != null;

  Future<void> init() async {
    _tempDir = await getTemporaryDirectory();
    _startTone = await _writeTone('start.wav', [(880, 70), (1320, 70)]);
    _rogerTone =
        await _writeTone('roger.wav', [(1568, 90), (0, 30), (1175, 120)]);
    _alarmTone = await _writeTone('alarm.wav', [
      for (var i = 0; i < 6; i++) ...[(960, 250), (640, 250)],
    ]);
  }

  /// Synthesises 16-bit mono PCM WAV tones. Each segment is (hertz, ms).
  Future<String> _writeTone(String name, List<(int, int)> segments) async {
    const rate = 16000;
    final samples = <int>[];
    for (final (hz, ms) in segments) {
      final count = rate * ms ~/ 1000;
      for (var i = 0; i < count; i++) {
        // Short fades avoid clicks.
        final fade = min(1.0, min(i, count - i) / 80);
        samples.add(hz == 0
            ? 0
            : (sin(2 * pi * hz * i / rate) * fade * 22000).round());
      }
    }
    final dataSize = samples.length * 2;
    final bytes = ByteData(44 + dataSize);
    void tag(int offset, String text) {
      for (var i = 0; i < text.length; i++) {
        bytes.setUint8(offset + i, text.codeUnitAt(i));
      }
    }

    tag(0, 'RIFF');
    bytes.setUint32(4, 36 + dataSize, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little);
    bytes.setUint16(22, 1, Endian.little);
    bytes.setUint32(24, rate, Endian.little);
    bytes.setUint32(28, rate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    tag(36, 'data');
    bytes.setUint32(40, dataSize, Endian.little);
    for (var i = 0; i < samples.length; i++) {
      bytes.setInt16(44 + i * 2, samples[i], Endian.little);
    }
    final file = File('${_tempDir.path}/$name');
    await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
    return file.path;
  }

  Future<void> _play(AudioPlayer player, String path) async {
    try {
      await player.stop();
      await player.setFilePath(path);
      await player.play(); // Completes when playback ends or is stopped.
      await player.stop();
    } catch (e) {
      debugPrint('Playback failed: $e');
    }
  }

  /// Starts recording into [path]. [onLimit] fires at [maxRecording].
  Future<bool> startRecording(String path, VoidCallback onLimit) {
    if (busy) return Future.value(false);
    return _starting = _start(path, onLimit).whenComplete(() {
      _starting = null;
    });
  }

  Future<bool> _start(String path, VoidCallback onLimit) async {
    try {
      if (!await _recorder.hasPermission()) return false;
      await _voicePlayer.stop(); // Half duplex, like a real radio.
      await _play(_fxPlayer, _startTone);
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 32000,
          sampleRate: 16000,
          numChannels: 1,
          // Our own beeps and alarms must not pause a transmission.
          audioInterruption: AudioInterruptionMode.none,
        ),
        path: path,
      );
      isRecording = true;
      levels.clear();
      _clock
        ..reset()
        ..start();
      _ampSub = _recorder
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen((a) {
        // Map roughly -45..0 dBFS onto 0..1.
        levels.add(((a.current + 45) / 45).clamp(0.05, 1.0));
        if (levels.length > 40) levels.removeAt(0);
        notifyListeners();
      });
      _limitTimer = Timer(maxRecording, onLimit);
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Recording failed: $e');
      return false;
    }
  }

  /// Returns null if nothing usable was recorded.
  Future<Recording?> stopRecording() async {
    // The button may be released while the recorder is still starting.
    await _starting;
    if (!isRecording) return null;
    isRecording = false;
    _clock.stop();
    _limitTimer?.cancel();
    await _ampSub?.cancel();
    notifyListeners();
    String? path;
    try {
      path = await _recorder.stop();
    } catch (e) {
      debugPrint('Stop failed: $e');
    }
    final duration = _clock.elapsed;
    unawaited(_play(_fxPlayer, _rogerTone).then((_) => _drain()));
    if (path == null) return null;
    if (duration < _minRecording) {
      try {
        await File(path).delete();
      } catch (_) {}
      return null;
    }
    return Recording(path, duration.inMilliseconds);
  }

  /// Plays an incoming note after any already queued.
  void enqueue(String id, String path) {
    _queue.add((id, path));
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_queue.isNotEmpty && !isRecording && _starting == null) {
        final (id, path) = _queue.removeAt(0);
        playingId = id;
        notifyListeners();
        await _play(_voicePlayer, path);
        // The effects player may already be sounding our own start beep.
        if (!busy) await _play(_fxPlayer, _rogerTone);
        playingId = null;
        notifyListeners();
      }
    } finally {
      _draining = false;
    }
  }

  /// Manual play / stop from a chat bubble.
  Future<void> togglePlayback(String id, String path) async {
    if (isRecording) return;
    final wasPlaying = playingId == id;
    _queue.clear();
    await _voicePlayer.stop();
    if (!wasPlaying) enqueue(id, path);
  }

  Future<void> startAlarm() async {
    try {
      await _alarmPlayer.stop();
      await _alarmPlayer.setFilePath(_alarmTone);
      await _alarmPlayer.setLoopMode(LoopMode.one);
      unawaited(_alarmPlayer.play());
    } catch (e) {
      debugPrint('Alarm failed: $e');
    }
  }

  Future<void> stopAlarm() => _alarmPlayer.stop();

  @override
  void dispose() {
    _limitTimer?.cancel();
    _ampSub?.cancel();
    _recorder.dispose();
    _voicePlayer.dispose();
    _fxPlayer.dispose();
    _alarmPlayer.dispose();
    super.dispose();
  }
}
