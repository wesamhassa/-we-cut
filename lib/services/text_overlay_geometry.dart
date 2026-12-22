/// Text PNGs are shaped offline; resizing must use the PNG's own aspect ratio,
/// not the reference video's aspect ratio. Bound both axes before overlay.
class TextOverlayGeometry {
  static String graph({required int width,required int height,required bool bottom}) {
    if(width<=0||height<=0||width>4096||height>4096) {
      throw const FormatException('Invalid text overlay canvas');
    }
    final y=bottom?"H-h-H*0.05":"(H-h)/2";
    return "[1:v][0:v]scale2ref="
        "w='max(2,trunc(min(iw*0.86,ih*0.72*$width/$height)/2)*2)':"
        "h='max(2,trunc(ow*$height/$width/2)*2)'[ovr][base];"
        "[ovr]setsar=1[mark];[base][mark]overlay=x=(W-w)/2:y=$y:"
        "format=auto,format=yuv420p";
  }
}
