import 'dart:io';
import 'dart:math' as math;
import 'package:path/path.dart' as p;

/// Defense in depth: admit only recognized standalone media signatures,
/// never playlists, HTML, or concat scripts. Native decoders must still
/// validate the actual streams; a signature is not proof of validity.
class MediaIntakePolicy {
  static const maxBytes=2*1024*1024*1024;
  static const maxImageBytes=32*1024*1024;
  static const demuxers='mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,mpegts,mpeg,mpegvideo,flv,asf,ogg,mp3,wav,flac,aac,amr,ac3,caf,aiff,image2,png_pipe,jpeg_pipe,gif,webp_pipe,bmp_pipe,tiff_pipe';
  static const inputOptions=['-protocol_whitelist','file','-format_whitelist',demuxers];
  static const inputOptionText='-protocol_whitelist file -format_whitelist $demuxers';
  static const _images={'png','jpg','jpeg','gif','webp','bmp','tiff','tif'};
  static bool validComponent(String s)=>RegExp(r'^[a-zA-Z0-9_-]{1,48}$').hasMatch(s);
  static void validateLegacyPath(String path){
    if(!p.isAbsolute(path)||path.isEmpty||path.contains(RegExp(r'''["'\\\x00-\x1f\x7f]''')))throw const FormatException('مسار الوسائط غير صالح؛ أعد استيراد الملف.');
  }
  static List<String>? extensions(List<int> b){
    bool at(int offset,List<int> sig)=>offset>=0&&b.length>=offset+sig.length&&List.generate(sig.length,(i)=>b[offset+i]==sig[i]).every((x)=>x);
    bool ascii(int offset,String sig)=>at(offset,sig.codeUnits);
    if(at(0,[137,80,78,71,13,10,26,10]))return ['png'];
    if(at(0,[255,216,255]))return ['jpg','jpeg'];
    if(ascii(0,'GIF87a')||ascii(0,'GIF89a'))return ['gif'];
    if(ascii(0,'RIFF')){
      if(ascii(8,'WAVE'))return ['wav'];
      if(ascii(8,'AVI '))return ['avi'];
      if(ascii(8,'WEBP'))return ['webp'];
      return null;
    }
    if(ascii(0,'BM'))return ['bmp'];
    if(at(0,[73,73,42,0])||at(0,[77,77,0,42]))return ['tiff','tif'];
    if(b.length>=12&&(ascii(4,'ftyp')||ascii(4,'moov')||ascii(4,'mdat')||ascii(4,'wide')||ascii(4,'free'))){
      return ['mp4','m4a','mov','m4v','3gp','3g2'];
    }
    if(at(0,[0x1a,0x45,0xdf,0xa3]))return ['mkv','webm','mka'];
    if(ascii(0,'OggS'))return ['ogg','oga','opus','ogv'];
    if(ascii(0,'fLaC'))return ['flac'];
    if(ascii(0,'ID3'))return ['mp3','aac'];
    if(b.length>=2&&b[0]==255&&(b[1]&0xf6)==0xf0)return ['aac'];
    if(b.length>=2&&b[0]==255&&(b[1]&0xe0)==0xe0&&(b[1]&0x06)!=0)return ['mp3'];
    if(ascii(0,'#!AMR'))return ['amr'];
    if(at(0,[0x0b,0x77]))return ['ac3'];
    if(ascii(0,'caff'))return ['caf'];
    if(ascii(0,'FORM')&&(ascii(8,'AIFF')||ascii(8,'AIFC')))return ['aiff','aif'];
    if(ascii(0,'FLV'))return ['flv'];
    if(at(0,[0x30,0x26,0xb2,0x75,0x8e,0x66,0xcf,0x11]))return ['asf','wmv','wma'];
    if(at(0,[0,0,1,0xba])||at(0,[0,0,1,0xb3]))return ['mpg','mpeg','vob'];
    if(b.length>=377&&b[0]==0x47&&b[188]==0x47&&b[376]==0x47)return ['ts','mts','m2ts'];
    if(b.length>=389&&b[4]==0x47&&b[196]==0x47&&b[388]==0x47)return ['m2ts','mts','ts'];
    return null;
  }
  static Future<String> inspect(File file,{String? originalName,String? fallbackExtension,int? maxFileBytes=maxBytes})async{
    final stat=await file.stat();
    if(stat.type!=FileSystemEntityType.file||stat.size<=0||(maxFileBytes!=null&&stat.size>maxFileBytes))throw const FormatException('حجم الملف غير صالح أو يتجاوز 2 GiB.');
    final f=await file.open();
    List<int> header;
    try{header=await f.read(math.min(512,stat.size));}finally{await f.close();}
    final allowed=extensions(header);
    if(allowed==null)throw const FormatException('الملف ليس وسائط محلية مدعومة. قوائم التشغيل وصفحات الويب غير مقبولة.');
    if(_images.contains(allowed.first)&&stat.size>maxImageBytes)throw const FormatException('حجم الصورة يتجاوز 32 MiB.');
    final ext=p.extension(originalName??file.path).toLowerCase().replaceFirst('.','');
    final fallback=(fallbackExtension??'').toLowerCase().replaceFirst('.','');
    return allowed.contains(ext)?ext:allowed.contains(fallback)?fallback:allowed.first;
  }
}

/// All redirects must remain HTTPS without embedded credentials. No implicit
/// downgrade or forwarding secrets to another host.
class SecureMediaUrl {
  static const maxRedirects=5;
  static Uri validate(Uri? uri){
    if(uri==null||uri.scheme.toLowerCase()!='https'||uri.host.isEmpty||uri.userInfo.isNotEmpty||uri.hasFragment)throw const FormatException('استخدم رابط HTTPS دون بيانات دخول أو جزء مرجعي.');
    return uri;
  }
  static Uri redirect(Uri current,String? location,int redirects){
    if(redirects>=maxRedirects||location==null||location.trim().isEmpty)throw const FormatException('عدد التحويلات غير صالح أو تجاوز الحد.');
    return validate(current.resolve(location));
  }
  static bool isRedirect(int code)=>[301,302,303,307,308].contains(code);
}
