import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// Original WE CUT wordmark; generated offline as an RGBA PNG, no font or
/// third-party asset dependency. Geometry is shared by both render engines.
class BrandWatermark {
  static const width = 384, height = 120;
  static const text = 'WE CUT';
  // Each glyph consists of continuous line strokes in a common design grid.
  static const _glyphs = <String, List<List<double>>>{
    'W': [[0,0,12,56,25,24,38,56,50,0]],
    'E': [[46,0,0,0,0,56,46,56],[0,28,37,28]],
    'C': [[46,0,12,0,0,12,0,44,12,56,46,56]],
    'U': [[0,0,0,44,12,56,34,56,46,44,46,0]],
    'T': [[0,0,48,0],[24,0,24,56]],
  };
  static double _distance(double x,double y,double ax,double ay,double bx,double by) {
    final dx=bx-ax,dy=by-ay;
    final t=(((x-ax)*dx+(y-ay)*dy)/(dx*dx+dy*dy)).clamp(0.0,1.0);
    return math.sqrt(math.pow(x-ax-t*dx,2)+math.pow(y-ay-t*dy,2));
  }
  static double _coverage(double distance) => (6.0-distance).clamp(0.0,1.0).toDouble();
  static Uint8List? _cached;
  static Future<Uint8List>? _inFlight;

  /// A defensive copy prevents callers from altering subsequent exports.
  static Uint8List png() => Uint8List.fromList(_cached ??= _generate());

  static Uint8List _generate() {
    final scan=BytesBuilder(copy:false);
    const positions=<int>[26,92,179,245,311];
    const letters=<String>['W','E','C','U','T'];
    for(var y=0;y<height;y++){
      scan.addByte(0);
      for(var x=0;x<width;x++){
        // Soft rounded, translucent dark plate for legibility on any footage.
        final dx=math.max((x+0.5-width/2).abs()-(width/2-24),0.0);
        final dy=math.max((y+0.5-height/2).abs()-(height/2-24),0.0);
        final bg=(24.5-math.sqrt(dx*dx+dy*dy)).clamp(0.0,1.0)*.60;
        var coverage=0.0; var accent=false;
        for(var i=0;i<letters.length;i++){
          final gx=x+0.5-positions[i],gy=y+0.5-32;
          if(gx < -7 || gx > 57 || gy < -7 || gy > 63)continue;
          for(final stroke in _glyphs[letters[i]]!){
            for(var j=0;j+3<stroke.length;j+=2){
              final c=_coverage(_distance(gx,gy,stroke[j],stroke[j+1],stroke[j+2],stroke[j+3]));
              if(c>coverage){coverage=c;accent=i<2;}
            }
          }
        }
        final fg=coverage*.92, a=fg+bg*(1-fg);
        int channel(int front,int back) => a==0?0:((front*fg+back*bg*(1-fg))/a).round();
        scan.add([channel(accent?153:255,13),channel(accent?233:255,20),
          channel(255,30),(a*255).round()]);
      }
    }
    final result=BytesBuilder(copy:false)..add([137,80,78,71,13,10,26,10]);
    Uint8List u32(int value)=>(ByteData(4)..setUint32(0,value)).buffer.asUint8List();
    void chunk(String name,List<int> payload){
      final data=<int>[...name.codeUnits,...payload];
      var crc=0xffffffff;
      for(final b in data){
        crc^=b;
        for(var i=0;i<8;i++){crc=(crc>>>1)^((crc&1)!=0?0xedb88320:0);}
      }
      result..add(u32(payload.length))..add(data)..add(u32(crc^0xffffffff));
    }
    chunk('IHDR',[...u32(width),...u32(height),8,6,0,0,0]);
    chunk('IDAT',ZLibEncoder().convert(scan.takeBytes()));
    chunk('IEND',[]);
    return result.takeBytes();
  }
  /// First rasterization runs off the UI isolate. Concurrent exports share the
  /// same computation, but each writes its own temporary watermark file.
  static Future<Uint8List> _bytes() async {
    final ready=_cached;
    if(ready!=null)return ready;
    final pending=_inFlight ??= Isolate.run(_generate);
    try {
      return _cached ??= await pending;
    } finally {
      if(identical(_inFlight,pending))_inFlight=null;
    }
  }
  static Future<void> write(File file) async {
    await file.writeAsBytes(await _bytes(),flush:true);
  }

  /// The long edge is already scaled by the caller. Use 18% of the displayed
  /// width, bounded by height for unusually wide video, and 3.5% margins.
  static String graph(String baseFilter,{bool directYuv420=false}) =>
      "[0:v:0]$baseFilter[base];[1:v:0][base]scale2ref="
      "w='max(2,trunc(min(iw*0.18,ih*0.5)/2)*2)':"
      "h='max(2,trunc(ow*120/384/2)*2)'[logo][video];"
      "[logo]setsar=1[mark];[video][mark]overlay=x=W-w-W*0.035:"
      "y=H-h-H*0.035:format=${directYuv420 ? 'yuv420' : 'auto'},format=yuv420p[branded]";
}
