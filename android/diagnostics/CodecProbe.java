package com.wecut.codecprobe;

import android.app.Activity;
import android.os.Bundle;
import android.os.Build;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaFormat;
import android.opengl.EGL14;
import android.opengl.EGLExt;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.view.Surface;
import android.view.WindowManager;
import android.widget.TextView;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;

/** USB-only, disposable QA activity: no access to media or network. */
public final class CodecProbe extends Activity {
    private static final String[] TYPES={"video/avc","video/hevc"};
    private static final int[][] CASES={{1920,1080,8000000},{3840,2160,24000000},
        {3840,2160,16000000},{3840,2160,12000000}};
    private TextView status;
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        status=new TextView(this);
        status.setText("WE CUT: local codec diagnostics. Keep USB connected.");
        status.setPadding(24,24,24,24);setContentView(status);
        new Thread(this::runProbe,"wecut-codec-probe").start();
    }
    private static void check(boolean ok,String stage) {
        if(!ok) throw new IllegalStateException(stage);
    }
    private static String safeError(Throwable e) {
        if(e instanceof MediaCodec.CodecException)
            return ((MediaCodec.CodecException)e).getDiagnosticInfo();
        return e.getClass().getSimpleName();
    }
    private void runProbe() {
        JSONObject report=new JSONObject();
        try {
            report.put("schema",1).put("model",Build.MODEL).put("sdk",Build.VERSION.SDK_INT)
                .put("note","Synthetic 12-frame hardware tests; not Media3, not a five-minute quality or speed benchmark.");
            JSONArray rows=new JSONArray();
            Set<String> seen=new HashSet<>();
            for(MediaCodecInfo info:new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
                if(!info.isEncoder()||!info.isHardwareAccelerated()) continue;
                for(String mime:TYPES) {
                    boolean match=false;
                    for(String t:info.getSupportedTypes()) if(t.equalsIgnoreCase(mime))match=true;
                    if(!match||!seen.add(info.getName()+"|"+mime))continue;
                    for(int[] c:CASES) {
                        JSONObject row=new JSONObject();
                        row.put("codec",info.getName()).put("canonical_codec",info.getCanonicalName()).put("alias",info.isAlias()).put("mime",mime).put("width",c[0])
                            .put("height",c[1]).put("bitrate",c[2]).put("fps",30);
                        try {
                            MediaCodecInfo.CodecCapabilities cap=info.getCapabilitiesForType(mime);
                            MediaCodecInfo.VideoCapabilities v=cap.getVideoCapabilities();
                            row.put("width_range",v.getSupportedWidths().toString())
                                .put("height_range",v.getSupportedHeights().toString())
                                .put("bitrate_min",v.getBitrateRange().getLower())
                                .put("bitrate_max",v.getBitrateRange().getUpper());
                            boolean size=v.isSizeSupported(c[0],c[1]);
                            boolean rate=size&&v.areSizeAndRateSupported(c[0],c[1],30.0);
                            boolean bitrate=v.getBitrateRange().contains(c[2]);
                            boolean surface=false;
                            for(int color:cap.colorFormats)if(color==MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)surface=true;
                            row.put("size_supported",size).put("size_rate_supported",rate)
                                .put("bitrate_supported",bitrate).put("surface_supported",surface)
                                .put("eligible_like_wecut",size&&rate&&bitrate);
                            if(size&&rate&&bitrate&&surface) {
                                runOnUiThread(()->status.setText("Testing "+info.getName()+" "+c[0]+"x"+c[1]));
                                sample(info.getName(),mime,c,row);
                            } else row.put("trial","not_attempted");
                        } catch(Exception e) {row.put("trial","capability_error").put("error",safeError(e));}
                        rows.put(row);
                    }
                }
            }
            report.put("rows",rows).put("status","completed");
            writeReport(report);
            runOnUiThread(()->status.setText("Codec diagnostics complete. Report ready."));
        } catch(Exception e) {
            try {report.put("status","error").put("error",safeError(e));writeReport(report);}catch(Exception ignored){}
            runOnUiThread(()->status.setText("Codec diagnostics failed."));
        }
    }
    private void writeReport(JSONObject object)throws Exception {
        File temporary=new File(getFilesDir(),"codec-report.tmp");
        File finalReport=new File(getFilesDir(),"codec-report.json");
        try(FileOutputStream stream=new FileOutputStream(temporary)){
            stream.write(object.toString(2).getBytes(StandardCharsets.UTF_8));stream.getFD().sync();
        }
        check(temporary.renameTo(finalReport),"report_rename");
    }
    private static int drain(MediaCodec codec,MediaCodec.BufferInfo buffer,boolean[] eos,long waitUs) {
        int count=0;
        for(int i=0;i<100;i++){
            int n=codec.dequeueOutputBuffer(buffer,i==0?waitUs:0);
            if(n==MediaCodec.INFO_TRY_AGAIN_LATER)break;
            if(n==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED)continue;
            if(n>=0){
                if(buffer.size>0&&(buffer.flags&MediaCodec.BUFFER_FLAG_CODEC_CONFIG)==0)count++;
                if((buffer.flags&MediaCodec.BUFFER_FLAG_END_OF_STREAM)!=0)eos[0]=true;
                codec.releaseOutputBuffer(n,false);
                if(eos[0])break;
            }
        }
        return count;
    }
    private static void sample(String name,String mime,int[] c,JSONObject row)throws Exception {
        MediaCodec codec=null;Surface input=null;
        EGLDisplay display=EGL14.EGL_NO_DISPLAY;EGLContext context=EGL14.EGL_NO_CONTEXT;
        EGLSurface surface=EGL14.EGL_NO_SURFACE;boolean started=false;
        String stage="create";long start=System.nanoTime();
        try {
            codec=MediaCodec.createByCodecName(name);
            stage="configure";
            MediaFormat fmt=MediaFormat.createVideoFormat(mime,c[0],c[1]);
            fmt.setInteger(MediaFormat.KEY_COLOR_FORMAT,MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
            fmt.setInteger(MediaFormat.KEY_BIT_RATE,c[2]);fmt.setInteger(MediaFormat.KEY_FRAME_RATE,30);
            fmt.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL,1);
            codec.configure(fmt,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE);
            stage="input_surface";input=codec.createInputSurface();
            stage="start";codec.start();started=true;
            stage="egl";
            display=EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
            check(display!=EGL14.EGL_NO_DISPLAY,"egl_display");
            check(EGL14.eglInitialize(display,new int[1],0,new int[1],0),"egl_initialize");
            int[] attributes={EGL14.EGL_RED_SIZE,8,EGL14.EGL_GREEN_SIZE,8,EGL14.EGL_BLUE_SIZE,8,
                EGL14.EGL_RENDERABLE_TYPE,EGL14.EGL_OPENGL_ES2_BIT,EGL14.EGL_SURFACE_TYPE,EGL14.EGL_WINDOW_BIT,
                0x3142,1,EGL14.EGL_NONE}; // EGL_RECORDABLE_ANDROID
            EGLConfig[] config=new EGLConfig[1];int[] found=new int[1];
            check(EGL14.eglChooseConfig(display,attributes,0,config,0,1,found,0)&&found[0]>0,"egl_config");
            context=EGL14.eglCreateContext(display,config[0],EGL14.EGL_NO_CONTEXT,
                new int[]{EGL14.EGL_CONTEXT_CLIENT_VERSION,2,EGL14.EGL_NONE},0);
            check(context!=EGL14.EGL_NO_CONTEXT,"egl_context");
            surface=EGL14.eglCreateWindowSurface(display,config[0],input,new int[]{EGL14.EGL_NONE},0);
            check(surface!=EGL14.EGL_NO_SURFACE,"egl_surface");
            check(EGL14.eglMakeCurrent(display,surface,surface,context),"egl_current");
            stage="encode";GLES20.glViewport(0,0,c[0],c[1]);
            MediaCodec.BufferInfo buffer=new MediaCodec.BufferInfo();boolean[] eos={false};int frames=0;
            for(int i=0;i<12;i++){
                frames+=drain(codec,buffer,eos,0);
                GLES20.glClearColor(i/12f,0.25f,0.75f,1f);
                GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
                check(EGLExt.eglPresentationTimeANDROID(display,surface,i*1000000000L/30),"presentation");
                check(EGL14.eglSwapBuffers(display,surface),"swap");
            }
            stage="drain";codec.signalEndOfInputStream();
            long deadline=System.nanoTime()+10_000_000_000L;
            while(!eos[0]&&System.nanoTime()<deadline) frames+=drain(codec,buffer,eos,100000);
            row.put("frames",frames).put("eos",eos[0]);
            row.put("trial",frames==12&&eos[0]?"encoded":"incomplete");
        }catch(Exception e){row.put("trial","failed").put("failure_stage",stage).put("error",safeError(e));}
        finally{
            row.put("elapsed_ms",(System.nanoTime()-start)/1000000);
            if(display!=EGL14.EGL_NO_DISPLAY){
                try{EGL14.eglMakeCurrent(display,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_CONTEXT);
                    if(surface!=EGL14.EGL_NO_SURFACE)EGL14.eglDestroySurface(display,surface);
                    if(context!=EGL14.EGL_NO_CONTEXT)EGL14.eglDestroyContext(display,context);
                    EGL14.eglTerminate(display);}catch(Exception ignored){}
            }
            if(codec!=null){if(started)try{codec.stop();}catch(Exception ignored){}try{codec.release();}catch(Exception ignored){}}
            if(input!=null)try{input.release();}catch(Exception ignored){}
        }
    }
}
