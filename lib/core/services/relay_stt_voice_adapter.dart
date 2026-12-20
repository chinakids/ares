import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'voice_composer_adapter.dart';

/// Dictation through the gateway's relay transcription
/// (`POST /api/audio/transcribe`): records the utterance locally, uploads it
/// once when dictation stops, and inserts the returned transcript.
///
/// Used when the gateway's STT provider is server-side (command providers such
/// as qwen-asr, local Whisper, plugins — `/api/audio/voice-config` reports
/// `streaming: false`), so dictation still works on devices that have no
/// Android speech recognizer.
class RelaySttVoiceComposerAdapter implements VoiceComposerAdapter {
  RelaySttVoiceComposerAdapter({
    required this.transcribe,
    AudioRecorder? recorder,
    Future<Directory> Function()? supportDirectory,
  }) : _recorder = recorder ?? AudioRecorder(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  /// Uploads a `data:audio/mp4;base64,...` clip and returns its transcript.
  final Future<String> Function(String dataUrl) transcribe;
  final AudioRecorder _recorder;
  final Future<Directory> Function() _supportDirectory;

  VoiceStatusCallback? _onStatus;
  VoiceErrorCallback? _onError;
  VoiceResultCallback? _onResult;
  String? _path;
  bool _recording = false;
  bool _disposed = false;
  bool _canceled = false;
  int _generation = 0;

  @override
  Future<bool> get hasPermission async =>
      !_disposed && await _recorder.hasPermission();

  @override
  Future<bool> initialize({
    required VoiceStatusCallback onStatus,
    required VoiceErrorCallback onError,
  }) async {
    if (_disposed) return false;
    _onStatus = onStatus;
    _onError = onError;
    return _recorder.hasPermission(request: true);
  }

  @override
  Future<void> listen({
    required VoiceResultCallback onResult,
    String? localeId,
  }) async {
    if (_disposed) throw StateError('Dictation adapter is disposed');
    if (_recording) throw StateError('Dictation is already listening');
    final generation = ++_generation;
    _canceled = false;
    _onResult = onResult;
    final root = await _supportDirectory();
    final directory = Directory('${root.path}/voice_dictation');
    await directory.create(recursive: true);
    final path =
        '${directory.path}/dictation-${DateTime.now().microsecondsSinceEpoch}.m4a';
    _path = path;
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        sampleRate: 16000,
        numChannels: 1,
        bitRate: 64000,
      ),
      path: path,
    );
    if (_disposed || generation != _generation) return;
    _recording = true;
    _onStatus?.call('listening');
  }

  @override
  Future<void> stop() async {
    if (!_recording) return;
    _recording = false;
    final generation = _generation;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (_) {
      path = null;
    }
    final clip = File(path ?? _path ?? '');
    _path = null;
    _onStatus?.call('stopped');
    if (path == null || !await clip.exists()) return;
    final bytes = await clip.readAsBytes();
    unawaited(clip.delete().catchError((Object _) => clip));
    if (bytes.isEmpty) return;
    try {
      final text = await transcribe(
        'data:audio/mp4;base64,${base64Encode(bytes)}',
      );
      if (_disposed || _canceled || generation != _generation) return;
      _onResult?.call(transcript: text.trim(), isFinal: true);
    } catch (error) {
      if (_disposed || _canceled || generation != _generation) return;
      _onError?.call('Transcription failed: $error');
    }
  }

  @override
  Future<void> cancel() async {
    _canceled = true;
    ++_generation;
    final path = _path;
    _path = null;
    if (_recording) {
      _recording = false;
      try {
        await _recorder.cancel();
      } catch (_) {}
    }
    if (path != null) {
      final clip = File(path);
      if (await clip.exists()) {
        unawaited(clip.delete().catchError((Object _) => clip));
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(cancel().catchError((Object _) {}));
    unawaited(_recorder.dispose().catchError((Object _) {}));
  }
}
