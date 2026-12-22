import 'time_range_dialog.dart';
import 'professional_export_screen.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/ffmpeg_service.dart';
import '../services/media_import_service.dart';
import '../services/export_destination_service.dart';

class AudioPanelScreen extends StatefulWidget {
  const AudioPanelScreen({super.key, this.sharedPath});
  final String? sharedPath;

  @override
  State<AudioPanelScreen> createState() => _AudioPanelScreenState();
}

class _AudioPanelScreenState extends State<AudioPanelScreen> {
  final AudioPlayer _player = AudioPlayer();
  Timer? _liveTimer;
  bool _liveEffects = false;
  bool _liveBusy = false;
  int _liveRevision = 0;
  File? _liveFile;

  void _scheduleLiveEffects() {
    _liveTimer?.cancel();
    final revision = ++_liveRevision;
    if (!_liveEffects || _importedAudioFile == null) return;
    _liveTimer = Timer(const Duration(milliseconds: 350), () => _refreshLiveEffects(revision));
  }

  Future<void> _refreshLiveEffects(int revision) async {
    if (!mounted || !_liveEffects || _isProcessing || _liveBusy) return;
    _liveBusy = true;
    final source = _importedAudioFile;
    File? next;
    try {
      next = await FFmpegService.applyAudioEffects(
                  input: _importedAudioFile!.path,
                  low: _eqGains[0],
                  lowMid: _eqGains[1],
                  mid: _eqGains[2],
                  highMid: _eqGains[3],
                  high: _eqGains[4],
                  reverbMix: _reverbMix,
                  reverbRoom: _reverbRoom,
                  outputVolume: _outputVolume,
                  delayMs: _extraEffects[0].round(),
                  echoMix: _extraEffects[1],
                  bass: _extraEffects[2],
                  noiseReduction: _extraEffects[3],
                  speed: _extraEffects[4],
                  pitch: _extraEffects[5],
                );
      if (!mounted || !_liveEffects || revision != _liveRevision || source != _importedAudioFile) return;
      final position = _player.position;
      final playing = _player.playing;
      await _player.setFilePath(next.path);
      final duration = _player.duration ?? Duration.zero;
      await _player.seek(position > duration ? duration : position);
      final previous = _liveFile;
      _liveFile = next;
      next = null;
      if (previous != null && await previous.exists()) await previous.delete();
      if (playing) unawaited(_player.play());
    } catch (e) {
      if (mounted) _showError('تعذرت المعاينة التلقائية: $e');
    } finally {
      if (next != null && await next.exists()) await next.delete();
      _liveBusy = false;
      if (mounted && _liveEffects && revision != _liveRevision) _scheduleLiveEffects();
    }
  }

  Future<void> _toggleLiveEffects(bool enabled) async {
    setState(() => _liveEffects = enabled);
    _liveTimer?.cancel();
    _liveRevision++;
    if (enabled) {
      _scheduleLiveEffects();
    } else if (_importedAudioFile != null) {
      final position = _player.position;
      final playing = _player.playing;
      await _player.setFilePath(_importedAudioFile!.path);
      await _player.seek(position);
      if (playing) unawaited(_player.play());
    }
  }

  final AudioRecorder _recorder = AudioRecorder();
  final Stopwatch _recordingClock = Stopwatch();
  Timer? _recordingTicker;
  StreamSubscription<Amplitude>? _amplitudeSub;
  final List<double> _waveformSamples = [];
  double _inputLevel = 0;
  bool _isRecording = false;
  bool _isRecordingPaused = false;
  Duration _recordingDuration = Duration.zero;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<PlayerState>? _stateSub;

  File? _importedAudioFile;
  File? _processedAudioFile;

  String _originalFileName = '';
  String _statusMessage = '';

  bool _isImporting = false;
  bool _isProcessing = false;
  bool _isPlaying = false;
  bool _isError = false;

  Duration _totalDuration = Duration.zero;
  Duration _currentPosition = Duration.zero;

  RangeValues _trimRange = const RangeValues(0, 1000);

  String _targetFormat = 'mp3';

  // Five-band EQ gains in dB, plus a restrained room-reflection effect.
  final List<double> _eqGains = [0, 0, 0, 0, 0];
  double _reverbMix = 0;
  double _reverbRoom = 0.5;
  double _outputVolume = 1.0;
  final List<double> _extraEffects = [0, 0, 0, 0, 1, 1];

  static const Color accentColor = Color(0xFF4A91C2);

