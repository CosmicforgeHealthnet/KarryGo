import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../cfmeet/cfmeet_api.dart';
import '../state/chat_room_controller.dart';
import 'chat_design.dart';

// ---- photos ----

/// A photo in a bubble: loads once, fades in, opens full screen on tap.
class ChatPhoto extends StatelessWidget {
  const ChatPhoto({
    super.key,
    required this.controller,
    required this.attachmentId,
    this.radius = 14,
  });
  final ChatRoomController controller;
  final String attachmentId;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final cached = controller.cachedBytes(attachmentId);
    return FutureBuilder<Uint8List>(
      future: cached == null ? controller.bytes(attachmentId) : null,
      initialData: cached,
      builder: (context, snap) {
        final bytes = snap.data;
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: SizedBox(
            width: 240,
            height: 240,
            child: bytes == null
                ? Container(
                    color: p.ink.withValues(alpha: 0.06),
                    alignment: Alignment.center,
                    child: snap.hasError
                        ? Icon(Icons.broken_image_outlined, color: p.muted)
                        : const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                  )
                : GestureDetector(
                    onTap: () => Navigator.push(
                      context,
                      PageRouteBuilder<void>(
                        opaque: false,
                        barrierColor: Colors.black,
                        pageBuilder: (_, a, _) => FadeTransition(
                          opacity: a,
                          child: _PhotoViewer(bytes: bytes, tag: attachmentId),
                        ),
                      ),
                    ),
                    child: Hero(
                      tag: attachmentId,
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.bytes, required this.tag});
  final Uint8List bytes;
  final String tag;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      systemOverlayStyle: SystemUiOverlayStyle.light,
    ),
    extendBodyBehindAppBar: true,
    body: Center(
      child: InteractiveViewer(
        maxScale: 5,
        child: Hero(
          tag: tag,
          child: Image.memory(bytes, fit: BoxFit.contain),
        ),
      ),
    ),
  );
}

/// Shows the chosen photo with an optional caption. Returns the caption, or
/// null when the person changes their mind.
Future<String?> showPhotoPreview(BuildContext context, Uint8List bytes) {
  final caption = TextEditingController();
  return Navigator.push<String>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) {
        final p = ChatPalette.of(context);
        return Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
          ),
          body: Column(
            children: [
              Expanded(
                child: Center(
                  child: InteractiveViewer(
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: caption,
                          maxLength: 1000,
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            hintText: 'Add a caption',
                            counterText: '',
                            hintStyle: const TextStyle(color: Colors.white70),
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.12),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide.none,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide.none,
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: p.accent,
                        shape: const CircleBorder(),
                        child: IconButton(
                          tooltip: 'Send',
                          icon: const Icon(
                            Icons.send_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () => Navigator.pop(context, caption.text),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  ).whenComplete(caption.dispose);
}

// ---- voice notes ----

/// Plays a voice note from the chat, with a scrubbable progress bar.
class VoiceNotePlayer extends StatefulWidget {
  const VoiceNotePlayer({
    super.key,
    required this.controller,
    required this.attachment,
    required this.mine,
  });
  final ChatRoomController controller;
  final ChatAttachment attachment;
  final bool mine;

  @override
  State<VoiceNotePlayer> createState() => _VoiceNotePlayerState();
}

class _VoiceNotePlayerState extends State<VoiceNotePlayer> {
  final _player = AudioPlayer();
  final _subs = <StreamSubscription<Object?>>[];
  Duration _position = Duration.zero;
  Duration? _duration;
  PlayerState _state = PlayerState.stopped;
  bool _loading = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    final known = widget.attachment.durationMs;
    if (known != null) _duration = Duration(milliseconds: known);
    _subs
      ..add(
        _player.onPositionChanged.listen((d) => setState(() => _position = d)),
      )
      ..add(
        _player.onDurationChanged.listen((d) => setState(() => _duration = d)),
      )
      ..add(
        _player.onPlayerStateChanged.listen((s) => setState(() => _state = s)),
      )
      ..add(
        _player.onPlayerComplete.listen(
          (_) => setState(() => _position = Duration.zero),
        ),
      );
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_state == PlayerState.playing) {
      await _player.pause();
      return;
    }
    if (!_loaded) {
      setState(() => _loading = true);
      try {
        final bytes = await widget.controller.bytes(widget.attachment.id);
        await _player.setSource(
          BytesSource(bytes, mimeType: widget.attachment.mediaType),
        );
        _loaded = true;
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('This voice message could not play.')),
          );
        }
      }
      if (mounted) setState(() => _loading = false);
      if (!_loaded) return;
    }
    await _player.resume();
  }

