import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'multitrack_timeline.dart';

/// Rasterize shaped Arabic/Latin text with Flutter, never interpolate user
/// text into a native filter command. The caller owns the temporary directory.
class TimelineTitleRenderer {
  static Future<void> write(TimelineTitle title,File output)async{
    final direction=RegExp(r'[\u0600-\u08ff]').hasMatch(title.text)?TextDirection.rtl:TextDirection.ltr;
    final painter=TextPainter(text:TextSpan(text:title.text,style:TextStyle(
      color:title.gold?const Color(0xffffd875):Colors.white,fontSize:64,fontWeight:FontWeight.w700,
      shadows:const [Shadow(color:Colors.black87,blurRadius:3,offset:Offset(1,2))])),
      textDirection:direction,textAlign:TextAlign.center,maxLines:6)..layout(maxWidth:960);
    try{
      if(painter.didExceedMaxLines)throw const FormatException('قسّم النص الطويل إلى عناوين أقصر.');
      final width=(painter.width+48).ceil(),height=(painter.height+36).ceil();
      final recorder=ui.PictureRecorder(),canvas=Canvas(recorder);
      if(title.dark)canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0,0,width.toDouble(),height.toDouble()),
        const Radius.circular(16)),Paint()..color=const Color(0xc9000000));
      painter.paint(canvas,const Offset(24,18));
      final picture=recorder.endRecording();
      try{
        final image=await picture.toImage(width,height);
        try{
          final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
          if(bytes==null)throw StateError('تعذر تجهيز العنوان.');
          await output.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes),flush:true);
        }finally{image.dispose();}
      }finally{picture.dispose();}
    }finally{painter.dispose();}
  }
}
