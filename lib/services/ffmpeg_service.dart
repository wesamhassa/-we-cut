import 'text_overlay_geometry.dart';
import 'h264_encoder_policy.dart';
import 'native_filter_policy.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'media_intake_policy.dart';

class FFmpegService {
  static const List<String> _audioExtensions = [
    'mp3',
    'm4a',
    'aac',
    'wav',
    'ogg',
    'opus',
    'flac',
  ];

  static Future<String> _buildOutputPath(
    String prefix,
    String ext, {
    String folder = 'processed',
  }) async {
    final docs = await getApplicationDocumentsDirectory();
    final workDir = Directory(p.join(docs.path, 'WE_CUT', folder));

    if (!await workDir.exists()) {
      await workDir.create(recursive: true);
    }

    final cleanExt = ext.toLowerCase().replaceAll('.', '');
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    return p.join(workDir.path, '${prefix}_${timestamp}.$cleanExt');
  }

  static Future<void> _validateInputFile(String filePath,{bool media=true}) async {
    MediaIntakePolicy.validateLegacyPath(filePath);
    if (filePath.trim().isEmpty) {
      throw Exception('مسار الملف المدخل فارغ.');
    }
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('الملف غير موجود في المسار المحدد.');
    }
    if (await file.length() == 0) {
      throw Exception('الملف المدخل فارغ أو تالف (0 بايت).');
    }
    if(media)await MediaIntakePolicy.inspect(file);
  }

  static void _validateTimeRange(Duration start, Duration end) {
    if (start < Duration.zero) {
      throw Exception('وقت البداية لا يمكن أن يكون أقل من الصفر.');
    }
    if (end <= start) {
      throw Exception('وقت النهاية يجب أن يكون أكبر من وقت البداية.');
    }
    if ((end - start).inMilliseconds < 200) {
      throw Exception('مدة المقطع المحدد قصيرة جداً (الحد الأدنى 0.2 ثانية).');
    }
  }

  static Future<File> _execute(String command, String outputPath) async {
    final output = File(outputPath);

    try {
      final session = await FFmpegKit.execute(command);
      final returnCode = await session.getReturnCode();

      if (ReturnCode.isSuccess(returnCode)) {
        if (await output.exists() && await output.length() > 0) {
          return output;
        }
        throw Exception('انتهت المعالجة دون إنشاء ملف صالح.');
      }

      final String? rawLogs = await session.getLogsAsString();
      final logs = rawLogs ?? '';
      final shortLog =
          logs.length > 700 ? logs.substring(logs.length - 700) : logs;

      throw Exception('فشلت معالجة FFmpeg:\n$shortLog');
    } catch (e) {
      if (await output.exists()) {
        await output.delete();
      }
      rethrow;
    }
  }

  static Future<bool> _hasAudioStream(String mediaPath) async {
    try {
      final session = await FFprobeKit.getMediaInformation(mediaPath);
      final info = session.getMediaInformation();
      if (info == null) return false;
      return info.getStreams().any((stream) => stream.getType() == 'audio');
    } catch (_) {
      return false;
    }
  }

  static String _audioCodecArgs(String ext) {
    switch (ext.toLowerCase()) {
      case 'mp3':
        return '-c:a libmp3lame -q:a 2';
      case 'wav':
        return '-c:a pcm_s16le';
      case 'flac':
        return '-c:a flac';
      case 'ogg':
        return '-c:a libvorbis -q:a 4';
      case 'opus':
        return '-c:a libopus -b:a 128k';
      case 'm4a':
      case 'aac':
      default:
        return '-c:a aac -b:a 192k';
    }
  }

  static Future<File> trimAudio({
    required String input,
    required Duration start,
    required Duration end,
    String ext = 'mp3',
  }) async {
    await _validateInputFile(input);
    _validateTimeRange(start, end);

    final cleanExt = ext.toLowerCase().replaceAll('.', '');
    if (!_audioExtensions.contains(cleanExt)) {
      throw Exception('صيغة الصوت غير مدعومة.');
    }

    final duration = end - start;
    final out = await _buildOutputPath('audio_trim', cleanExt, folder: 'audio');
    final codec = _audioCodecArgs(cleanExt);

    final cmd =
        '-y '
        '-ss ${_formatTimestamp(start)} '
        '${MediaIntakePolicy.inputOptionText} -i "$input" '
        '-t ${_formatTimestamp(duration)} '
        '-vn $codec '
        '-map 0:a:0 '
        '"$out"';

    return _execute(cmd, out);
  }

  static Future<File> extractAudio({
    required String videoPath,
    String targetExt = 'mp3',
  }) async {
    await _validateInputFile(videoPath);

    final hasAudio = await _hasAudioStream(videoPath);
    if (!hasAudio) {
      throw Exception('الفيديو المحدد لا يحتوي على مسار صوتي لاستخراجه.');
    }

    final cleanExt = targetExt.toLowerCase().replaceAll('.', '');
    if (!_audioExtensions.contains(cleanExt)) {
      throw Exception('صيغة الصوت المطلوبة غير مدعومة.');
    }
    final out = await _buildOutputPath('extracted_audio', cleanExt, folder: 'audio');
    final codec = _audioCodecArgs(cleanExt);

    final cmd = '-y ${MediaIntakePolicy.inputOptionText} -i "$videoPath" -vn $codec "$out"';
    return _execute(cmd, out);
  }


  /// Applies a five-band parametric EQ and optional room echo/reverb.
  /// The source file is never overwritten; output is written to WE_CUT/audio.
  static Future<File> applyAudioEffects({
    required String input,
    double low = 0,
    double lowMid = 0,
    double mid = 0,
    double highMid = 0,
    double high = 0,
    double reverbMix = 0,
    double reverbRoom = 0.5,
    double outputVolume = 1.0,
    int delayMs = 0,
    double echoMix = 0,
    double bass = 0,
    double noiseReduction = 0,
    double speed = 1,
    double pitch = 1,
  }) async {
    await _validateInputFile(input);
    if (!await _hasAudioStream(input)) {
      throw Exception('الملف لا يحتوي على مسار صوتي.');
    }
    final gains = [low, lowMid, mid, highMid, high, reverbMix, reverbRoom, outputVolume, echoMix, bass, noiseReduction, speed, pitch];
    if (gains.any((value) => !value.isFinite)) {
      throw Exception('إعدادات المؤثرات تحتوي على قيمة غير صالحة.');
    }

    final bands = [
      'equalizer=f=100:t=q:w=1:g=${low.clamp(-12.0, 12.0).toStringAsFixed(1)}',
      'equalizer=f=350:t=q:w=1:g=${lowMid.clamp(-12.0, 12.0).toStringAsFixed(1)}',
      'equalizer=f=1000:t=q:w=1:g=${mid.clamp(-12.0, 12.0).toStringAsFixed(1)}',
      'equalizer=f=4000:t=q:w=1:g=${highMid.clamp(-12.0, 12.0).toStringAsFixed(1)}',
      'equalizer=f=10000:t=q:w=1:g=${high.clamp(-12.0, 12.0).toStringAsFixed(1)}',
    ];
    final mix = reverbMix.clamp(0.0, 0.8);
    if (mix > 0.001) {
      final delay = (70 + reverbRoom.clamp(0.0, 1.0) * 130).round();
      final decay = (0.15 + mix * 0.65).clamp(0.15, 0.8);
      bands.add('aecho=0.85:0.85:$delay:${decay.toStringAsFixed(2)}');
    }

    if (delayMs > 0) bands.add('adelay=${delayMs.clamp(0, 2000)}:all=1');
    if (echoMix > 0) bands.add('aecho=0.8:0.8:350:${echoMix.clamp(0.0, 0.8)}');
    if (bass != 0) bands.add('bass=g=${bass.clamp(0.0, 12.0)}');
    if (noiseReduction > 0) bands.add('afftdn=nr=${noiseReduction.clamp(0.01, 30.0)}');
    final safePitch = pitch.clamp(0.8, 1.25);
    if (safePitch != 1) {
      bands.addAll(['aresample=48000', 'asetrate=${(48000 * safePitch).round()}', 'aresample=48000', 'atempo=${1 / safePitch}']);
    }
    if (speed != 1) bands.add('atempo=${speed.clamp(0.5, 2.0)}');
    // Prevent boosted EQ and bass from clipping the PCM output.
    if ([low, lowMid, mid, highMid, high, bass].any((gain) => gain > 0)) {
      bands.add('alimiter=limit=0.95:level=false:latency=true');
    }
    bands.add('volume=${outputVolume.clamp(0.0, 1.0).toStringAsFixed(3)}');
    final out = await _buildOutputPath('audio_studio', 'wav', folder: 'audio');
    final cmd = '-y ${MediaIntakePolicy.inputOptionText} -i "$input" -vn -af "${bands.join(',')}" '
        '-c:a pcm_s16le -ar 48000 "$out"';
    return _execute(cmd, out);
  }

  /// Non-destructive spoken-word cleanup. Silence removal is opt-in
  /// because pauses may be meaningful in lectures and Quran recitation.
  static Future<File> cleanSpeech({
    required String input,
    bool normalize = true,
    int targetLufs = -16,
    bool highPass = false,
    int humHz = 0,
    bool compress = false,
    bool limiter = false,
    bool removeSilence = false,
    double noiseReduction = 0,
    double fadeSeconds = 0,
    Duration? rangeStart,
    Duration? rangeEnd,
    Duration? sourceDuration,
  }) async {
    await _validateInputFile(input);
    if (!await _hasAudioStream(input)) {
      throw Exception('الملف لا يحتوي على مسار صوتي.');
    }
    if (!noiseReduction.isFinite || !fadeSeconds.isFinite) {
      throw ArgumentError('Invalid audio cleanup settings');
    }
    final filters = <String>[];
    if (highPass) filters.add('highpass=f=80');
    if (humHz == 50 || humHz == 60) filters.add('bandreject=f=$humHz:t=q:w=8');
    if (noiseReduction > 0) {
      filters.add('afftdn=nr=${noiseReduction.clamp(1.0, 30.0)}');
    }
    if (removeSilence) {
      filters.add('silenceremove=stop_periods=-1:stop_duration=1.5:stop_threshold=-50dB:stop_silence=0.35');
    }
    if (compress) {
      filters.add('acompressor=threshold=0.125:ratio=3:attack=15:release=180:makeup=1.5');
    }
    if (normalize) {
      filters.add('loudnorm=I=${targetLufs.clamp(-23, -14)}:TP=-1.5:LRA=11');
    }
    if (fadeSeconds > 0) {
      final fade = fadeSeconds.clamp(0.05, 2.0);
      filters.addAll(['afade=t=in:d=$fade', 'areverse', 'afade=t=in:d=$fade', 'areverse']);
    }
    if (limiter) {
      filters.add('alimiter=limit=0.841395:level=false:attack=5:release=80:latency=true');
    }
    if (filters.isEmpty) {
      throw ArgumentError('اختر معالجة واحدة على الأقل.');
    }
    final out = await _buildOutputPath('speech_clean', 'wav', folder: 'audio');
    if (rangeStart == null && rangeEnd == null) {
      return _execute('-y ${MediaIntakePolicy.inputOptionText} -i "$input" -map 0:a:0 -vn -af "${filters.join(',')}" -ar 48000 -c:a pcm_s16le "$out"', out);
    }
    if (rangeStart == null || rangeEnd == null || sourceDuration == null ||
        rangeStart < Duration.zero || rangeEnd > sourceDuration ||
        rangeEnd - rangeStart < const Duration(milliseconds: 200) || removeSilence) {
      throw ArgumentError('نطاق المعالجة غير صالح أو يتضمن تغيير المدة.');
    }
    String seconds(Duration d) => (d.inMicroseconds / 1000000).toStringAsFixed(6);
    final start = seconds(rangeStart);
    final end = seconds(rangeEnd);
    final hasBefore = rangeStart > Duration.zero;
    final hasAfter = rangeEnd < sourceDuration;
    final count = 1 + (hasBefore ? 1 : 0) + (hasAfter ? 1 : 0);
    if (count == 1) {
      return _execute('-y ${MediaIntakePolicy.inputOptionText} -i "$input" -map 0:a:0 -vn -af "${filters.join(',')}" -ar 48000 -c:a pcm_s16le "$out"', out);
    }
    final labels = [if (hasBefore) '[pre]', '[selected]', if (hasAfter) '[post]'];
    final graph = <String>['[0:a:0]asplit=$count${labels.join()}'];
    const format = 'aresample=48000,aformat=sample_fmts=fltp';
    final outputs = <String>[];
    if (hasBefore) {
      graph.add('[pre]atrim=end=$start,asetpts=PTS-STARTPTS,$format[p]');
      outputs.add('[p]');
    }
    graph.add('[selected]atrim=start=$start:end=$end,asetpts=PTS-STARTPTS,${filters.join(',')},$format[m]');
    outputs.add('[m]');
    if (hasAfter) {
      graph.add('[post]atrim=start=$end,asetpts=PTS-STARTPTS,$format[q]');
      outputs.add('[q]');
    }
    graph.add('${outputs.join()}concat=n=$count:v=0:a=1[out]');
    return _execute('-y ${MediaIntakePolicy.inputOptionText} -i "$input" -filter_complex "${graph.join(';')}" -map "[out]" -vn -ar 48000 -c:a pcm_s16le "$out"', out);
  }

  /// Static frequency/time view of up to 60 seconds to limit mobile RAM use.
  static Future<File> audioSpectrogram({
    required String input,
    required Duration start,
    required Duration duration,
  }) async {
    await _validateInputFile(input);
    if (start < Duration.zero || duration <= Duration.zero ||
        duration > const Duration(seconds: 60)) {
      throw ArgumentError('مدة تحليل الطيف غير صالحة.');
    }
    final out = await _buildOutputPath('spectrum', 'png', folder: 'preview');
    return _execute('-y -ss ${_formatTimestamp(start)} -t ${_formatTimestamp(duration)} ${MediaIntakePolicy.inputOptionText} -i "$input" '
        '-filter_complex "[0:a:0]aresample=22050,showspectrumpic=s=960x360:legend=1:scale=log:color=intensity[v]" '
        '-map "[v]" -frames:v 1 -an -c:v png -threads 1 "$out"', out);
  }

  static Future<File> convertFormat({
    required String input,
    required String targetExt,
  }) async {
    await _validateInputFile(input);

    final cleanExt = targetExt.toLowerCase().replaceAll('.', '');
    if (cleanExt.isEmpty) {
      throw Exception('يرجى تحديد صيغة تصدير صالحة.');
    }

    const videoExtensions = {'mp4', 'mov', 'mkv', 'webm', 'avi'};
    if (!_audioExtensions.contains(cleanExt) &&
        !videoExtensions.contains(cleanExt)) {
      throw Exception('صيغة التصدير غير مدعومة.');
    }

    if (_audioExtensions.contains(cleanExt)) {
      final hasAudio = await _hasAudioStream(input);
      if (!hasAudio) {
        throw Exception('الملف لا يحتوي على مسار صوتي.');
      }

      final out = await _buildOutputPath('audio_conv', cleanExt, folder: 'audio');
      final codec = _audioCodecArgs(cleanExt);
      final cmd = '-y ${MediaIntakePolicy.inputOptionText} -i "$input" -vn $codec "$out"';
      return _execute(cmd, out);
    }

    final out = await _buildOutputPath('video_conv', cleanExt, folder: 'video');
    final codec = switch(cleanExt) {
      'webm' => '-c:v libvpx-vp9 -b:v 0 -crf 30 -deadline good -cpu-used 4 -c:a libopus -b:a 128k',
      'avi' => '-c:v mpeg4 -q:v 3 -c:a libmp3lame -b:a 192k',
      _ => '${H264EncoderPolicy.text(crf:23)} -c:a aac -b:a 192k',
    };
    final fastStart = cleanExt == 'mp4' || cleanExt == 'mov' ? '-movflags +faststart' : '';
    final cmd = '-y ${MediaIntakePolicy.inputOptionText} -i "$input" $codec $fastStart "$out"';
    return _execute(cmd, out);
  }

  /// Creates a lower-resolution temporary proxy for smoother editing preview.
  /// The original source is never modified.
  static Future<File> createVideoPreviewProxy({
    required String input,
    required int maxWidth,
    required int maxHeight,
  }) async {
    await _validateInputFile(input);
    if (maxWidth < 240 || maxHeight < 240 ||
        maxWidth > 1920 || maxHeight > 1920 ||
        maxWidth.isOdd || maxHeight.isOdd) {
      throw Exception('أبعاد معاينة الفيديو غير صالحة.');
    }

    final out = await _buildOutputPath(
      'preview_${maxWidth}x${maxHeight}',
      'mp4',
      folder: 'preview',
    );
    final scale = 'scale=$maxWidth:$maxHeight:'
        'force_original_aspect_ratio=decrease:force_divisible_by=2';
    final cmd = '-y ${MediaIntakePolicy.inputOptionText} -i "$input" -vf "$scale,setsar=1,format=yuv420p" '
        '-map 0:v:0 -map 0:a? ${H264EncoderPolicy.text(crf:30,preset:'ultrafast',maxEdge:maxWidth>maxHeight?maxWidth:maxHeight)} '
        '-c:a aac -b:a 96k -movflags +faststart "$out"';
    return _execute(cmd, out);
  }

  static Future<File> resizeVideoForPlatform({
    required String input,
    required int width,
    required int height,
    required bool cropToFill,
    String background = 'black',
    int crf = 23,
    bool improveSpeech = false,
  }) async {
    await _validateInputFile(input);

    if (width < 144 || height < 144 || width > 3840 || height > 3840 ||
        width.isOdd || height.isOdd) {
      throw Exception('أبعاد التصدير غير صالحة؛ يجب أن تكون زوجية وبين 144 و3840 بكسل.');
    }

    final out = await _buildOutputPath(
      'platform_${width}x$height',
      'mp4',
      folder: 'exports',
    );
    final safeColor = ['black', 'white', 'blue'].contains(background) ? background : 'black';
    final scaleFilter = cropToFill
        ? 'scale=$width:$height:force_original_aspect_ratio=increase,crop=$width:$height'
        : 'scale=$width:$height:force_original_aspect_ratio=decrease:force_divisible_by=2,'
          'pad=$width:$height:(ow-iw)/2:(oh-ih)/2:color=$safeColor';
    final safeCrf = crf.clamp(18, 35);
    final audioFilter = improveSpeech && await _hasAudioStream(input)
        ? '-af "highpass=f=65,afftdn=nr=8,loudnorm=I=-16:TP=-2:LRA=11" -ar 48000 '
        : '';
    final cmd =
        '-y ${MediaIntakePolicy.inputOptionText} -i "$input" ${!cropToFill && background == 'blur' ? '-filter_complex "[0:v]split=2[bg][fg];[bg]scale=$width:$height:force_original_aspect_ratio=increase,crop=$width:$height,${NativeFilterPolicy.backgroundBlur}[b];[fg]scale=$width:$height:force_original_aspect_ratio=decrease:force_divisible_by=2[f];[b][f]overlay=(W-w)/2:(H-h)/2,setsar=1,fps=30,format=yuv420p[v]"' : '-vf "$scaleFilter,setsar=1,fps=30,format=yuv420p"'} '
        '-map ${!cropToFill && background == 'blur' ? '"[v]"' : '0:v:0'} -map 0:a? ${H264EncoderPolicy.text(crf:safeCrf.toInt(),maxEdge:width>height?width:height,fps:30)} '
        '$audioFilter-c:a aac -b:a 192k -movflags +faststart "$out"';

    return _execute(cmd, out);
  }

  static Future<File> trimVideo({
    required String input,
    required Duration start,
    required Duration end,
  }) async {
    await _validateInputFile(input);
    _validateTimeRange(start, end);

    final duration = end - start;
    final out = await _buildOutputPath('video_trim', 'mp4', folder: 'video');
    final cmd =
        '-y -ss ${_formatTimestamp(start)} ${MediaIntakePolicy.inputOptionText} -i "$input" '
        '-t ${_formatTimestamp(duration)} '
        '${H264EncoderPolicy.text(crf:23)} '
        '-c:a aac -b:a 192k -movflags +faststart "$out"';

    return _execute(cmd, out);
  }

  static Future<File> compressVideo({
    required String input,
    int crf = 28,
  }) async {
    await _validateInputFile(input);

    final safeCrf = crf.clamp(18, 40);
    final out = await _buildOutputPath('video_compressed', 'mp4', folder: 'video');
    final cmd =
        '-y ${MediaIntakePolicy.inputOptionText} -i "$input" ${H264EncoderPolicy.text(crf:safeCrf.toInt())} '
        '-c:a aac -b:a 128k -movflags +faststart "$out"';

    return _execute(cmd, out);
  }

  static Future<File> mergeVideos({required List<String> inputs}) async {
    if (inputs.length < 2) {
      throw Exception('يرجى اختيار مقطعي فيديو على الأقل لإتمام الدمج.');
    }

    for (final path in inputs) {
      await _validateInputFile(path);
    }

    final out = await _buildOutputPath('merged_video', 'mp4', folder: 'exports');
    final inputArgs = StringBuffer();
    final filterParts = StringBuffer();
    final concatInputs = StringBuffer();

    for (int i = 0; i < inputs.length; i++) {
      inputArgs.write('${MediaIntakePolicy.inputOptionText} -i "${inputs[i]}" ');
      final hasAudio = await _hasAudioStream(inputs[i]);

      filterParts.write(
        '[$i:v]scale=1280:720:force_original_aspect_ratio=decrease,'
        'pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p[v$i];',
      );

      if (hasAudio) {
        filterParts.write(
          '[$i:a]aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo[a$i];',
        );
      } else {
        filterParts.write(
          'anullsrc=channel_layout=stereo:sample_rate=44100[a$i];',
        );
      }
      concatInputs.write('[v$i][a$i]');
    }

    filterParts.write('${concatInputs}concat=n=${inputs.length}:v=1:a=1[outv][outa]');

    final cmd =
        '-y ${inputArgs.toString()} '
        '-filter_complex "${filterParts.toString()}" '
        '-map "[outv]" -map "[outa]" '
        '${H264EncoderPolicy.text(crf:23)} -c:a aac -b:a 192k '
        '-movflags +faststart -shortest "$out"';

    return _execute(cmd, out);
  }

  static Future<File> mergeAudioToVideo({
    required String videoPath,
    required String audioPath,
    double audioVolume = 1.0,
    bool keepOriginalVideoAudio = false,
    double originalAudioVolume = 0.25,
  }) async {
    await _validateInputFile(videoPath);
    await _validateInputFile(audioPath);

    if (!audioVolume.isFinite || !originalAudioVolume.isFinite) {
      throw Exception('مستوى الصوت غير صالح.');
    }

    if (!await _hasAudioStream(audioPath)) {
      throw Exception('الملف الصوتي المحدد لا يحتوي على مسار صوتي.');
    }

    final safeVol = audioVolume.clamp(0.0, 3.0).toStringAsFixed(2);
    final out = await _buildOutputPath('mixed_video', 'mp4', folder: 'exports');

    final videoHasAudio = keepOriginalVideoAudio && await _hasAudioStream(videoPath);

    if (videoHasAudio) {
      final origVol = originalAudioVolume.clamp(0.0, 2.0).toStringAsFixed(2);
      final cmd =
          '-y ${MediaIntakePolicy.inputOptionText} -i "$videoPath" ${MediaIntakePolicy.inputOptionText} -i "$audioPath" '
          '-filter_complex "[0:a]volume=$origVol[va];[1:a]volume=$safeVol[aa];'
          '[va][aa]amix=inputs=2:duration=shortest:dropout_transition=2[aout]" '
          '-map 0:v -map "[aout]" -c:v copy -c:a aac -b:a 192k '
          '-movflags +faststart -shortest "$out"';
      return _execute(cmd, out);
    }

    final cmd =
        '-y ${MediaIntakePolicy.inputOptionText} -i "$videoPath" ${MediaIntakePolicy.inputOptionText} -i "$audioPath" '
        '-filter_complex "[1:a]volume=$safeVol[aout]" '
        '-map 0:v -map "[aout]" -c:v copy -c:a aac -b:a 192k '
        '-movflags +faststart -shortest "$out"';

    return _execute(cmd, out);
  }

  /// Burn a locally selected SRT into a new video. The original is preserved.
  static Future<File> burnSubtitles({
    required String input, required String subtitlePath,
    required int fontSize, required String font, required String color,
    required int alignment, bool preview = false,
  }) async {
    await _validateInputFile(input);
    await _validateInputFile(subtitlePath,media:false);
    if (!['Noto Naskh Arabic', 'Roboto'].contains(font) ||
        !['white', 'yellow', 'cyan'].contains(color) ||
        ![2, 5, 8].contains(alignment) || fontSize < 12 || fontSize > 48) {
      throw const FormatException('Invalid subtitle style');
    }
    final source = File(subtitlePath);
    if (await source.length() > 2 * 1024 * 1024) throw const FormatException('SRT exceeds 2 MB');
    final text = await source.readAsString();
    if (!RegExp(r'\d{2}:\d{2}:\d{2},\d{3}\s*-->\s*\d{2}:\d{2}:\d{2},\d{3}').hasMatch(text)) {
      throw const FormatException('Invalid SRT timing');
    }
    final temporary = await Directory.systemTemp.createTemp('wecut_sub_');
    try {
      final safe = await File(p.join(temporary.path, 'captions.srt')).writeAsString(text, flush: true);
      if (!RegExp(r'^/[a-zA-Z0-9_./-]+$').hasMatch(safe.path) ||
          input.contains('"') || input.contains('\\') || input.contains('\n')) {
        throw const FormatException('مسار غير مدعوم');
      }
      final primary = {'white':'&H00FFFFFF','yellow':'&H0000FFFF','cyan':'&H00FFFF00'}[color]!;
      final style = 'FontName=$font,FontSize=$fontSize,PrimaryColour=$primary,OutlineColour=&H00000000,Outline=2,Shadow=1,Alignment=$alignment,MarginV=20';
      final filter = "subtitles=filename='${safe.path}':fontsdir=/system/fonts:force_style='$style'";
      final out = await _buildOutputPath(preview ? 'subtitle_preview' : 'subtitled_video', 'mp4', folder: preview ? 'preview' : 'exports');
      final cmd = '-y ${MediaIntakePolicy.inputOptionText} -i "$input" ${preview ? "-t 10 " : ""}-vf "$filter" '
          '-map 0:v:0 -map 0:a? ${H264EncoderPolicy.text(crf:23)} '
          '-c:a aac -b:a 192k -movflags +faststart "$out"';
      return await _execute(cmd, out);
    } finally {
      await temporary.delete(recursive: true);
    }
  }

  static Future<File> addTextToVideo({
    required String input,
    required String text,
    Color textColor = Colors.white,
    double fontSize = 44,
    bool bottomPosition = true,
  }) async {
    await _validateInputFile(input);

    final cleanText = text.trim();
    if (cleanText.isEmpty||cleanText.length>2000||!fontSize.isFinite||fontSize<12||fontSize>120) {
      throw Exception('يرجى إدخال نص صالح لإضافته على الفيديو.');
    }

    final overlay = await _renderArabicTextOverlayPng(
      text: cleanText,
      textColor: textColor,
      fontSize: fontSize,
    );

    final overlayPng=overlay.file;
    try {
      final out = await _buildOutputPath('text_video', 'mp4', folder: 'exports');
      final graph=TextOverlayGeometry.graph(width:overlay.width,height:overlay.height,bottom:bottomPosition);

      final cmd =
          '-y ${MediaIntakePolicy.inputOptionText} -i "$input" ${MediaIntakePolicy.inputOptionText} -i "${overlayPng.path}" '
          '-filter_complex_threads 1 -filter_complex "$graph" '
          '${H264EncoderPolicy.text(crf:23)} -c:a copy '
          '-movflags +faststart "$out"';

      return await _execute(cmd, out);
    } finally {
      if (await overlayPng.exists()) {
        await overlayPng.delete();
      }
    }
  }

  static Future<({File file,int width,int height})> _renderArabicTextOverlayPng({
    required String text,
    required Color textColor,
    required double fontSize,
  }) async {
    const double canvasWidth = 1080;
    const double padding = 32;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    final style = TextStyle(
      fontFamily: 'Amiri',
      color: textColor,
      fontSize: fontSize,
      fontWeight: FontWeight.bold,
      height: 1.6,
      shadows: const [
        Shadow(blurRadius: 8, color: Colors.black87, offset: Offset(2, 2)),
      ],
    );

    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.rtl,
      textAlign: TextAlign.center,
    );

    painter.layout(maxWidth: canvasWidth - (padding * 2));
    final double canvasHeight = painter.height + (padding * 2);
    if(canvasHeight>4096){recorder.endRecording().dispose();throw const FormatException('النص طويل جدًا لإنشاء صورة واحدة.');}

    final bgPaint = Paint()..color = const Color.fromRGBO(0, 0, 0, 0.45);
    final roundedRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, canvasWidth, canvasHeight),
      const Radius.circular(24),
    );
    canvas.drawRRect(roundedRect, bgPaint);

    painter.paint(
      canvas,
      Offset((canvasWidth - painter.width) / 2, padding),
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(
      canvasWidth.toInt(),
      canvasHeight.toInt(),
    );
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    if (byteData == null) {
      throw Exception('تعذر إنشاء صورة النص العربي.');
    }

    // Keep the overlay in the app's persistent workspace rather than cache.
    // Android may clear cache files while media processing is running.
    final docsDir = await getApplicationDocumentsDirectory();
    final overlayDir = Directory(p.join(docsDir.path, 'WE_CUT', 'overlays'));
    if (!await overlayDir.exists()) {
      await overlayDir.create(recursive: true);
    }

    final pngFile = File(
      p.join(
        overlayDir.path,
        'ar_overlay_${DateTime.now().microsecondsSinceEpoch}.png',
      ),
    );
    await pngFile.writeAsBytes(
      byteData.buffer.asUint8List(),
      flush: true,
    );

    if (!await pngFile.exists() || await pngFile.length() == 0) {
      throw Exception('تعذر حفظ صورة النص العربي في مساحة عمل التطبيق.');
    }
    return (file:pngFile,width:canvasWidth.toInt(),height:canvasHeight.toInt());
  }

  static String _formatTimestamp(Duration duration) {
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    final millis = duration.inMilliseconds.remainder(1000).toString().padLeft(3, '0');
    return '$hours:$minutes:$seconds.$millis';
  }
}