  @override
  Widget build(BuildContext context) {
    final p = ChatPalette.of(context);
    final total = _duration ?? Duration.zero;
    final progress = total.inMilliseconds == 0
        ? 0.0
        : (_position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final playing = _state == PlayerState.playing;
    return SizedBox(
      width: 230,
      child: Row(
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: playing ? 'Pause' : 'Play',
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: 30,
                      color: widget.mine ? p.mineInk : p.accent,
                    ),
                    onPressed: _toggle,
                  ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: SliderComponentShape.noOverlay,
                    activeTrackColor: widget.mine ? p.mineInk : p.accent,
                    inactiveTrackColor: (widget.mine ? p.mineMuted : p.muted)
                        .withValues(alpha: 0.3),
                    thumbColor: widget.mine ? p.mineInk : p.accent,
                  ),
                  child: Slider(
                    value: progress,
                    onChanged: total == Duration.zero || !_loaded
                        ? null
                        : (v) => _player.seek(
                            Duration(
                              milliseconds: (v * total.inMilliseconds).round(),
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  durationLabel(
                    (playing || _position > Duration.zero ? _position : total)
                        .inMilliseconds,
                  ),
                  style: TextStyle(
                    fontSize: 11,
                    color: widget.mine ? p.mineMuted : p.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A finished recording.
class VoiceNote {
  VoiceNote(this.bytes, this.durationMs);
  final Uint8List bytes;
  final int durationMs;
}

/// Records a voice note to a temporary file (AAC in M4A), exposing elapsed
/// time and live input levels for the waveform.
class VoiceRecorderController extends ChangeNotifier {
  final _recorder = AudioRecorder();
  StreamSubscription<Amplitude>? _levelsSub;
  Timer? _tick;
  DateTime? _startedAt;
  String? _path;
  bool recording = false;
  Duration elapsed = Duration.zero;
  final List<double> levels = [];

  static const maxLength = Duration(minutes: 5);

  Future<bool> start() async {
    if (recording) return true;
    if (!await _recorder.hasPermission()) return false;
    final dir = await getTemporaryDirectory();
    _path = '${dir.path}/voice-${DateTime.now().microsecondsSinceEpoch}.m4a';
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 64000,
        sampleRate: 44100,
        numChannels: 1,
      ),
      path: _path!,
    );
    recording = true;
    _startedAt = DateTime.now();
    levels.clear();
    _levelsSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 90))
        .listen((a) {
          // dBFS (about -60..0) to 0..1.
          levels.add(((a.current + 60) / 60).clamp(0.05, 1.0));
          if (levels.length > 60) levels.removeAt(0);
          notifyListeners();
        });
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      elapsed = DateTime.now().difference(_startedAt!);
      if (elapsed >= maxLength) unawaited(stop());
      notifyListeners();
    });
    notifyListeners();
    return true;
  }

  /// Stops and returns the note, or null if it is too short to be useful.
  Future<VoiceNote?> stop() async {
    if (!recording) return null;
    final path = await _recorder.stop();
    final durationMs = DateTime.now().difference(_startedAt!).inMilliseconds;
    _reset();
    if (path == null || durationMs < 700) return null;
    final file = File(path);
    final bytes = await file.readAsBytes();
    unawaited(file.delete().catchError((_) => file));
    return VoiceNote(bytes, durationMs);
  }

  Future<void> cancel() async {
    if (!recording) return;
    final path = await _recorder.stop();
    _reset();
    if (path != null) {
      unawaited(File(path).delete().catchError((_) => File(path)));
    }
  }

  void _reset() {
    recording = false;
    elapsed = Duration.zero;
    _levelsSub?.cancel();
    _tick?.cancel();
    notifyListeners();
  }

  @override
  void dispose() {
    _levelsSub?.cancel();
    _tick?.cancel();
    _recorder.dispose();
    super.dispose();
  }
}

/// Bars that follow the microphone while recording.
class LiveWaveform extends StatelessWidget {
  const LiveWaveform({super.key, required this.levels, required this.color});
  final List<double> levels;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 28,
    child: CustomPaint(painter: _WavePainter(List.of(levels), color)),
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.levels, this.color);
  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 3.0, bar = 3.0;
    final count = max(1, (size.width / (bar + gap)).floor());
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = bar;
    final data = levels.length > count
        ? levels.sublist(levels.length - count)
        : levels;
    final start = size.width - data.length * (bar + gap);
    for (var i = 0; i < data.length; i++) {
      final h = max(3.0, data[i] * size.height);
      final x = start + i * (bar + gap) + bar / 2;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => true;
}