  @override
  void initState() {
    super.initState();
    if (widget.sharedPath != null) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _importMp3Audio(sharedPath: widget.sharedPath); });

    _positionSub = _player.positionStream.listen((position) {
      if (!mounted) return;
      setState(() {
        _currentPosition = position;
      });
    });

    _stateSub = _player.playerStateStream.listen((state) {
      if (!mounted) return;
      final playing = state.playing &&
          state.processingState != ProcessingState.completed;

      setState(() {
        _isPlaying = playing;
      });

      if (state.processingState == ProcessingState.completed) {
        _player.seek(Duration.zero);
      }
    });
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _liveRevision++;
    _positionSub?.cancel();
    _stateSub?.cancel();
    _recordingTicker?.cancel();
    _amplitudeSub?.cancel();
    _recorder.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<Directory> _getWorkspace(String folder) async {
    final docs = await getApplicationDocumentsDirectory();
    final directory = Directory(
      p.join(docs.path, 'WE_CUT', folder),
    );

    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }

    return directory;
  }

  Future<void> _importMp3Audio({
    bool allowAnyFallback = false,
    String? sharedPath,
  }) async {
    if (_isImporting || _isProcessing) return;

    setState(() {
      _isImporting = true;
      _statusMessage = '';
      _isError = false;
    });

    try {
      final result = sharedPath == null ? await FilePicker.platform.pickFiles(
        type: allowAnyFallback ? FileType.any : FileType.custom,
        allowedExtensions: allowAnyFallback
            ? null
            : ['mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus', 'flac', 'alac', 'amr', 'awb', 'wma', 'aiff', 'aif', 'ac3', 'eac3', '3gp', '3ga', 'oga', 'mka', 'caf', 'mp2', 'm4b', 'aifc', 'au', 'weba'],
        allowMultiple: false,
        withData: true,
      ) : null;

      if (sharedPath == null && (result == null || result.files.isEmpty)) return;

      final picked = sharedPath == null ? result!.files.single : PlatformFile(name: p.basename(sharedPath), size: await File(sharedPath).length(), path: sharedPath);
      final destination = await MediaImportService.importPickedFile(
        pickedFile: picked,
        subFolder: 'audio',
        prefix: 'audio',
        fallbackExtension: '.mp3',
      );

      await _player.stop();

      final loadedDuration = await _player.setFilePath(destination.path);
      final duration = loadedDuration ?? _player.duration ?? Duration.zero;
      final totalMs = duration.inMilliseconds > 0
          ? duration.inMilliseconds.toDouble()
          : 1000.0;

      if (!mounted) return;

      setState(() {
        _importedAudioFile = destination;
        _processedAudioFile = null;
        _originalFileName = picked.name;
        _totalDuration = duration;
        _currentPosition = Duration.zero;
        _trimRange = RangeValues(0, totalMs);
        _statusMessage = 'تم استيراد الملف وتجهيزه للتحرير بنجاح.';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'تعذر استيراد الملف الصوتي:\n$e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isImporting = false;
        });
      }
    }
  }

  Future<void> _togglePlayPause() async {
    if (_importedAudioFile == null || _isProcessing) return;

    try {
      if (_player.playing) {
        await _player.pause();
      } else {
        if (_player.processingState == ProcessingState.completed) {
          await _player.seek(Duration.zero);
        }
        await _player.play();
      }
    } catch (e) {
      _showError('تعذر تشغيل الملف: $e');
    }
  }

  Future<void> _seekTo(double milliseconds) async {
    if (_importedAudioFile == null) return;
    await _player.seek(Duration(milliseconds: milliseconds.toInt()));
  }

  Future<void> _previewTrimmedSection() async {
    if (_importedAudioFile == null || _isProcessing) return;

    try {
      await _player.pause();
      await _player.seek(Duration(milliseconds: _trimRange.start.toInt()));
      await _player.play();
    } catch (e) {
      _showError('تعذرت معاينة الجزء المحدد: $e');
    }
  }

  void _adjustTrimStart(int deltaMs) {
    final maxMs = _totalDuration.inMilliseconds.toDouble();
    if (maxMs < 500) return;

    final newStart =
        (_trimRange.start + deltaMs).clamp(0.0, _trimRange.end - 300).toDouble();

    setState(() {
      _trimRange = RangeValues(newStart, _trimRange.end);
    });
  }

  void _adjustTrimEnd(int deltaMs) {
    final maxMs = _totalDuration.inMilliseconds.toDouble();
    if (maxMs < 500) return;

    final newEnd =
        (_trimRange.end + deltaMs).clamp(_trimRange.start + 300, maxMs).toDouble();

    setState(() {
      _trimRange = RangeValues(_trimRange.start, newEnd);
    });
  }

  Future<void> _openProfessionalExport() async {
    final source = _importedAudioFile;
    if (source == null || _isProcessing || _isImporting || _isRecording) return;
    await _player.pause();
    if (!mounted) return;
    final monitoring = _liveEffects;
    if (monitoring) await _toggleLiveEffects(false);
    if (!mounted) return;
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) =>
      ProfessionalExportScreen(source: source, video: false,
        selectionStartMs: _trimRange.start.round(), selectionEndMs: _trimRange.end.round())));
    if (mounted && monitoring) await _toggleLiveEffects(true);
  }

  Future<void> _runAudioOperation(
    Future<File> Function() operation,
    String actionLabel,
  ) async {
    final input = _importedAudioFile;
    if (input == null || _isProcessing) return;

    setState(() {
      _isProcessing = true;
      _statusMessage = 'جاري $actionLabel...';
      _isError = false;
    });

    try {
      if (!await ExportDestinationService.ensureConfigured(context)) {
        if (mounted) setState(() => _statusMessage = 'أُلغي اختيار وجهة الحفظ.');
        return;
      }
      await _player.pause();

      final result = await operation();
      if (!await result.exists() || await result.length() == 0) {
        throw Exception('لم ينتج FFmpeg ملفاً صالحاً.');
      }

      final savedLocation = await ExportDestinationService.save(context, result);
      if (savedLocation == null) {
        if (mounted) setState(() => _statusMessage = 'أُلغي اختيار الملف في منتقي النظام.');
        return;
      }
      final savedFile = result;

      await _player.stop();
      final loadedDuration = await _player.setFilePath(savedFile.path);
      final duration = loadedDuration ?? _player.duration ?? Duration.zero;
      final totalMs = duration.inMilliseconds > 0
          ? duration.inMilliseconds.toDouble()
          : 1000.0;

      if (!mounted) return;

      setState(() {
        _processedAudioFile = savedFile;
        _importedAudioFile = savedFile;
        _originalFileName = p.basename(savedFile.path);
        _totalDuration = duration;
        _currentPosition = Duration.zero;
        _trimRange = RangeValues(0, totalMs);
        _statusMessage =
            'تم $actionLabel بنجاح.\nمكان الحفظ:\n$savedLocation';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'حدث خطأ أثناء $actionLabel:\n$e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
        });
      }
    }
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    final tenths = duration.inMilliseconds.remainder(1000) ~/ 100;

    final time = [
      if (hours > 0) hours.toString().padLeft(2, '0'),
      minutes.toString().padLeft(2, '0'),
      seconds.toString().padLeft(2, '0'),
    ].join(':');

    return '$time.$tenths';
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red.shade800,
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFDCE8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: accentColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }


  Future<void> _startVoiceRecording() async {
    if (_isRecording || _isProcessing || _isImporting) return;
    try {
      final allowed = await _recorder.hasPermission();
      if (!allowed) {
        _showError('يلزم السماح باستخدام الميكروفون لبدء التسجيل.');
        return;
      }

      await _player.pause();
      final directory = await _getWorkspace('recordings');
      final filePath = p.join(
        directory.path,
        'recording_${DateTime.now().millisecondsSinceEpoch}.wav',
      );

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 48000,
          numChannels: 1,
        ),
        path: filePath,
      );

      _recordingClock
        ..reset()
        ..start();
      _waveformSamples.clear();
      _inputLevel = 0;
      await _listenToInputAmplitude();
      _recordingTicker?.cancel();
      _recordingTicker = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted || !_isRecording || _isRecordingPaused) return;
        setState(() => _recordingDuration = _recordingClock.elapsed);
      });

      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _isRecordingPaused = false;
        _recordingDuration = Duration.zero;
        _statusMessage = 'التسجيل جارٍ... تحدث بالقرب من الميكروفون.';
        _isError = false;
      });
    } catch (e) {
      _showError('تعذر بدء التسجيل: $e');
    }
  }

  Future<void> _listenToInputAmplitude() async {
    await _amplitudeSub?.cancel();
    _amplitudeSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((amplitude) {
      if (!mounted || !_isRecording || _isRecordingPaused) return;
      final level = ((amplitude.current + 60) / 60).clamp(0.0, 1.0);
      setState(() {
        _inputLevel = level;
        _waveformSamples.add(level);
        if (_waveformSamples.length > 240) {
          _waveformSamples.removeRange(0, _waveformSamples.length - 240);
        }
      });
    }, onError: (_) {
      if (mounted) setState(() => _inputLevel = 0);
    });
  }

  Future<void> _pauseVoiceRecording() async {
    if (!_isRecording || _isRecordingPaused) return;
    try {
      await _recorder.pause();
      await _amplitudeSub?.cancel();
      _recordingClock.stop();
      if (!mounted) return;
      setState(() => _isRecordingPaused = true);
    } catch (e) {
      _showError('تعذر إيقاف التسجيل مؤقتًا: $e');
    }
  }

  Future<void> _resumeVoiceRecording() async {
    if (!_isRecording || !_isRecordingPaused) return;
    try {
      await _recorder.resume();
      await _listenToInputAmplitude();
      _recordingClock.start();
      if (!mounted) return;
      setState(() => _isRecordingPaused = false);
    } catch (e) {
      _showError('تعذر استكمال التسجيل: $e');
    }
  }

  Future<void> _stopVoiceRecording() async {
    if (!_isRecording) return;
    try {
      final path = await _recorder.stop();
      await _amplitudeSub?.cancel();
      _inputLevel = 0;
      _recordingClock.stop();
      _recordingTicker?.cancel();

      if (path == null || path.isEmpty) {
        throw Exception('لم يُنشأ ملف التسجيل.');
      }
      final file = File(path);
      if (!await file.exists() || await file.length() < 44) {
        throw Exception('ملف التسجيل غير صالح أو فارغ.');
      }

      await _player.stop();
      final loadedDuration = await _player.setFilePath(file.path);
      final duration = loadedDuration ?? _player.duration ?? _recordingClock.elapsed;
      final totalMs = duration.inMilliseconds > 0
          ? duration.inMilliseconds.toDouble()
          : 1000.0;

      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _isRecordingPaused = false;
        _recordingDuration = duration;
        _importedAudioFile = file;
        _processedAudioFile = null;
        _originalFileName = p.basename(file.path);
        _totalDuration = duration;
        _currentPosition = Duration.zero;
        _trimRange = RangeValues(0, totalMs);
        _statusMessage = 'تم حفظ التسجيل بصيغة WAV وأصبح جاهزًا للتحرير.';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _isRecordingPaused = false;
        _isError = true;
        _statusMessage = 'تعذر إنهاء التسجيل أو حفظه:\n$e';
      });
    }
  }

  Widget _buildWaveformPreview() {
    if (_waveformSamples.isEmpty) {
      return Container(
        height: 58,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFEAF4FA),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Text('ستظهر الموجة الصوتية أثناء التسجيل',
            style: TextStyle(fontSize: 11, color: Colors.grey)),
      );
    }
    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF4FA),
        borderRadius: BorderRadius.circular(12),
      ),
      child: CustomPaint(
        size: const Size(double.infinity, 56),
        painter: _AudioWaveformPainter(
          samples: List<double>.unmodifiable(_waveformSamples),
          color: accentColor,
        ),
      ),
    );
  }

  Widget _buildRecordingPanel() {
    final minutes = _recordingDuration.inMinutes.toString().padLeft(2, '0');
    final seconds = _recordingDuration.inSeconds.remainder(60).toString().padLeft(2, '0');
    final centiseconds = (_recordingDuration.inMilliseconds.remainder(1000) ~/ 10)
        .toString().padLeft(2, '0');

    return _sectionCard(
      title: 'تسجيل صوت مباشر',
      icon: Icons.mic_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(vertical: 18),
            decoration: BoxDecoration(
              color: _isRecording ? const Color(0xFFFFF1F0) : const Color(0xFFEAF4FA),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Icon(
                  _isRecording ? Icons.fiber_manual_record : Icons.mic_none_rounded,
                  color: _isRecording ? Colors.red : accentColor,
                  size: 34,
                ),
                const SizedBox(height: 8),
                Text(
                  '$minutes:$seconds.$centiseconds',
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, fontFeatures: []),
                ),
                Text(
                  !_isRecording
                      ? 'جاهز للتسجيل'
                      : (_isRecordingPaused ? 'التسجيل متوقف مؤقتًا' : 'يتم التسجيل الآن'),
                  style: TextStyle(
                    color: _isRecording ? Colors.red.shade700 : Colors.grey.shade700,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _buildWaveformPreview(),
          if (_isRecording) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('مستوى الإدخال', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 10),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: _inputLevel,
                      minHeight: 9,
                      backgroundColor: Colors.black12,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        _inputLevel > 0.82 ? Colors.orange : accentColor,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text('${(_inputLevel * 100).round()}%', style: const TextStyle(fontSize: 11)),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (!_isRecording)
            ElevatedButton.icon(
              onPressed: (_isProcessing || _isImporting) ? null : _startVoiceRecording,
              icon: const Icon(Icons.mic_rounded),
              label: const Text('بدء التسجيل'),
              style: ElevatedButton.styleFrom(
                backgroundColor: accentColor,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isRecordingPaused ? _resumeVoiceRecording : _pauseVoiceRecording,
                    icon: Icon(_isRecordingPaused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                    label: Text(_isRecordingPaused ? 'استكمال' : 'إيقاف مؤقت'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _stopVoiceRecording,
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('إنهاء وحفظ'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red.shade700,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 8),
          const Text(
            'يحفظ التسجيل بصيغة WAV أحادية القناة بمعدل 48 kHz، ثم يحمّله تلقائيًا داخل محرر الصوت. لا يبدأ التسجيل إلا بعد إذن الميكروفون.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildImportPanel() {
    return _sectionCard(
      title: 'استيراد الملفات الصوتية',
      icon: Icons.library_music_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            onPressed: (_isImporting || _isProcessing)
                ? null
                : () => _importMp3Audio(),
            icon: _isImporting
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.audio_file_rounded),
            label: const Text('استيراد MP3 والصوتيات'),
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          TextButton.icon(
            onPressed: (_isImporting || _isProcessing)
                ? null
                : () => _importMp3Audio(allowAnyFallback: true),
            icon: const Icon(Icons.folder_open_rounded),
            label: const Text('فتح جميع أنواع الملفات'),
          ),
          const Text(
            'صيغ الاستيراد: MP3، M4A، AAC، WAV، OGG، OPUS، FLAC، AMR، WMA، AIFF وغيرها',
            style: TextStyle(fontSize: 11, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildPlayerPanel() {
    if (_importedAudioFile == null) {
      return const SizedBox.shrink();
    }

    final maxMs = _totalDuration.inMilliseconds > 0
        ? _totalDuration.inMilliseconds.toDouble()
        : 1000.0;

    final currentMs =
        _currentPosition.inMilliseconds.toDouble().clamp(0.0, maxMs).toDouble();

    return _sectionCard(
      title: 'مشغل الصوت والمعاينة',
      icon: Icons.graphic_eq_rounded,
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: accentColor,
                child: IconButton(
                  onPressed: _togglePlayPause,
                  icon: Icon(
                    _isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 30,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _originalFileName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'المدة: ${_formatDuration(_totalDuration)}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Slider(
            value: currentMs,
            min: 0,
            max: maxMs,
            activeColor: accentColor,
            onChanged: _seekTo,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_formatDuration(_currentPosition)),
              Text(_formatDuration(_totalDuration)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrimPanel() {
    if (_importedAudioFile == null) {
      return const SizedBox.shrink();
    }

    final maxMs = _totalDuration.inMilliseconds > 0
        ? _totalDuration.inMilliseconds.toDouble()
        : 1000.0;

    return _sectionCard(
      title: 'قص وتحديد أجزاء التلاوة',
      icon: Icons.content_cut_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'البداية: ${_formatDuration(Duration(milliseconds: _trimRange.start.toInt()))}',
                style: const TextStyle(fontSize: 12),
              ),
              Text(
                'النهاية: ${_formatDuration(Duration(milliseconds: _trimRange.end.toInt()))}',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
          OutlinedButton.icon(onPressed: _isProcessing || _totalDuration == Duration.zero ? null : () async { final range = await editTimeRange(context, _trimRange, _totalDuration.inMilliseconds.toDouble()); if (mounted && range != null) setState(() => _trimRange = range); }, icon: const Icon(Icons.edit), label: const Text('كتابة البداية والنهاية بالدقائق والثواني')),
          RangeSlider(
            values: _trimRange,
            min: 0,
            max: maxMs,
            activeColor: accentColor,
            onChanged: _isProcessing
                ? null
                : (values) {
                    if (values.end - values.start >= 300) {
                      setState(() {
                        _trimRange = values;
                      });
                    }
                  },
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton(
                onPressed: () => _adjustTrimStart(-500),
                child: const Text('البداية -0.5ث'),
              ),
              OutlinedButton(
                onPressed: () => _adjustTrimStart(500),
                child: const Text('البداية +0.5ث'),
              ),
              OutlinedButton(
                onPressed: () => _adjustTrimEnd(-500),
                child: const Text('النهاية -0.5ث'),
              ),
              OutlinedButton(
                onPressed: () => _adjustTrimEnd(500),
                child: const Text('النهاية +0.5ث'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isProcessing ? null : _previewTrimmedSection,
                  icon: const Icon(Icons.hearing_rounded),
                  label: const Text('معاينة'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _isProcessing
                      ? null
                      : () {
                          _runAudioOperation(
                            () => FFmpegService.trimAudio(
                              input: _importedAudioFile!.path,
                              start: Duration(
                                milliseconds: _trimRange.start.toInt(),
                              ),
                              end: Duration(
                                milliseconds: _trimRange.end.toInt(),
                              ),
                              ext: 'mp3',
                            ),
                            'قص الملف الصوتي',
                          );
                        },
                  icon: const Icon(Icons.cut_rounded),
                  label: const Text('تنفيذ القص'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }


  Widget _buildEqSlider(int index, String label, String frequency) {
    final gain = _eqGains[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('$label  •  $frequency', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            Text('${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(1)} dB',
                style: const TextStyle(fontSize: 12, color: accentColor, fontWeight: FontWeight.bold)),
          ],
        ),
        Slider(
          value: gain,
          min: -12,
          max: 12,
          divisions: 48,
          activeColor: accentColor,
          onChanged: _isProcessing ? null : (value) { setState(() => _eqGains[index] = value); _scheduleLiveEffects(); },
        ),
      ],
    );
  }

  Future<void> _previewEffects() async {
    if (_isProcessing || _importedAudioFile == null) return;
    setState(() => _isProcessing = true);
    File? preview;
    try {
      preview = await FFmpegService.applyAudioEffects(
                  input: _importedAudioFile!.path,
                  low: _eqGains[0],
                  lowMid: _eqGains[1],
                  mid: _eqGains[2],
                  highMid: _eqGains[3],
                  high: _eqGains[4],
                  reverbMix: _reverbMix,
                  reverbRoom: _reverbRoom,
                  outputVolume: _outputVolume,
                  delayMs: _extraEffects[0].round(),
                  echoMix: _extraEffects[1],
                  bass: _extraEffects[2],
                  noiseReduction: _extraEffects[3],
                  speed: _extraEffects[4],
                  pitch: _extraEffects[5],
                );
      if (!mounted) return;
      final player = AudioPlayer();
      try {
        await _player.pause();
        final original = _importedAudioFile!;
        final processed = preview;
        await player.setFilePath(original.path);
        if (!mounted) return;
        bool after = false;
        bool switching = false;
        await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
          title: const Text('مقارنة الصوت قبل المعالجة وبعدها'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 8, children: [
              for (final choice in [false, true])
                ChoiceChip(label: Text(choice ? 'بعد المعالجة' : 'الأصل'), selected: after == choice, onSelected: switching || after == choice ? null : (_) async {
                  refresh(() => switching = true);
                  try {
                    final pos = player.position;
                    final wasPlaying = player.playing;
                    await player.pause();
                    await player.setFilePath((choice ? processed : original).path);
                    final duration = player.duration ?? Duration.zero;
                    await player.seek(pos > duration ? duration : pos);
                    if (!ctx.mounted) return;
                    refresh(() => after = choice);
                    if (wasPlaying) unawaited(player.play());
                  } catch (e) {
                    if (mounted) _showError('تعذر تبديل المعاينة: $e');
                  } finally {
                    if (ctx.mounted) refresh(() => switching = false);
                  }
                }),
            ]),
            StreamBuilder<Duration>(stream: player.positionStream, builder: (context, snap) {
              final max = (player.duration?.inMilliseconds ?? 1).clamp(1, 2147483647).toDouble();
              return Slider(value: (snap.data?.inMilliseconds ?? 0).toDouble().clamp(0.0, max).toDouble(), max: max, onChanged: switching ? null : (v) => player.seek(Duration(milliseconds: v.round())));
            }),
            StreamBuilder<bool>(stream: player.playingStream, builder: (context, snap) => IconButton(
              icon: Icon(snap.data == true ? Icons.pause : Icons.play_arrow),
              onPressed: switching ? null : () async {
                if (player.playing) { await player.pause(); }
                else { if (player.processingState == ProcessingState.completed) await player.seek(Duration.zero); unawaited(player.play()); }
              },
            )),
          ]),
          actions: [TextButton(onPressed: switching ? null : () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        )));
      } finally { await player.dispose(); }
    } catch (e) {
      if (mounted) setState(() { _statusMessage = 'تعذرت المعاينة: $e'; _isError = true; });
    } finally {
      if (preview != null && await preview.exists()) await preview.delete();
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _applyVoicePreset(String preset) {
    setState(() {
      _eqGains.setAll(0, switch (preset) {
        'mainSpeech' => <double>[-4.0, -2.0, 2.0, 3.0, 0.0],
        'mainRecitation' => <double>[-2.0, -1.0, 1.0, 1.5, 0.0],
        'lecture' => <double>[-3, -1, 2, 3, 1],
        'recitation' => <double>[-1, 0, 1, 1, 0],
        'narration' => <double>[-2, 1, 1, 2, 0],
        _ => <double>[0, 0, 0, 0, 0],
      });
      _reverbMix = 0;
      _reverbRoom = 0.5;
      _outputVolume = preset.startsWith('main') ? 0.9 : 1.0;
      _extraEffects.setAll(0, [0, 0, 0, (preset == 'lecture' || preset == 'mainSpeech') ? 8.0 : preset == 'mainRecitation' ? 4.0 : 0.0, 1, 1]);
    });
    _scheduleLiveEffects();
  }

  Future<void> _showSpectrogram() async {
    final source = _importedAudioFile;
    if (source == null || _isProcessing || _totalDuration <= Duration.zero) return;
    final startMs = _trimRange.start.round().clamp(0, _totalDuration.inMilliseconds - 1).toInt();
    final endMs = _trimRange.end.round().clamp(startMs + 1, _totalDuration.inMilliseconds).toInt();
    final length = (endMs - startMs).clamp(1, 60000).toInt();
    setState(() => _isProcessing = true);
    File? image;
    try {
      image = await FFmpegService.audioSpectrogram(input: source.path, start: Duration(milliseconds: startMs), duration: Duration(milliseconds: length));
      if (!mounted) return;
      final rendered = image;
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('الطيف الترددي'),
        content: SizedBox(width: 600, child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('من ${_formatDuration(Duration(milliseconds: startMs))} لمدة ${(length / 1000).toStringAsFixed(1)} ثانية'),
          const Text('الألوان تمثل شدة الطاقة عبر الزمن والتردد.'),
          const SizedBox(height: 8),
          AspectRatio(aspectRatio: 960 / 360, child: InteractiveViewer(maxScale: 5, child: Image.file(rendered, fit: BoxFit.contain))),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ));
    } catch (e) {
      if (mounted) _showError('تعذر عرض الطيف: $e');
    } finally {
      if (image != null) { try { await image.delete(); } catch (_) {} }
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _openSpeechCleanup() async {
    if (_isProcessing || _importedAudioFile == null) return;
    final selected = _trimRange;
    final total = _totalDuration;
    final canSelect = selected.start >= 0 && selected.end <= total.inMilliseconds && selected.end - selected.start >= 200 && (selected.start > 0 || selected.end < total.inMilliseconds);
    bool selectedOnly = false;
    bool normalize = true;
    bool silence = false;
    bool noise = false;
    bool fade = false;
    bool highPass = false;
    bool compress = false;
    bool limiter = false;
    int humHz = 0;
    int targetLufs = -16;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: const Text('تنقية التسجيل'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (canSelect) SwitchListTile(title: const Text('الجزء المحدد فقط'), subtitle: Text('${_formatDuration(Duration(milliseconds: selected.start.round()))} — ${_formatDuration(Duration(milliseconds: selected.end.round()))}'), value: selectedOnly, onChanged: (v) => refresh(() { selectedOnly = v; if (v) silence = false; })),
          SwitchListTile(title: const Text('توحيد مستوى الصوت'), value: normalize, onChanged: (v) => refresh(() => normalize = v)),
          if (normalize) DropdownButtonFormField<int>(
            value: targetLufs,
            decoration: const InputDecoration(labelText: 'مستوى الجهارة المستهدف (LUFS)'),
            items: const [
              DropdownMenuItem(value: -16, child: Text('-16 | صوت منطوق')),
              DropdownMenuItem(value: -14, child: Text('-14 | نشر رقمي')),
              DropdownMenuItem(value: -23, child: Text('-23 | بث')),
            ],
            onChanged: (v) { if (v != null) refresh(() => targetLufs = v); },
          ),
          SwitchListTile(title: const Text('إزالة الدمدمة المنخفضة'), subtitle: const Text('مرشح 80 Hz'), value: highPass, onChanged: (v) => refresh(() => highPass = v)),
          DropdownButtonFormField<int>(
            value: humHz,
            decoration: const InputDecoration(labelText: 'طنين الكهرباء'),
            items: const [
              DropdownMenuItem(value: 0, child: Text('إيقاف')),
              DropdownMenuItem(value: 50, child: Text('50 Hz')),
              DropdownMenuItem(value: 60, child: Text('60 Hz')),
            ],
            onChanged: (v) { if (v != null) refresh(() => humHz = v); },
          ),
          SwitchListTile(title: const Text('ضغط ديناميكي'), subtitle: const Text('تقليل تفاوت المقاطع المرتفعة والمنخفضة'), value: compress, onChanged: (v) => refresh(() => compress = v)),
          SwitchListTile(title: const Text('محدد ذروة الصوت'), subtitle: const Text('سقف ذروة العينة -1.5 dBFS'), value: limiter, onChanged: (v) => refresh(() => limiter = v)),
          SwitchListTile(title: const Text('تقليل الضوضاء'), value: noise, onChanged: (v) => refresh(() => noise = v)),
          SwitchListTile(title: const Text('دخول وخروج تدريجي'), value: fade, onChanged: (v) => refresh(() => fade = v)),
          SwitchListTile(title: const Text('اختصار فترات الصمت'), subtitle: const Text('يغير التوقيت؛ لا ينصح به للتلاوات أو النصوص المتزامنة.'), value: silence, onChanged: selectedOnly ? null : (v) => refresh(() => silence = v)),
          const Text('يُنشأ ملف جديد دون تعديل الأصل.'),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: normalize || silence || noise || fade || highPass || compress || limiter || humHz != 0 ? () => Navigator.pop(ctx, true) : null, child: const Text('تنفيذ')),
        ],
      )),
    );
    if (!mounted || accepted != true || _importedAudioFile == null || _isProcessing) return;
    await _runAudioOperation(() => FFmpegService.cleanSpeech(
      input: _importedAudioFile!.path,
      normalize: normalize,
      rangeStart: selectedOnly ? Duration(milliseconds: selected.start.round()) : null,
      rangeEnd: selectedOnly ? Duration(milliseconds: selected.end.round()) : null,
      sourceDuration: selectedOnly ? total : null,
      targetLufs: targetLufs,
      highPass: highPass,
      humHz: humHz,
      compress: compress,
      limiter: limiter,
      removeSilence: silence,
      noiseReduction: noise ? 8 : 0,
      fadeSeconds: fade ? 0.25 : 0,
    ), 'تنقية التسجيل');
  }

  Widget _buildAudioEffectsPanel() {
    if (_importedAudioFile == null) return const SizedBox.shrink();
    return _sectionCard(
      title: 'استوديو المعالجة الصوتية',
      icon: Icons.tune_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('إعدادات صوتية جاهزة', style: TextStyle(fontWeight: FontWeight.bold)),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final entry in const {'lecture': 'خطبة / درس', 'recitation': 'تلاوة', 'narration': 'تعليق صوتي', 'neutral': 'محايد', 'mainSpeech': 'وضوح الخطب', 'mainRecitation': 'نقاء التلاوة'}.entries)
              ActionChip(label: Text(entry.value), onPressed: _isProcessing ? null : () => _applyVoicePreset(entry.key)),
          ]),
          OutlinedButton.icon(onPressed: _isProcessing ? null : _showSpectrogram, icon: const Icon(Icons.bar_chart), label: const Text('عرض الطيف الترددي للجزء المحدد')),
          OutlinedButton.icon(onPressed: _isProcessing ? null : _openSpeechCleanup, icon: const Icon(Icons.auto_fix_high), label: const Text('تنقية التسجيل وتوحيد الصوت')),
          SwitchListTile(title: const Text('معاينة تلقائية أثناء الضبط'), subtitle: const Text('قد يستغرق تحديث الصوت وقتاً حسب طول الملف'), value: _liveEffects, onChanged: _isProcessing ? null : _toggleLiveEffects),
          Text('مستوى صوت التصدير: ${(_outputVolume * 100).round()}%'),
          Slider(value: _outputVolume, min: 0, max: 1, divisions: 100, onChanged: _isProcessing ? null : (v) { setState(() => _outputVolume = v); _scheduleLiveEffects(); }),
          OutlinedButton.icon(onPressed: _isProcessing ? null : _previewEffects, icon: const Icon(Icons.play_circle_outline), label: const Text('استمع قبل التصدير')),
          ExpansionTile(
            title: const Text('المؤثرات المتقدمة'),
            subtitle: const Text('معادل الترددات والصدى وتنقية الصوت'),
            tilePadding: EdgeInsets.zero,
            children: [
              const Text('معادل الترددات EQ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              const SizedBox(height: 4),
              const Text('اضبط خمسة نطاقات ترددية بدقة من -12 إلى +12 ديسيبل.',
                  style: TextStyle(color: Colors.grey, fontSize: 11)),
              const SizedBox(height: 8),
              _buildEqSlider(0, 'الجهير', '100 Hz'),
              _buildEqSlider(1, 'جهير متوسط', '350 Hz'),
              _buildEqSlider(2, 'الوسط', '1 kHz'),
              _buildEqSlider(3, 'حضور الصوت', '4 kHz'),
              _buildEqSlider(4, 'الترددات العالية', '10 kHz'),
              const Divider(height: 24),
              const Text('الصدى والارتداد', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('مقدار الصدى', style: TextStyle(fontSize: 12)),
                  Text('${(_reverbMix * 100).round()}%', style: const TextStyle(color: accentColor, fontWeight: FontWeight.bold)),
                ],
              ),
              Slider(
                value: _reverbMix,
                min: 0,
                max: 0.8,
                divisions: 16,
                activeColor: accentColor,
                onChanged: _isProcessing ? null : (v) { setState(() => _reverbMix = v); _scheduleLiveEffects(); },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('حجم المكان', style: TextStyle(fontSize: 12)),
                  Text(_reverbRoom < 0.34 ? 'غرفة صغيرة' : (_reverbRoom < 0.67 ? 'قاعة متوسطة' : 'قاعة واسعة'),
                      style: const TextStyle(color: accentColor, fontSize: 12)),
                ],
              ),
              Slider(
                value: _reverbRoom,
                min: 0,
                max: 1,
                divisions: 10,
                activeColor: accentColor,
                onChanged: _isProcessing ? null : (v) { setState(() => _reverbRoom = v); _scheduleLiveEffects(); },
              ),
              const Text('اترك مقدار الصدى عند صفر إذا أردت تطبيق معادل الترددات فقط.',
                  style: TextStyle(color: Colors.grey, fontSize: 11)),
              for (var i = 0; i < _extraEffects.length; i++) ...[
                Text('${['Delay (ms)', 'Echo', 'Bass (dB)', 'تقليل الضوضاء', 'سرعة الصوت', 'درجة النغمة'][i]}: ${_extraEffects[i].toStringAsFixed(2)}'),
                Slider(value: _extraEffects[i], min: [0.0, 0.0, 0.0, 0.0, 0.5, 0.8][i], max: [2000.0, 0.8, 12.0, 30.0, 2.0, 1.25][i], onChanged: _isProcessing ? null : (v) { setState(() => _extraEffects[i] = v); _scheduleLiveEffects(); }),
              ],
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _isProcessing ? null : () {
              setState(() {
                for (var i = 0; i < _eqGains.length; i++) { _eqGains[i] = 0; }
                _reverbMix = 0;
                _reverbRoom = 0.5;
                _outputVolume = 1.0;
                _extraEffects.setAll(0, [0, 0, 0, 0, 1, 1]);
              });
              _scheduleLiveEffects();
            },
            icon: const Icon(Icons.restart_alt_rounded),
            label: const Text('إعادة ضبط المؤثرات'),
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            onPressed: _isProcessing ? null : () {
              _runAudioOperation(
                () => FFmpegService.applyAudioEffects(
                  input: _importedAudioFile!.path,
                  low: _eqGains[0],
                  lowMid: _eqGains[1],
                  mid: _eqGains[2],
                  highMid: _eqGains[3],
                  high: _eqGains[4],
                  reverbMix: _reverbMix,
                  reverbRoom: _reverbRoom,
                  outputVolume: _outputVolume,
                  delayMs: _extraEffects[0].round(),
                  echoMix: _extraEffects[1],
                  bass: _extraEffects[2],
                  noiseReduction: _extraEffects[3],
                  speed: _extraEffects[4],
                  pitch: _extraEffects[5],
                ),
                'معالجة الصوت بالمعادل والصدى',
              );
            },
            icon: const Icon(Icons.graphic_eq_rounded),
            label: const Text('تطبيق المعالجة وإنشاء نسخة جديدة'),
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          const SizedBox(height: 4),
          const Text('يُحفظ الناتج كملف WAV جديد، ولا يُستبدل الملف الأصلي.',
              textAlign: TextAlign.center, style: TextStyle(color: Colors.grey, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _buildConvertPanel() {
    if (_importedAudioFile == null) {
      return const SizedBox.shrink();
    }

    return _sectionCard(
      title: 'تحويل الصيغ الصوتية',
      icon: Icons.transform_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            value: _targetFormat,
            decoration: const InputDecoration(
              labelText: 'صيغة التصدير',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'mp3', child: Text('MP3')),
              DropdownMenuItem(value: 'm4a', child: Text('M4A - AAC')),
              DropdownMenuItem(value: 'wav', child: Text('WAV')),
              DropdownMenuItem(value: 'aac', child: Text('AAC')),
            ],
            onChanged: _isProcessing
                ? null
                : (value) {
                    if (value != null) {
                      setState(() {
                        _targetFormat = value;
                      });
                    }
                  },
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _isProcessing
                ? null
                : () {
                    _runAudioOperation(
                      () => FFmpegService.convertFormat(
                        input: _importedAudioFile!.path,
                        targetExt: _targetFormat,
                      ),
                      'تحويل صيغة الصوت',
                    );
                  },
            icon: const Icon(Icons.swap_horiz_rounded),
            label: const Text('تنفيذ التحويل'),
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.all(14),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusPanel() {
    if (_statusMessage.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _isError ? Colors.red.shade50 : const Color(0xFFEAF4FA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _isError ? Colors.red.shade300 : const Color(0xFFC6A15B),
        ),
      ),
      child: Text(
        _statusMessage,
        textDirection: TextDirection.rtl,
        style: TextStyle(
          color: _isError ? Colors.red.shade900 : const Color(0xFF285E83),
          fontSize: 12,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحة الصوت وملفات MP3'),
        backgroundColor: accentColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'تغيير وجهة الحفظ',
            onPressed: () => ExportDestinationService.chooseDestination(context),
            icon: const Icon(Icons.drive_file_move_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildRecordingPanel(),
              _buildImportPanel(),
              _buildPlayerPanel(),
              _buildTrimPanel(),
              _buildAudioEffectsPanel(),
              if (_importedAudioFile != null) Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: FilledButton.icon(
                  onPressed: _isProcessing || _isImporting || _isRecording ? null : _openProfessionalExport,
                  icon: const Icon(Icons.tune_rounded),
                  label: const Text('التصدير الاحترافي للملف الصوتي الحالي'),
                ),
              ),
              _buildConvertPanel(),
              if (_isProcessing) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(color: accentColor),
                const SizedBox(height: 8),
                const Text(
                  'جاري تنفيذ العملية الصوتية...',
                  textAlign: TextAlign.center,
                ),
              ],
              _buildStatusPanel(),
              if (_processedAudioFile != null) ...[
                OutlinedButton.icon(
                  onPressed: _isProcessing ? null : () async {
                    try {
                      await Share.shareXFiles([XFile(_processedAudioFile!.path)]);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت المشاركة: $e')));
                    }
                  },
                  icon: const Icon(Icons.share),
                  label: const Text('مشاركة ونشر الملف'),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.check_circle,
                      color: Colors.green,
                    ),
                    title: const Text('الملف المعالج جاهز'),
                    subtitle: Text(p.basename(_processedAudioFile!.path)),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              const Center(
                child: Text(
                  'WE CUT | Islamic Audio Studio',
                  style: TextStyle(
                    color: Colors.grey,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AudioWaveformPainter extends CustomPainter {
  const _AudioWaveformPainter({required this.samples, required this.color});

  final List<double> samples;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty || size.width <= 0 || size.height <= 0) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final centerY = size.height / 2;
    final step = size.width / samples.length;
    for (var i = 0; i < samples.length; i++) {
      final amplitude = (samples[i].clamp(0.04, 1.0) * size.height * 0.46);
      final x = (i + 0.5) * step;
      canvas.drawLine(Offset(x, centerY - amplitude),
          Offset(x, centerY + amplitude), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AudioWaveformPainter oldDelegate) =>
      oldDelegate.samples != samples || oldDelegate.color != color;
}

