package app.railwayatlas.android;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import java.util.Map;
import javax.net.ssl.HttpsURLConnection;

// The WebView can request two public timetable operations. Only bounded
// text is returned to the local reader, never a remote document or cookie.
final class CorridorQuery {
    static final int LIMIT = 1_500_000;
    static final class Reply {
        final int status;
        final byte[] body;
        Reply(int status, byte[] body) { this.status = status; this.body = body; }
        Reply(int status) { this(status, new byte[0]); }
    }
    static final class Query {
        final URL url;
        final byte[] form;
        Query(Map<String,String> params) throws IOException {
            String root = "https://bilet.railways.kz";
            String station = params.get("station"), day = params.get("day");
            if (station == null || !station.matches("[0-9]{7}") || day == null ||
                    !day.matches("20[0-9]{2}-[0-9]{2}-[0-9]{2}")) throw new IllegalArgumentException();
            LocalDate date = LocalDate.parse(day);
            if (params.size() == 2) {
                url = new URL(root + "/sale/default/station/schedule?station_schedule_form%5Bstation%5D=" +
                        station + "&station_schedule_form%5Bdate%5D=" +
                        date.format(DateTimeFormatter.ofPattern("dd-MM-uuuu", Locale.ROOT)));
                form = null;
            } else {
                String train = params.get("train"), time = params.get("time");
                if (params.size()!=4 || train == null || !train.matches("[0-9]{3,4}[А-ЯЁ]") || time == null ||
                        !time.matches("([01][0-9]|2[0-3]):[0-5][0-9]:00")) throw new IllegalArgumentException();
                url = new URL(root + "/api/v1/ktj/train/route/html");
                form = ("trainNumber=" + URLEncoder.encode(train, "UTF-8") +
                        "&date=" + URLEncoder.encode(day + " " + time, "UTF-8") +
                        "&station=" + station).getBytes(StandardCharsets.US_ASCII);
            }
        }
    }
    static Reply fetch(Map<String,String> params) {
        HttpsURLConnection connection = null;
        try {
            Query q = new Query(params);
            connection = (HttpsURLConnection)q.url.openConnection();
            connection.setInstanceFollowRedirects(false);
            connection.setUseCaches(false);
            connection.setConnectTimeout(6000);
            connection.setReadTimeout(12000);
            connection.setRequestProperty("User-Agent", "RailwayAtlas/1.1.4 (https://github.com/WonGary/railway-atlas)");
            if (q.form != null) {
                connection.setRequestMethod("POST");
                connection.setDoOutput(true);
                connection.setRequestProperty("Content-Type","application/x-www-form-urlencoded");
                connection.setFixedLengthStreamingMode(q.form.length);
                try (OutputStream out = connection.getOutputStream()) { out.write(q.form); }
            }
            int status = connection.getResponseCode();
            if (status == 403 || status == 429) return new Reply(status);
            if (status != 200 || connection.getContentLengthLong() > LIMIT) return new Reply(502);
            final long deadline = System.nanoTime() + 12_000_000_000L;
            try (InputStream in = connection.getInputStream();
                 ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] block = new byte[16384];
                for (int n; (n = in.read(block)) >= 0;) {
                    if (out.size() + n > LIMIT || System.nanoTime() > deadline) return new Reply(502);
                    out.write(block, 0, n);
                }
                return new Reply(200, out.toByteArray());
            }
        } catch (java.time.DateTimeException | IllegalArgumentException e) {
            return new Reply(400);
        } catch (IOException e) {
            return new Reply(502);
        } finally {
            if (connection != null) connection.disconnect();
        }
    }
}
