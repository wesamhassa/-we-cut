import 'dart:io';
import 'package:path/path.dart' as p;
import '../lib/services/media_intake_policy.dart';
import '../lib/services/pro_export_plan.dart';

void check(bool v,String message){if(!v)throw StateError(message);}
void reject(void Function() f){try{f();}catch(_){return;}throw StateError('Expected rejection');}
Future<void> rejectAsync(Future<dynamic> Function() f)async{try{await f();}catch(_){return;}throw StateError('Expected rejection');}
Future<void> main(List<String> args)async{
  final base=SecureMediaUrl.validate(Uri.parse('https://example.org/video.mp4'));
  check(SecureMediaUrl.redirect(base,'/new.mp4',0).toString()=='https://example.org/new.mp4','Relative HTTPS redirect');
  check(SecureMediaUrl.redirect(base,'https://cdn.example.org/movie.mp4',1).host=='cdn.example.org','HTTPS CDN redirects');
  reject(()=>SecureMediaUrl.redirect(base,'http://example.org/movie.mp4',0));
  reject(()=>SecureMediaUrl.redirect(base,'file:///etc/passwd',0));
  reject(()=>SecureMediaUrl.redirect(base,'https://user:password@example.org/x',0));
  reject(()=>SecureMediaUrl.redirect(base,'/loop',SecureMediaUrl.maxRedirects));
  reject(()=>SecureMediaUrl.validate(Uri.parse('https://example.org/file#fragment')));
  reject(()=>MediaIntakePolicy.validateLegacyPath('/tmp/a" -i "evil.mp4'));
  reject(()=>MediaIntakePolicy.validateLegacyPath('/tmp/a\n.mp4'));
  reject(()=>MediaIntakePolicy.validateLegacyPath('https://example.org/video.mp4'));
  check(!MediaIntakePolicy.validComponent('../export')&&!MediaIntakePolicy.validComponent('x/y'),'Unsafe generated paths rejected');
  check(MediaIntakePolicy.extensions('#EXTM3U\nhttps://example.org/segment.ts'.codeUnits)==null,'Playlist rejected');
  check(MediaIntakePolicy.extensions('ffconcat version 1.0\nfile secret.mp4'.codeUnits)==null,'Concat script rejected');
  check(MediaIntakePolicy.extensions('<html>not video</html>'.codeUnits)==null,'HTML rejected');
  final dir=await Directory.systemTemp.createTemp('wecut_security_');
  try{
    final bad=File(p.join(dir.path,'fake.mp4')),mp4=File(p.join(dir.path,'valid.mp4')),wav=File(p.join(dir.path,'audio.wav'));
    await bad.writeAsString('ffconcat version 1.0\nfile valid.mp4\n');
    await rejectAsync(()=>MediaIntakePolicy.inspect(bad));
    await mp4.writeAsBytes([0,0,0,24,...'ftypisom'.codeUnits,0,0,0,0]);
    await wav.writeAsBytes([...('RIFF'.codeUnits),0,0,0,0,...'WAVE'.codeUnits,0]);
    check(await MediaIntakePolicy.inspect(mp4,originalName:'x.mp4" malicious')=='mp4','Generated extension is derived from recognized container');
    check(await MediaIntakePolicy.inspect(wav,originalName:'fake.mp4')=='wav','Mislabeled media gets safe extension');
    final plan=ProExportPlan(video:true,format:'mp4',durationMs:1000,hasAudio:false);
    final options=plan.arguments(mp4.path,p.join(dir.path,'out.mp4'));
    check(options.contains('-protocol_whitelist')&&options.contains('-format_whitelist'),'Native export restricts input protocols and demuxers');
    print('HTTPS-only bounded redirects, path validation, container admission and native restrictions passed.');
    if(!args.contains('--smoke'))return;
    final gen=await Process.run('ffmpeg',['-v','error','-y','-f','lavfi','-i','color=red:s=160x90:r=30:d=1','-c:v','libx264',mp4.path]);
    check(gen.exitCode==0,'Fixture generated');
    final good=await Process.run('ffmpeg',['-v','error','-y',...MediaIntakePolicy.inputOptions,'-i',mp4.path,'-f','null','-']);
    check(good.exitCode==0,'Actual MP4 accepted');
    final hostile=await Process.run('ffmpeg',['-v','error','-y',...MediaIntakePolicy.inputOptions,'-i',bad.path,'-f','null','-']);
    check(hostile.exitCode!=0,'Actual FFmpeg rejects disguised concat');
    print('Native FFmpeg accepted regular media and rejected disguised playlist.');
  }finally{await dir.delete(recursive:true);}
}
