package app.railwayatlas.android;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Message;
import android.util.Base64;
import android.view.View;
import android.webkit.*;
import android.widget.FrameLayout;
import android.widget.Toast;
import androidx.webkit.WebViewAssetLoader;
import androidx.webkit.WebViewCompat;
import androidx.webkit.WebViewFeature;
import androidx.webkit.JavaScriptReplyProxy;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.ByteArrayInputStream;
import java.io.OutputStream;
import java.util.Collections;
import org.json.JSONObject;
import java.io.File;
import java.util.regex.*;
import android.provider.MediaStore;
import androidx.core.content.FileProvider;
import com.google.mlkit.vision.common.InputImage;
import com.google.mlkit.vision.text.TextRecognition;
import com.google.mlkit.vision.text.TextRecognizer;
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions;

public final class AtlasActivity extends Activity {
    private static final String ORIGIN = "https://appassets.androidplatform.net";
    private static final String START = ORIGIN + "/atlas/index.html";
    private static final int IMPORT = 1, EXPORT = 2;
    private FrameLayout frame;
    private WebView main, popup;
    private WebViewAssetLoader assets;
    private ValueCallback<Uri[]> chooser;
    private byte[] exportBytes;
    private static final int ARCHIVE_EXPORT = 5;
    private File archiveFile;
    private FileOutputStream archiveStream;
    private String archiveId, archiveName;
    private long archiveSize, archiveWritten;
    private JavaScriptReplyProxy archiveReply;
    private static final int PHOTO=3, ALBUM=4;
    private File cameraFile;
    private void ticketSource(String mode) {
        try {
            if ("photo".equals(mode)) {
                File dir=new File(getCacheDir(),"ticket-camera"); dir.mkdirs();
                cameraFile=File.createTempFile("scan-", ".jpg",dir);
                Uri uri=FileProvider.getUriForFile(this,getPackageName()+".ticketcamera",cameraFile);
                startActivityForResult(new Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT,uri)
                    .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION|Intent.FLAG_GRANT_READ_URI_PERMISSION),PHOTO);
            } else if ("album".equals(mode)) startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"),ALBUM);
        } catch(Exception e){ if(cameraFile!=null)cameraFile.delete(); cameraFile=null;notice("无法打开相机或照片。"); }
    }
    private static String field(String text,String expression) {
        Matcher m=Pattern.compile(expression).matcher(text);return m.find()?m.group(1):"";
    }
    private void recognize(Uri uri, File temporary) {
        TextRecognizer reader=TextRecognition.getClient(new ChineseTextRecognizerOptions.Builder().build());
        try {
            reader.process(InputImage.fromFilePath(this,uri)).addOnSuccessListener(result->{
                try {
                    String s=java.text.Normalizer.normalize(result.getText(),java.text.Normalizer.Form.NFKC);
                    JSONObject r=new JSONObject(),t=new JSONObject();
                    Matcher stations=Pattern.compile("([\\p{IsHan}]{1,9})站(?!售|码)").matcher(s);
                    r.put("from",stations.find()?stations.group(1):"");r.put("to",stations.find()?stations.group(1):"");
                    r.put("train",field(s,"(?<![A-Za-z0-9])([GDCZTKYSL]\\d{1,4})(?![A-Za-z0-9])"));
                    Matcher d=Pattern.compile("((?:19|20)\\d{2})\\s*[年./-]\\s*(\\d{1,2})\\s*[月./-]\\s*(\\d{1,2})").matcher(s);
                    r.put("date",d.find()?String.format(java.util.Locale.ROOT,"%s-%02d-%02d",d.group(1),Integer.parseInt(d.group(2)),Integer.parseInt(d.group(3))):"");
                    r.put("departure",field(s,"(?<!\\d)([012]?\\d:[0-5]\\d)"));
                    t.put("fare",field(s,"[¥￥]\\s*(\\d+(?:\\.\\d{1,2})?)"));
                    String coach = "(?:加[ \\t]*)?[0-9]{1,3}";
                    t.put("coach",field(s,"("+coach+")[ \\t]*车").replaceAll("[ \\t]",""));
                    String seat = field(s,coach+"[ \\t]*车(?:厢)?[ \\t]*([0-9]{1,4}(?:[ \\t]*号[ \\t]*(?:[上中下]铺?|[A-Za-z](?![A-Za-z0-9]))|[ \\t]*[A-Za-z][ \\t]*号?|[ \\t]*[上中下]铺?|[ \\t]*号)?)").replaceAll("[ \\t]","");
                    Matcher converted = Pattern.compile("([0-9]{1,3})号([A-Za-z])").matcher(seat);
                    if (converted.matches()) {
                        seat = String.format(java.util.Locale.ROOT,"%03d%s",Integer.parseInt(converted.group(1)),
                                converted.group(2).toLowerCase(java.util.Locale.ROOT));
                    }
                    t.put("seat",seat);
                    t.put("seatClass",field(s,"(硬卧代硬座|软卧代软座|动卧代二等座|软卧代二等座|卧代[一二]等座|新空调[硬软]座|商务座|特等座|一等座|二等座|硬座|软座|硬卧|软卧|无座)"));
                    String number=field(s,"(?<![A-Za-z0-9])([A-Z]\\d{6})(?![A-Za-z0-9])");
                    String serial=field(s,"(?<![0-9])((?:\\d\\s?){14}[A-Z](?:\\s?\\d){6})(?![0-9A-Z])").replaceAll("\\s","");
                    if(!number.isEmpty())t.put("printedNumber",number);
                    if(!serial.isEmpty())t.put("printedSerial",serial);
                    r.put("ticket",t);
                    if (r.optString("date").isEmpty() && r.optString("from").isEmpty() && r.optString("train").isEmpty()) {notice("没有读出纸票，请换一张清晰照片。");return;}
                    if(!isDestroyed() && main.getUrl()!=null && main.getUrl().startsWith(START))
                        main.evaluateJavascript("reviewPaperTicket("+r.toString()+")",null);
                } catch(Exception e){ notice("未能读取票面字段。"); }
            }).addOnFailureListener(e->notice("无法识别这张照片。")).addOnCompleteListener(task->{
                reader.close(); if(temporary!=null)temporary.delete();
            });
        } catch(Exception e){reader.close();if(temporary!=null)temporary.delete();notice("无法打开票面照片。");}
    }

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        assets = new WebViewAssetLoader.Builder().addPathHandler("/atlas/",
                new WebViewAssetLoader.AssetsPathHandler(this)).build();
        frame = new FrameLayout(this);
        frame.setOnApplyWindowInsetsListener((v, insets) -> {
            v.setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                    insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            return insets;
        });
        setContentView(frame);
        main = makeView();
        if (saved == null || main.restoreState(saved) == null) main.loadUrl(START);
    }

    private WebView makeView() {
        WebView view = new WebView(this);
        frame.addView(view, -1, -1);
        view.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        view.setContentDescription("铁道漫游地图");
        WebSettings s = view.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setSupportMultipleWindows(true);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        view.setWebViewClient(new WebViewClient() {
            @Override public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest req) {
                Uri uri = req.getUrl();
                if (!WebViewAssetLoader.DEFAULT_DOMAIN.equals(uri.getHost())) return null;
                WebResourceResponse resource = assets.shouldInterceptRequest(uri);
                if (resource == null || resource.getData() == null)
                    return new WebResourceResponse("text/plain","utf-8",404,"Not Found",
                            Collections.emptyMap(),new ByteArrayInputStream(new byte[0]));
                String path = uri.getPath();
                if (path != null && path.endsWith(".mjs")) resource.setMimeType("text/javascript");
                if (path != null && path.endsWith(".wasm")) resource.setMimeType("application/wasm");
                return resource;
            }
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest req) {
                Uri url = req.getUrl();
                boolean bundled = ORIGIN.equals(url.getScheme() + "://" + url.getEncodedAuthority());
                String path = url.getEncodedPath();
                if (bundled && ("/atlas/index.html".equals(path)
                        || "/atlas/station-directory/rail-offline/index.html".equals(path))) return false;
                if (bundled) return true;
                if (req.isForMainFrame() && ("https".equals(url.getScheme()) || "http".equals(url.getScheme()))) {
                    try { startActivity(new Intent(Intent.ACTION_VIEW,url)); }
                    catch (ActivityNotFoundException e) { notice("手机上没有可打开链接的浏览器。"); }
                    if (v == popup && (v.getUrl() == null || "about:blank".equals(v.getUrl()))) v.post(() -> closePopup(v));
                }
                return true;
            }
        });
        view.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> callback, FileChooserParams options) {
                if (chooser != null) chooser.onReceiveValue(null);
                chooser = callback;
                Intent pick = new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*").addCategory(Intent.CATEGORY_OPENABLE);
                try { startActivityForResult(pick,IMPORT); }
                catch (ActivityNotFoundException e) { chooser = null; callback.onReceiveValue(null); notice("无法打开系统文件选择器。"); }
                return true;
            }
            @Override public boolean onCreateWindow(WebView v, boolean dialog, boolean userGesture, Message result) {
                if (!userGesture || popup != null) return false;
                popup = makeView();
                ((WebView.WebViewTransport)result.obj).setWebView(popup);
                result.sendToTarget();
                return true;
            }
            @Override public void onCloseWindow(WebView v) { closePopup(v); }
        });
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            WebViewCompat.addWebMessageListener(view, "RailwayFileExport", Collections.singleton(ORIGIN),
                    (v, msg, origin, top, reply) -> { if (top) requestExport(msg.getData()); });
            WebViewCompat.addWebMessageListener(view,"RailwayTicketScan",Collections.singleton(ORIGIN),
                    (v,msg,origin,top,reply)->{if(top && v==main) ticketSource(msg.getData());});
            WebViewCompat.addWebMessageListener(view,"RailwayArchiveExport",Collections.singleton(ORIGIN),
                    (v,msg,origin,top,reply)->{if(top && (v==main || v==popup)) archiveMessage(msg.getData(),reply);});
        }
        return view;
    }

    private void closePopup(WebView v) {
        if (v != popup || v == null) return;
        frame.removeView(v); v.destroy(); popup = null;
    }
    private void requestExport(String message) {
        if (message == null || message.length() > 24 * 1024 * 1024 || exportBytes != null) {
            notice("请先完成当前保存，单次导出上限为 18 MB。"); return;
        }
        try {
            JSONObject args = new JSONObject(message);
            String name = args.getString("name");
            if (!name.matches("[\\p{L}\\p{N} ._-]{1,120}\\.(json|csv|png)")) throw new IllegalArgumentException();
            String type = name.endsWith(".png") ? "image/png" : name.endsWith(".csv") ? "text/csv" : "application/json";
            exportBytes = Base64.decode(args.getString("data"),Base64.DEFAULT);
            startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType(type)
                    .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_TITLE,name),EXPORT);
        } catch (Exception e) { exportBytes = null; notice("无法保存这份文件。"); }
    }
    private static void archiveResponse(JavaScriptReplyProxy reply,String id,String error) {
        if(reply==null) return;
        try { reply.postMessage(new JSONObject().put("id",id).put("error",error).toString()); }
        catch(Exception ignored) {}
    }
    private void discardArchive() {
        if(archiveStream!=null) try { archiveStream.close(); } catch(Exception ignored) {}
        if(archiveFile!=null) archiveFile.delete();
        archiveFile=null; archiveStream=null; archiveId=null; archiveReply=null;
    }
    private void archiveMessage(String message,JavaScriptReplyProxy reply) {
        String id="";
        try {
            if(message==null || message.length()>270000) throw new IllegalArgumentException();
            JSONObject args=new JSONObject(message);
            id=args.getString("id");
            if(!id.matches("[a-fA-F0-9-]{36}")) throw new IllegalArgumentException();
            String op=args.getString("op");
            if("begin".equals(op)) {
                if(archiveId!=null) { archiveResponse(reply,id,"请先完成当前保存。"); return; }
                String name=args.getString("name");
                long size=args.getLong("size");
                if(!name.matches("[\\p{L}\\p{N} ._-]{1,120}\\.zip") || size<22 || size>512L*1024*1024)
                    throw new IllegalArgumentException();
                archiveId=id; archiveReply=reply; archiveName=name; archiveSize=size; archiveWritten=0;
                archiveFile=File.createTempFile("railway-postcards-", ".zip",getCacheDir());
                archiveStream=new FileOutputStream(archiveFile);
            } else {
                if(!id.equals(archiveId) || reply!=archiveReply) { archiveResponse(reply,id,"这个导出任务已结束。"); return; }
                if("cancel".equals(op)) { discardArchive(); return; }
                if(archiveStream==null) throw new IllegalStateException();
                if("part".equals(op)) {
                    byte[] bytes=Base64.decode(args.getString("data"),Base64.DEFAULT);
                    if(args.getLong("offset")!=archiveWritten || bytes.length==0 || bytes.length>192*1024 ||
                            archiveWritten+bytes.length>archiveSize) throw new IllegalArgumentException();
                    archiveStream.write(bytes); archiveWritten+=bytes.length;
                } else if("finish".equals(op) && archiveWritten==archiveSize) {
                    archiveStream.close(); archiveStream=null;
                    startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/zip")
                        .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_TITLE,archiveName),ARCHIVE_EXPORT);
                    return;
                } else throw new IllegalArgumentException();
            }
            archiveResponse(reply,id,null);
        } catch(Exception e) {
            if(id.equals(archiveId)) discardArchive();
            archiveResponse(reply,id,"ZIP 导出失败，请检查剩余空间或减小本批数量。");
        }
    }
    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request,result,data);
        Uri uri = result == RESULT_OK && data != null ? data.getData() : null;
        if(request==ARCHIVE_EXPORT && archiveFile!=null) {
            File file=archiveFile; String id=archiveId; JavaScriptReplyProxy reply=archiveReply;
            archiveFile=null; discardArchive();
            if(uri==null) { file.delete(); archiveResponse(reply,id,"已取消保存。"); return; }
            new Thread(()->{
                String failure=null;
                try(FileInputStream input=new FileInputStream(file); OutputStream output=getContentResolver().openOutputStream(uri,"wt")) {
                    byte[] block=new byte[65536]; int n;
                    while((n=input.read(block))!=-1) output.write(block,0,n);
                } catch(Exception e) { failure="ZIP 写入失败。"; }
                finally { file.delete(); }
                String resultMessage=failure;
                runOnUiThread(()->archiveResponse(reply,id,resultMessage));
            }).start();
        }
        if(request==PHOTO && cameraFile!=null) {
            File temp=cameraFile;cameraFile=null;
            if(result==RESULT_OK)recognize(Uri.fromFile(temp),temp);else temp.delete();
        }
        if(request==ALBUM && uri!=null && "content".equals(uri.getScheme())) recognize(uri,null);
        if (request == IMPORT && chooser != null) {
            chooser.onReceiveValue(uri == null ? null : new Uri[]{uri}); chooser = null;
        }
        if (request == EXPORT) {
            byte[] bytes = exportBytes; exportBytes = null;
            if (bytes != null && uri != null) new Thread(() -> {
                try (OutputStream stream = getContentResolver().openOutputStream(uri,"wt")) { stream.write(bytes); }
                catch (Exception e) { runOnUiThread(() -> notice("文件写入失败。")); }
            }).start();
        }
    }
    private void notice(String text) { Toast.makeText(this,text,Toast.LENGTH_LONG).show(); }
    @Override public void onBackPressed() {
        if (popup != null) closePopup(popup);
        else if (main.canGoBack()) main.goBack();
        else main.evaluateJavascript("typeof closeTopMapPanel === 'function' && closeTopMapPanel()",
                result -> { if (!"true".equals(result)) finish(); });
    }
    @Override protected void onSaveInstanceState(Bundle out) { super.onSaveInstanceState(out); main.saveState(out); }
    @Override protected void onDestroy() {
        discardArchive();
        if (popup != null) closePopup(popup);
        frame.removeView(main); main.destroy(); super.onDestroy();
    }
}
