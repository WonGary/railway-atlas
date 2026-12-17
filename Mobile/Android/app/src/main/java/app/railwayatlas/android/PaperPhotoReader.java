package app.railwayatlas.android;

import android.content.ContentResolver;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Matrix;
import android.graphics.Rect;
import android.media.ExifInterface;
import android.net.Uri;
import com.google.android.gms.tasks.Tasks;
import com.google.mlkit.vision.barcode.BarcodeScanner;
import com.google.mlkit.vision.barcode.BarcodeScannerOptions;
import com.google.mlkit.vision.barcode.BarcodeScanning;
import com.google.mlkit.vision.barcode.common.Barcode;
import com.google.mlkit.vision.common.InputImage;
import com.google.mlkit.vision.text.Text;
import com.google.mlkit.vision.text.TextRecognition;
import com.google.mlkit.vision.text.TextRecognizer;
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions;
import java.io.IOException;
import java.io.InputStream;
import java.util.List;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONObject;

/** Runs on a worker thread. Returns positioned observations to the shared local parser. */
final class PaperPhotoReader {
    private static final Pattern DATE=Pattern.compile("(?:19|20)[0-9]{2}.*[月日].*[:：]");
    private static Bitmap upright(ContentResolver resolver,Uri uri) throws Exception {
        int orientation=1;
        try(InputStream in=resolver.openInputStream(uri)) {
            if(in!=null) orientation=new ExifInterface(in).getAttributeInt(ExifInterface.TAG_ORIENTATION,1);
        } catch(IOException ignored) { }
        BitmapFactory.Options opts=new BitmapFactory.Options(); opts.inJustDecodeBounds=true;
        try(InputStream in=resolver.openInputStream(uri)) { BitmapFactory.decodeStream(in,null,opts); }
        if(opts.outWidth<=0 || opts.outHeight<=0) throw new IOException("image");
        opts.inSampleSize=1;
        while(Math.max(opts.outWidth,opts.outHeight)/opts.inSampleSize>3400) opts.inSampleSize*=2;
        opts.inJustDecodeBounds=false;
        Bitmap image;
        try(InputStream in=resolver.openInputStream(uri)) { image=BitmapFactory.decodeStream(in,null,opts); }
        if(image==null) throw new IOException("image");
        Matrix m=new Matrix();
        if(orientation==3 || orientation==4) m.setRotate(180);
        if(orientation==5 || orientation==6) m.setRotate(90);
        if(orientation==7 || orientation==8) m.setRotate(-90);
        if(orientation==2 || orientation==4 || orientation==5 || orientation==7) m.postScale(-1,1);
        if(m.isIdentity()) return image;
        Bitmap result=Bitmap.createBitmap(image,0,0,image.getWidth(),image.getHeight(),m,true);
        if(result!=image) image.recycle();
        return result;
    }
    private static void observe(TextRecognizer reader,Bitmap image,Rect area,String region,JSONArray lines) throws Exception {
        Bitmap part=Bitmap.createBitmap(image,area.left,area.top,area.width(),area.height());
        try {
            Text text=Tasks.await(reader.process(InputImage.fromBitmap(part,0)));
            double w=image.getWidth(),h=image.getHeight();
            for(Text.TextBlock block:text.getTextBlocks()) for(Text.Line line:block.getLines()) {
                Rect box=line.getBoundingBox();
                if(box==null || lines.length()>=600) continue;
                JSONObject value=new JSONObject().put("text",line.getText()).put("x",(box.left+area.left)/w)
                    .put("y",(box.top+area.top)/h).put("w",box.width()/w).put("h",box.height()/h);
                if(region!=null) value.put("region",region);
                lines.put(value);
            }
        } finally { if(part!=image) part.recycle(); }
    }
    private static Rect area(Bitmap image,JSONObject date,double x,double y,double w,double h) throws Exception {
        double scale=date.getDouble("w")*image.getWidth(),left=date.getDouble("x")*image.getWidth()+x*scale,
            top=date.getDouble("y")*image.getHeight()+y*scale;
        Rect r=new Rect((int)Math.floor(left),(int)Math.floor(top),(int)Math.ceil(left+w*scale),(int)Math.ceil(top+h*scale));
        return r.intersect(0,0,image.getWidth(),image.getHeight()) ? r : new Rect();
    }
    private static JSONObject qr(BarcodeScanner scanner,Bitmap bitmap) throws Exception {
        List<Barcode> codes=Tasks.await(scanner.process(InputImage.fromBitmap(bitmap,0)));
        JSONObject result=new JSONObject().put("kind","none");
        if (codes.size() > 1) return result.put("kind","multiple");
        for(Barcode code:codes) {
            String text=code.getRawValue();
            if(text==null) { result.put("kind","detected"); continue; }
            if(text.matches("[0-9]+")) {
                if(text.length()==144) result.put("numberPrefix",text.substring(0,8));
                return result.put("kind","digits").put("length",text.length());
            }
            if(text.length()<=4096 && (text.startsWith("铁路图鉴 · 收藏样张\n") || text.startsWith("铁路纪念票\n")))
                return result.put("kind","keepsake").put("ticketText",text);
            result.put("kind","opaque");
        }
        return result;
    }
    static JSONObject read(ContentResolver resolver,Uri uri) throws Exception {
        Bitmap image=upright(resolver,uri);
        TextRecognizer reader=TextRecognition.getClient(new ChineseTextRecognizerOptions.Builder().build());
        BarcodeScanner scanner=BarcodeScanning.getClient(new BarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build());
        try {
            JSONArray lines=new JSONArray();
            JSONObject result=new JSONObject().put("lines",lines);
            JSONObject code=new JSONObject().put("kind","none");
            try {
                code=qr(scanner,image);
                if(code.optString("kind").equals("none")) {
                    int w=image.getWidth(),h=image.getHeight();
                    Bitmap corner=Bitmap.createBitmap(image,w/2,h/3,w-w/2,h-h/3);
                    try { code=qr(scanner,corner); } finally { corner.recycle(); }
                }
            } catch(Exception ignored) { }
            result.put("qr",code);
            try { observe(reader,image,new Rect(0,0,image.getWidth(),image.getHeight()),null,lines); }
            catch(Exception e) {
                if(!code.optString("kind").equals("none")) return result;
                throw e;
            }
            JSONObject anchor=null;
            for(int i=0;i<lines.length();i++) {
                JSONObject l=lines.getJSONObject(i);
                if(DATE.matcher(l.getString("text")).find() && l.getDouble("w")>.12 && l.getDouble("w")<.7) { anchor=l;break; }
            }
            if(anchor==null) return result;
            String[] names={"header","service","date","place","fare","marks","identity"};
            double[][] boxes={{-.04,-.44,.77,.30},{.64,-.30,.56,.24},{-.03,-.03,1.08,.15},{1.06,-.045,.90,.18},
                {-.03,.086,.57,.18},{.62,.065,.49,.21},{-.04,.33,1.46,.25}};
            for(int i=0;i<names.length;i++) {
                double[] b=boxes[i];Rect part=area(image,anchor,b[0],b[1],b[2],b[3]);
                if(!part.isEmpty()) try { observe(reader,image,part,names[i],lines); } catch(Exception ignored) { }
            }
            Rect r=area(image,anchor,.58,.075,.56,.176);
            if(!r.isEmpty()) {
                Bitmap part=Bitmap.createBitmap(image,r.left,r.top,r.width(),r.height());
                Bitmap thumbnail=Bitmap.createScaledBitmap(part,160,50,true);
                int[] pixels=new int[8000]; thumbnail.getPixels(pixels,0,160,0,0,160,50);
                JSONArray gray=new JSONArray();
                for(int v:pixels) gray.put(((v>>16&255)*77+(v>>8&255)*150+(v&255)*29)>>8);
                result.put("markPixels",gray);
                if(thumbnail!=part) thumbnail.recycle();
                if(part!=image) part.recycle();
            }
            return result;
        } finally { scanner.close();reader.close();image.recycle(); }
    }
}
