import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'roman_urdu.dart';

class Transcript {
  Transcript(this.display, this.raw);

  /// Roman script where the speech model answered in Urdu or Hindi script.
  final String display;

  /// Exactly what the model returned.
  final String raw;
}

/// Offline speech-to-text (Whisper via sherpa-onnx) for received voice notes.
class TranscriptionService extends ChangeNotifier {
  static const MethodChannel _device = MethodChannel('rabta/device');
  static const List<String> _modelFiles = [
    'encoder.int8.onnx',
    'decoder.int8.onnx',
    'tokens.txt',
  ];

  /// '' = detect automatically, otherwise 'ur' or 'en'.
  String language = '';

  /// Null until the first transcription is attempted.
  bool? available;
  String? problem;
  bool preparing = false;

  Future<void>? _prepared;
  Future<void> _chain = Future<void>.value();
  late String _dir;

  Future<void> _prepare() => _prepared ??= _copyModel();

  /// Copies the model out of the app bundle on first use (about 160 MB for
  /// the default model), because the native library needs real file paths.
  Future<void> _copyModel() async {
    preparing = true;
    notifyListeners();
    try {
      final support = await getApplicationSupportDirectory();
      _dir = '${support.path}/whisper';
      await Directory(_dir).create(recursive: true);
      for (final name in _modelFiles) {
        final file = File('$_dir/$name');
        if (await file.exists() && await file.length() > 0) continue;
        await _device.invokeMethod<bool>('copyAsset', {
          'asset': 'assets/whisper/$name',
          'dest': file.path,
        });
      }
      available = true;
      problem = null;
    } on PlatformException catch (e) {
      available = false;
      problem = 'Speech model not found in the app. Run '
          'scripts\\fetch_whisper_model.ps1, then rebuild. (${e.message})';
      _prepared = null; // Allow a retry after the user fixes it.
    } catch (e) {
      available = false;
      problem = 'Could not prepare the speech model: $e';
      _prepared = null;
    } finally {
      preparing = false;
      notifyListeners();
    }
  }

  /// Queues [path] (an .m4a voice note). Runs one at a time. Returns null if
  /// transcription is unavailable or failed; see [problem].
  Future<Transcript?> transcribe(String path) {
    final run = _chain.then((_) => _run(path));
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<Transcript?> _run(String path) async {
    try {
      await _prepare();
      if (available != true) return null;

      final pcm = await _device.invokeMethod<Uint8List>('decodeAudio', {
        'path': path,
      });
      if (pcm == null || pcm.length < 2 * 4800) {
        return Transcript('', ''); // Under 0.3 seconds of audio.
      }
      final data = ByteData.sublistView(pcm);
      final samples = Float32List(pcm.length ~/ 2);
      for (var i = 0; i < samples.length; i++) {
        samples[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
      }

      final raw = await Isolate.run(() => _recognize(
            _dir,
            language,
            samples,
          ));
      final text = raw.trim();
      problem = null;
      return Transcript(
          containsNonLatinScript(text) ? romanize(text) : text, text);
    } catch (e) {
      problem = 'Transcription failed: $e';
      debugPrint(problem);
      return null;
    } finally {
      notifyListeners();
    }
  }
}

/// Runs in a background isolate: loading the model and decoding take seconds.
String _recognize(String dir, String language, Float32List samples) {
  sherpa.initBindings();
  final recognizer = sherpa.OfflineRecognizer(
    sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        whisper: sherpa.OfflineWhisperModelConfig(
          encoder: '$dir/encoder.int8.onnx',
          decoder: '$dir/decoder.int8.onnx',
          language: language,
          task: 'transcribe',
        ),
        tokens: '$dir/tokens.txt',
        numThreads: 2,
        debug: false,
      ),
    ),
  );
  final stream = recognizer.createStream();
  try {
    stream.acceptWaveform(samples: samples, sampleRate: 16000);
    recognizer.decode(stream);
    return recognizer.getResult(stream).text;
  } finally {
    stream.free();
    recognizer.free();
  }
}
