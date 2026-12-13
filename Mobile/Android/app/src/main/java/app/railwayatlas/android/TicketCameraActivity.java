package app.railwayatlas.android;

import android.Manifest;
import android.content.pm.PackageManager;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;
import androidx.activity.ComponentActivity;
import androidx.camera.core.CameraSelector;
import androidx.camera.core.ImageCapture;
import androidx.camera.core.ImageCaptureException;
import androidx.camera.core.Preview;
import androidx.camera.lifecycle.ProcessCameraProvider;
import androidx.camera.view.PreviewView;
import androidx.core.content.ContextCompat;
import java.io.File;
import java.util.concurrent.Executor;
import com.google.common.util.concurrent.ListenableFuture;

public final class TicketCameraActivity extends ComponentActivity {
    private PreviewView preview;
    private Button shutter;
    private ImageCapture capture;
    private File output;
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        String name=getIntent().getStringExtra("file");
        if (name==null || !name.matches("scan-[\\w-]+\\.jpg")) { finish(); return; }
        output=new File(new File(getCacheDir(),"ticket-camera"),name);
        FrameLayout root=new FrameLayout(this);
        preview=new PreviewView(this);
        root.addView(preview,-1,-1);
        root.addView(new View(this) {
            final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
            @Override protected void onDraw(Canvas c) {
                float width=Math.min(getWidth()*.91f,getHeight()*.62f*1.58f);
                float x=(getWidth()-width)/2, y=getHeight()*.45f-width/3.16f;
                RectF rect=new RectF(x,y,x+width,y+width/1.58f);
                paint.setStyle(Paint.Style.STROKE); paint.setColor(0xb0000000); paint.setStrokeWidth(6);
                c.drawRoundRect(rect,10,10,paint); paint.setColor(Color.WHITE); paint.setStrokeWidth(3);
                c.drawRoundRect(rect,10,10,paint);
            }
        },-1,-1);
        LinearLayout bar=new LinearLayout(this); bar.setOrientation(LinearLayout.VERTICAL);
        bar.setGravity(Gravity.CENTER); bar.setBackgroundColor(0xb0000000);
        TextView instruction=new TextView(this); instruction.setTextColor(Color.WHITE);
        instruction.setText("将票面四角对齐白框，保留下方身份行"); bar.addView(instruction);
        LinearLayout actions=new LinearLayout(this);
        Button cancel=new Button(this); cancel.setText("取消"); cancel.setOnClickListener(v->finish()); actions.addView(cancel);
        shutter=new Button(this); shutter.setEnabled(false); shutter.setText("拍摄纸票");
        shutter.setOnClickListener(v->takePhoto()); actions.addView(shutter); bar.addView(actions);
        root.addView(bar,new FrameLayout.LayoutParams(-1,-2,Gravity.BOTTOM));
        root.setOnApplyWindowInsetsListener((v,insets)->{ bar.setPadding(8,8,8,insets.getSystemWindowInsetBottom()+8);return insets; });
        setContentView(root);
        if(checkSelfPermission(Manifest.permission.CAMERA)==PackageManager.PERMISSION_GRANTED) startCamera();
        else requestPermissions(new String[]{Manifest.permission.CAMERA},1);
    }
    @Override public void onRequestPermissionsResult(int code,String[] permissions,int[] results) {
        super.onRequestPermissionsResult(code,permissions,results);
        if(code==1 && results.length>0 && results[0]==PackageManager.PERMISSION_GRANTED) startCamera();
        else { Toast.makeText(this,"可从照片导入纸票。",Toast.LENGTH_LONG).show();finish(); }
    }
    private void startCamera() {
        Executor executor=ContextCompat.getMainExecutor(this);
        ListenableFuture<ProcessCameraProvider> provider=ProcessCameraProvider.getInstance(this);
        provider.addListener(()->{
            if(isFinishing() || isDestroyed()) return;
            try {
                Preview stream=new Preview.Builder().build(); stream.setSurfaceProvider(preview.getSurfaceProvider());
                capture=new ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY).build();
                provider.get().bindToLifecycle(this,CameraSelector.DEFAULT_BACK_CAMERA,stream,capture);
                shutter.setEnabled(true);
            } catch(Exception e) { Toast.makeText(this,"无法打开后置相机，可从照片导入。",Toast.LENGTH_LONG).show();finish(); }
        },executor);
    }
    private void takePhoto() {
        shutter.setEnabled(false);
        capture.setTargetRotation(preview.getDisplay().getRotation());
        capture.takePicture(new ImageCapture.OutputFileOptions.Builder(output).build(),ContextCompat.getMainExecutor(this),
            new ImageCapture.OnImageSavedCallback() {
                public void onImageSaved(ImageCapture.OutputFileResults result) { setResult(RESULT_OK); finish(); }
                public void onError(ImageCaptureException error) {
                    Toast.makeText(TicketCameraActivity.this,"照片没有保存，请重拍。",Toast.LENGTH_LONG).show(); shutter.setEnabled(true);
                }
            });
    }
}
