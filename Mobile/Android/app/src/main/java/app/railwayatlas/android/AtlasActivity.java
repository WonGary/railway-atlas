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
    private boolean recognizing;
    private void ticketSource(String mode) {
        if(recognizing || cameraFile!=null) { notice("请等这张票识别完。");return; }
        try {
            if ("photo".equals(mode)) {
                File dir=new File(getCacheDir(),"ticket-camera"); dir.mkdirs();
                cameraFile=File.createTempFile("scan-", ".jpg",dir);
                startActivityForResult(new Intent(this,TicketCameraActivity.class).putExtra("file",cameraFile.getName()),PHOTO);
            } else if ("album".equals(mode)) startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"),ALBUM);
        } catch(Exception e){ if(cameraFile!=null)cameraFile.delete(); cameraFile=null;notice("无法打开相机或照片。"); }
    }
    private void recognize(Uri uri, File temporary) {
        recognizing=true;
        notice("正在本机识别票面…");
        new Thread(()->{
            try {
                JSONObject observations=PaperPhotoReader.read(getContentResolver(),uri);
                String json=JSONObject.quote(observations.toString()).replace("\u2028","\\u2028").replace("\u2029","\\u2029");
                runOnUiThread(()->{
                    if(!isDestroyed() && START.equals(Uri.parse(String.valueOf(main.getUrl())).buildUpon().fragment(null).encodedQuery(null).build().toString()))
                        main.evaluateJavascript("reviewPaperTicket(RailwayPaperScan.read(JSON.parse("+json+")))",null);
                });
            } catch(Exception e) { runOnUiThread(()->{if(!isDestroyed()) notice("无法读取照片，请重拍或换一张清晰照片。");}); }
            finally { if(temporary!=null) temporary.delete(); runOnUiThread(()->recognizing=false); }
        },"paper-photo-reader").start();
    }

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        if(saved!=null) {
            String file=saved.getString("ticket-camera-file");
            if(file!=null && file.matches("scan-[\\w-]+\\.jpg")) cameraFile=new File(new File(getCacheDir(),"ticket-camera"),file);
        }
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
                if ("/atlas/corridor-query".equals(uri.getPath())) {
                    boolean valid = "GET".equals(req.getMethod()) && !req.isForMainFrame() &&
                            "https".equals(uri.getScheme()) && uri.getPort()==-1 &&
                            uri.toString().length() <= 300 && v==main;
                    boolean requested=false;
                    for (java.util.Map.Entry<String,String> h : req.getRequestHeaders().entrySet()) {
                        if ("X-Atlas-Board".equalsIgnoreCase(h.getKey()) && "1".equals(h.getValue())) requested=true;
                        if ("Origin".equalsIgnoreCase(h.getKey()) && !ORIGIN.equals(h.getValue())) valid=false;
                    }
                    java.util.Map<String,String> fields=new java.util.HashMap<>();
                    if (valid && requested) for (String name : uri.getQueryParameterNames()) {
                        if (uri.getQueryParameters(name).size()!=1) {valid=false;break;}
                        fields.put(name,uri.getQueryParameter(name));
                    }
                    CorridorQuery.Reply reply=valid && requested ? CorridorQuery.fetch(fields) : new CorridorQuery.Reply(400);
                    return new WebResourceResponse("text/plain","utf-8",reply.status,
                            reply.status==200 ? "OK" : "Unavailable", Collections.singletonMap("Cache-Control","no-store"),
                            new ByteArrayInputStream(reply.body));
                }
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
                if (bundled) {
                    if (!req.isForMainFrame()) return true;
                    // Only the shipped pages may navigate inside the app. Never forward
                    // local queries or fragments to the external download destination.
                    if ("/atlas/guide/index.html".equals(path) || "/atlas/guide/features.html".equals(path)
                            || "/atlas/guide/points.html".equals(path) || "/atlas/release/index.html".equals(path)
                            || "/atlas/ticket/index.html".equals(path)) return false;
                    if ("/atlas/ticket/".equals(path)) {
                        v.loadUrl(ORIGIN + "/atlas/ticket/index.html");
                        return true;
                    }
                    if (!req.hasGesture() || !"/atlas/guide/railway-passport-points-1.4.1.zip".equals(path)) return true;
                    url = Uri.parse("https://wongary.github.io/railway-atlas/guide/railway-passport-points-1.4.1.zip");
                }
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
    @Override protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out); main.saveState(out);
        if(cameraFile!=null) out.putString("ticket-camera-file",cameraFile.getName());
    }
    @Override protected void onDestroy() {
        discardArchive();
        if (popup != null) closePopup(popup);
        frame.removeView(main); main.destroy(); super.onDestroy();
    }
}
