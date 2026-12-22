import 'dart:math' as math;
import 'dart:typed_data';

/// Bounded, local template matching on 160x90, 5 fps luma frames.
/// This follows image texture, not an identity, face or semantic class.
class TrackRegion {
  const TrackRegion(this.x,this.y,this.width,this.height);
  static const frameWidth=160,frameHeight=90,fps=5,maxFrames=150;
  final int x,y,width,height;
  void validate(){
    if(width<12||width>64||height<10||height>48||x<0||y<0||x+width>frameWidth||y+height>frameHeight){
      throw const FormatException('Invalid tracking region');
    }
  }
}

class TrackPoint {
  const TrackPoint(this.ms,this.x,this.y);
  final int ms,x,y;
}

class MotionTrack {
  MotionTrack(this.region,List<TrackPoint> points,this.analyzedMs,this.lost):points=List.unmodifiable(points);
  final TrackRegion region;
  final List<TrackPoint> points;
  final int analyzedMs;
  final bool lost;
  int get endMs=>points.isEmpty?0:math.min(analyzedMs,points.last.ms+200);
  void validate(){
    region.validate();
    if(points.isEmpty||points.length>TrackRegion.maxFrames||analyzedMs<200||analyzedMs>30000){
      throw const FormatException('Invalid motion track');
    }
    for(var i=0;i<points.length;i++){
      final point=points[i];
      if(point.ms!=i*200||point.x<0||point.y<0||point.x+region.width>TrackRegion.frameWidth||
          point.y+region.height>TrackRegion.frameHeight||point.ms>=analyzedMs){
        throw const FormatException('Invalid motion point');
      }
    }
  }
}

class MotionTracker {
  static const frameBytes=TrackRegion.frameWidth*TrackRegion.frameHeight;
  static List<String> extractionArguments(String source,String output,int durationMs){
    if(source.isEmpty||output.isEmpty||output==source||durationMs<200)throw const FormatException('Invalid tracking input');
    final duration=math.min(durationMs,30000)/1000;
    return ['-y','-i',source,'-map','0:v:0','-an','-vf','fps=5,scale=160:90:flags=area,format=gray',
      '-t',duration.toStringAsFixed(3),'-frames:v','150','-threads','1','-f','rawvideo',output];
  }

  static MotionTrack analyze(Uint8List data,TrackRegion region,int durationMs){
    region.validate();
    if(data.length%frameBytes!=0||data.length<frameBytes||data.length>frameBytes*TrackRegion.maxFrames||
        durationMs<200||durationMs>30000)throw const FormatException('Invalid frame data');
    final indices=<int>[];
    for(var y=0;y<region.height;y+=2){
      for(var x=0;x<region.width;x+=2){indices.add(y*TrackRegion.frameWidth+x);}
    }
    final first=region.y*TrackRegion.frameWidth+region.x;
    final ref=indices.map((i)=>data[first+i]).toList();
    final mean=ref.reduce((a,b)=>a+b)/ref.length;
    final centered=ref.map((v)=>v-mean).toList();
    final texture=centered.fold<double>(0,(sum,v)=>sum+v.abs())/ref.length;
    if(texture<10)throw const FormatException('اختر منطقة بها تفاصيل واضحة وليست لونًا موحدًا.');
    final points=<TrackPoint>[TrackPoint(0,region.x,region.y)];
    var lastX=region.x,lastY=region.y;
    final frameCount=math.min(data.length~/frameBytes,(durationMs/200).ceil());
    const search=12;
    for(var frame=1;frame<frameCount;frame++){
      final candidates=<(double,int,int)>[];
      final offset=frame*frameBytes;
      final minX=math.max(0,lastX-search),maxX=math.min(TrackRegion.frameWidth-region.width,lastX+search);
      final minY=math.max(0,lastY-search),maxY=math.min(TrackRegion.frameHeight-region.height,lastY+search);
      for(var y=minY;y<=maxY;y++){
        for(var x=minX;x<=maxX;x++){
          final base=offset+y*TrackRegion.frameWidth+x;
          var sum=0;
          for(final i in indices){sum+=data[base+i];}
          final avg=sum/indices.length;
          var error=0.0;
          for(var i=0;i<indices.length;i++){error+=(data[base+indices[i]]-avg-centered[i]).abs();}
          candidates.add((error/indices.length,x,y));
        }
      }
      candidates.sort((a,b)=>a.$1.compareTo(b.$1));
      final best=candidates.first;
      final alternatives=candidates.where((c)=>(c.$2-best.$2).abs()+(c.$3-best.$3).abs()>=5);
      final other=alternatives.isEmpty?double.infinity:alternatives.first.$1;
      if(best.$1>math.max(12,texture*.65)||other-best.$1<1.8)break;
      lastX=best.$2;lastY=best.$3;
      points.add(TrackPoint(frame*200,lastX,lastY));
    }
    return MotionTrack(region,points,durationMs,points.length<frameCount);
  }
}
