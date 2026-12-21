import 'dart:io';
import 'dart:typed_data';

/// Inspect only top-level ISO BMFF boxes: no scanning through video payload.
/// The hardware path must preserve the existing MP4 fast-start contract.
class Mp4Layout {
  static Future<bool> isFastStart(File file) async {
    final reader=await file.open();
    try{
      final length=await reader.length();
      var offset=0;
      // Typical files have ftyp/moov/mdat/free; bound work for corrupt files.
      var sawMoov=false;
      for(var boxes=0;boxes<1024&&offset+8<=length;boxes++){
        await reader.setPosition(offset);
        final header=await reader.read(8);
        if(header.length!=8)return false;
        final data=ByteData.sublistView(header);
        var size=data.getUint32(0);
        final type=String.fromCharCodes(header.sublist(4));
        var headerSize=8;
        if(size==1){
          final extended=await reader.read(8);
          if(extended.length!=8)return false;
          final ext=ByteData.sublistView(extended);
          // Prevent signed overflow on 64-bit file sizes.
          if(ext.getUint32(0)>0x7fffffff)return false;
          size=ext.getUint64(0);
          headerSize=16;
        }else if(size==0){size=length-offset;}
        if(size<headerSize||size>length-offset)return false;
        if(type=='moov')sawMoov=true;
        if(type=='mdat')return sawMoov;
        offset+=size;
      }
      return false;
    }finally{await reader.close();}
  }
}
