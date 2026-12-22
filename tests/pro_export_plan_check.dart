import 'dart:convert';
import 'dart:io';
import '../lib/services/pro_export_plan.dart';

void check(bool ok, String message) { if (!ok) throw StateError(message); }

Future<void> run(String program, List<String> args) async {
  final result = await Process.run(program, args);
  if (result.exitCode != 0) throw StateError('$program failed: ${result.stderr}');
}

Future<Map<String, dynamic>> probe(String path) async {
  final result = await Process.run('ffprobe', ['-v','error','-show_streams','-show_format','-of','json',path]);
  if (result.exitCode != 0) throw StateError('Probe failed');
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

Future<void> main(List<String> args) async {
  final tagged=<String,String>{'pix_fmt':'yuv420p','color_range':'tv','color_space':'bt709',
    'color_transfer':'bt709','color_primaries':'bt709'};
  check(ProExportPlan.directWatermarkEligible(tagged),'Tagged SDR route rejected');
  check(!ProExportPlan.directWatermarkEligible(null),'Unknown color metadata accepted');
  for(final entry in {'pix_fmt':'yuv420p10le','color_range':'pc','color_space':'bt2020nc',
      'color_transfer':'smpte2084','color_primaries':'bt2020'}.entries){
    check(!ProExportPlan.directWatermarkEligible({...tagged,entry.key:entry.value}),'Incompatible color metadata accepted');
  }
  final branded=ProExportPlan(video:true,format:'mp4',durationMs:2000,hasAudio:true,
    maxEdge:3840,watermark:true);
  check(branded.arguments('in','out',watermarkPath:'logo').any((x)=>x.contains('format=auto,format=yuv420p')),
    'Original watermark path changed');
  check(branded.arguments('in','out',watermarkPath:'logo',directYuv420Watermark:true)
    .any((x)=>x.contains('format=yuv420,format=yuv420p')),'Direct SDR path absent');
  check(branded.arguments('in','out',watermarkPath:'logo',sourceWidth:3840,sourceHeight:2160,
    directYuv420Watermark:true).any((x)=>x.contains('[0:v:0]null[base]')),
    'Measured UHD identity-scale bypass absent');
  for(final dimensions in [[1920,1080],[2160,3840],[0,0],[4096,2160]]){
    check(!branded.canBypassIdentityScale(sourceWidth:dimensions[0],sourceHeight:dimensions[1],
      directYuv420Watermark:true),'Unsafe identity-scale bypass');
  }
  check(!branded.canBypassIdentityScale(sourceWidth:3840,sourceHeight:2160,
    directYuv420Watermark:false),'Unknown colors must retain scaling');
  for(final settings in [[1920,0],[3840,30]]){
    final other=ProExportPlan(video:true,format:'mp4',durationMs:2000,hasAudio:true,
      maxEdge:settings[0],fps:settings[1],watermark:true);
    check(!other.canBypassIdentityScale(sourceWidth:3840,sourceHeight:2160,
      directYuv420Watermark:true),'Resize or cadence change must retain filtering');
  }
  final target = ProExportPlan.bitrateForSize(25, 60000, 192)!;
  final budget = ProExportPlan(video:true, format:'mp4', durationMs:60000,
    hasAudio:true, videoKbps:target);
  check(target == 2974 && budget.estimatedMb! <= 25, 'Size budget arithmetic');
  check(ProExportPlan.bitrateForSize(0.1, 60000, 192) == null, 'Reject tiny budget');
  check(ProExportPlan.bitrateForSize(double.infinity, 60000, 192) == null, 'Reject infinite budget');
  final quality = ProExportPlan(video:true, format:'mp4', durationMs:60000, hasAudio:true);
  check(quality.estimatedMb == null, 'CRF estimate must be unknown');
  final wav = ProExportPlan(video:false, format:'wav', durationMs:60000, hasAudio:true);
  check((wav.estimatedMb! - 11.52).abs() < 0.001, 'PCM size estimate');
  final cmd = budget.arguments('/path with space/a.mp4','/path with space/b.mp4');
  check(cmd.contains('/path with space/a.mp4') && cmd.last == '/path with space/b.mp4', 'Argument paths');
  check(cmd.contains('-b:v') && !cmd.contains('-crf'), 'Bitrate vs CRF');
  check(quality.arguments('a','b').contains('-crf'), 'CRF arguments');
  var rejected = false;
  try { quality.arguments('same','same'); } on FormatException { rejected = true; }
  check(rejected, 'Reject source overwrite');
  rejected = false;
  try { const ProExportPlan(video:true,format:'bad',durationMs:1,hasAudio:false).validate(); }
  on FormatException { rejected = true; }
  check(rejected, 'Reject invalid format');

  if (args.contains('--smoke')) {
    final dir = await Directory.systemTemp.createTemp('wecut export ');
    try {
      final source = '${dir.path}/source.mp4';
      await run('ffmpeg',['-v','error','-y','-f','lavfi','-i','testsrc2=size=640x360:rate=25',
        '-f','lavfi','-i','sine=frequency=440:sample_rate=48000','-t','2',
        '-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',source]);
      for (final format in ProExportPlan.videoFormats) {
        final output = '${dir.path}/out.$format';
        final plan = ProExportPlan(video:true,format:format,durationMs:1000,hasAudio:true,
          selection:true,startMs:500,maxEdge:854,fps:30,videoKbps:1000);
        await run('ffmpeg',['-v','error',...plan.arguments(source,output)]);
        final data = await probe(output);
        final streams = data['streams'] as List;
        final video = streams.firstWhere((s) => s['codec_type']=='video');
        check(video['codec_name']=='h264' && video['width']==640 && video['height']==360,'Video codec or unwanted upscaling: $format');
        check(video['r_frame_rate']=='30/1','Frame rate: $format');
        check(streams.any((s)=>s['codec_type']=='audio'),'Missing audio: $format');
        final duration=double.parse(data['format']['duration'] as String);
        check(duration >= 0.9 && duration < 1.3,'Trim duration: $format');
      }
      final codecs = {'mp3':'mp3', 'm4a':'aac', 'wav':'pcm_s16le', 'flac':'flac'};
      for (final format in ProExportPlan.audioFormats) {
        final output = '${dir.path}/audio.$format';
        final plan = ProExportPlan(video:false,format:format,durationMs:2000,hasAudio:true,
          sampleRate:44100,channels:1,audioKbps:128);
        await run('ffmpeg',['-v','error',...plan.arguments(source,output)]);
        final streams = (await probe(output))['streams'] as List;
        check(streams.length==1 && streams[0]['codec_name']==codecs[format] &&
          streams[0]['sample_rate']=='44100' && streams[0]['channels']==1,'Audio spec: $format');
      }
      final silent = '${dir.path}/silent.mp4';
      await run('ffmpeg',['-v','error','-y','-f','lavfi','-i','testsrc2=size=320x180:rate=25',
        '-t','1','-c:v','libx264',silent]);
      final silentOut = '${dir.path}/silent-out.mp4';
      await run('ffmpeg',['-v','error',...const ProExportPlan(video:true,format:'mp4',durationMs:1000,
        hasAudio:false).arguments(silent,silentOut)]);
      check(((await probe(silentOut))['streams'] as List).length==1,'Silent video export');
      check(await File(source).length()>0,'Original preserved');
      print('FFmpeg smoke: 3 video containers, 4 audio formats, and silent video passed.');
    } finally { await dir.delete(recursive:true); }
  }
  print('Professional export plan checks passed.');
}
