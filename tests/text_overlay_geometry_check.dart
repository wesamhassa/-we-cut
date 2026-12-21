import 'dart:io';
import '../lib/services/text_overlay_geometry.dart';

void require(bool ok,String description){if(!ok)throw StateError(description);}
Future<void> run(List<String> args)async{
  final result=await Process.run('ffmpeg',['-v','error','-y',...args]);
  if(result.exitCode!=0)throw StateError(result.stderr);
}
Future<void> main()async{
  final dir=await Directory.systemTemp.createTemp('wecut_text_shape');
  try{
    final tile=File('${dir.path}/tile.png');
    await run(['-f','lavfi','-i','color=white:s=1080x180','-frames:v','1','-threads','1',tile.path]);
    for(final size in [[1280,720],[720,1280],[1920,240]]){
      final w=size[0],h=size[1],raw=File('${dir.path}/out.gray');
      final graph=TextOverlayGeometry.graph(width:1080,height:180,bottom:true);
      await run(['-f','lavfi','-i','color=black:s=${w}x$h','-i',tile.path,
        '-filter_complex_threads','1','-filter_complex',graph,'-frames:v','1','-pix_fmt','gray','-threads','1','-f','rawvideo',raw.path]);
      final pixels=await raw.readAsBytes();require(pixels.length==w*h,'Frame size');
      var left=w,right=0,top=h,bottom=0;
      for(var y=0;y<h;y++){for(var x=0;x<w;x++){
        if(pixels[y*w+x]<=100)continue;
        if(x<left)left=x;if(x>right)right=x;if(y<top)top=y;if(y>bottom)bottom=y;
      }}
      final bw=right-left+1,bh=bottom-top+1;
      require(bw>0&&bh>0&&(bw/bh-6).abs()<.12,'Overlay distorted in ${w}x$h');
      require(bw<=w*.86+2&&bh<=h*.72+2&&bottom<h,'Overlay outside bound');
      require((left-(w-bw)/2).abs()<3,'Overlay not centered');
    }
    print('Desktop FFmpeg text overlay aspect ratio passed for landscape, portrait, ultrawide');
  }finally{await dir.delete(recursive:true);}
}
