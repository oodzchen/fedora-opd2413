package local.opd2413.netshare;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.net.Uri;
import android.os.Environment;
import android.os.SystemClock;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.webkit.MimeTypeMap;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.text.SimpleDateFormat;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Date;
import java.util.Deque;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

public final class FileTransferManager {
    public static final int TRANSFER_PORT = 24131;
    public static final int CHUNK_SIZE = 256 * 1024;

    private static final int CONNECT_TIMEOUT_MS = 10_000;
    private static final int IO_TIMEOUT_MS = 30_000;
    private static final int MAX_HEADER_BYTES = 1024 * 1024;
    private static final int MAX_FILES_PER_BATCH = 5000;
    private static final long PROGRESS_THROTTLE_MS = 350L;

    public static final class TransferCancelledException extends IOException {
        public TransferCancelledException(String message) {
            super(message);
        }
    }

    public interface TransferCallbacks {
        void onProgress(String relPath, int fileIndex, int fileCount, long doneBytes, long totalBytes, long speedBps);
    }

    private static final class SpeedMeter {
        private static final long WINDOW_MS = 1500L;
        private final Deque<long[]> samples = new ArrayDeque<>();

        long update(long doneBytes) {
            long now = SystemClock.elapsedRealtime();
            long done = Math.max(0L, doneBytes);
            if (samples.isEmpty()) {
                samples.addLast(new long[]{now, done});
                return 0L;
            }
            long[] last = samples.peekLast();
            if (last != null && done < last[1]) {
                samples.clear();
                samples.addLast(new long[]{now, done});
                return 0L;
            }
            samples.addLast(new long[]{now, done});
            while (samples.size() > 2) {
                long[] first = samples.removeFirst();
                long[] next = samples.peekFirst();
                if (next == null || (now - next[0]) < WINDOW_MS) {
                    samples.addFirst(first);
                    break;
                }
            }
            long[] head = samples.peekFirst();
            if (head == null) {
                return 0L;
            }
            long dt = now - head[0];
            long db = done - head[1];
            if (dt <= 5L || db <= 0L) {
                return 0L;
            }
            return (db * 1000L) / dt;
        }
    }

    public static final class TransferResult {
        public final int fileCount;
        public final long totalBytes;
        public final String summaryNames;
        public final List<Uri> savedUris;

        TransferResult(int fileCount, long totalBytes, String summaryNames, List<Uri> savedUris) {
            this.fileCount = fileCount;
            this.totalBytes = totalBytes;
            this.summaryNames = summaryNames;
            this.savedUris = savedUris;
        }
    }

    private FileTransferManager() {}

    public static String deriveTransferToken(String sessionToken) {
        if (sessionToken == null || sessionToken.isEmpty()) {
            return "";
        }
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            SecretKeySpec key = new SecretKeySpec(sessionToken.getBytes(StandardCharsets.UTF_8), "HmacSHA256");
            mac.init(key);
            byte[] digest = mac.doFinal("opd-transfer-v1".getBytes(StandardCharsets.UTF_8));
            return toHex(digest);
        } catch (Exception e) {
            return "";
        }
    }

    public static String fmtBytes(long bytes) {
        double val = Math.max(0L, bytes);
        String[] units = {"B", "KiB", "MiB", "GiB"};
        for (int i = 0; i < units.length; i++) {
            if (val < 1024.0 || i == units.length - 1) {
                if (i == 0) {
                    return String.format(Locale.US, "%d B", (long) val);
                }
                return String.format(Locale.US, "%.1f %s", val, units[i]);
            }
            val /= 1024.0;
        }
        return bytes + " B";
    }

    private static String toHex(byte[] bytes) {
        char[] hex = new char[bytes.length * 2];
        char[] digits = "0123456789abcdef".toCharArray();
        for (int i = 0; i < bytes.length; i++) {
            int v = bytes[i] & 0xFF;
            hex[i * 2] = digits[v >>> 4];
            hex[i * 2 + 1] = digits[v & 0x0F];
        }
        return new String(hex);
    }

    private static String truncateUtf8Segment(String seg, int maxBytes) {
        if (seg.getBytes(StandardCharsets.UTF_8).length <= maxBytes) {
            return seg;
        }
        StringBuilder sb = new StringBuilder();
        int used = 0;
        for (int i = 0; i < seg.length(); i++) {
            int cp = seg.codePointAt(i);
            String ch = new String(Character.toChars(cp));
            int b = ch.getBytes(StandardCharsets.UTF_8).length;
            if (used + b > maxBytes) {
                break;
            }
            sb.append(ch);
            used += b;
            if (Character.isSupplementaryCodePoint(cp)) {
                i++;
            }
        }
        return sb.toString();
    }

    /** Return [subdir, fileName, fullRelPath] safely sanitized. */
    public static String[] sanitizeRelPath(String raw) {
        String text = raw == null ? "" : raw.replace('\\', '/');
        List<String> parts = new ArrayList<>();
        for (String seg : text.split("/")) {
            StringBuilder clean = new StringBuilder();
            for (int i = 0; i < seg.length(); i++) {
                char c = seg.charAt(i);
                if (c >= 32 && c != 127) {
                    clean.append(c);
                }
            }
            String s = truncateUtf8Segment(clean.toString().trim(), 200);
            if (!s.isEmpty() && !".".equals(s) && !"..".equals(s)) {
                parts.add(s);
            }
        }
        if (parts.isEmpty()) {
            return new String[]{"", "file", "file"};
        }
        String fileName = parts.get(parts.size() - 1);
        StringBuilder sub = new StringBuilder();
        for (int i = 0; i < parts.size() - 1; i++) {
            if (sub.length() > 0) {
                sub.append('/');
            }
            sub.append(parts.get(i));
        }
        String full = sub.length() > 0 ? (sub + "/" + fileName) : fileName;
        return new String[]{sub.toString(), fileName, full};
    }

    private static Socket openBoundSocket(String localP2pIp, String gw, int port) throws IOException {
        Socket sock = new Socket();
        sock.setTcpNoDelay(true);
        if (localP2pIp != null && !localP2pIp.isEmpty()) {
            try {
                sock.bind(new InetSocketAddress(InetAddress.getByName(localP2pIp), 0));
            } catch (Exception ignored) {
            }
        }
        sock.connect(new InetSocketAddress(gw, port), CONNECT_TIMEOUT_MS);
        sock.setSoTimeout(IO_TIMEOUT_MS);
        return sock;
    }

    private static void sendJsonLine(OutputStream out, JSONObject obj) throws IOException {
        byte[] data = (obj.toString() + "\n").getBytes(StandardCharsets.UTF_8);
        out.write(data);
        out.flush();
    }

    /** Single buffered byte reader so JSON lines and exact binary streams never lose over-read bytes. */
    private static final class SocketByteReader {
        private final InputStream in;
        private final ByteArrayOutputStream lineBuf = new ByteArrayOutputStream(1024);
        private final byte[] buf = new byte[65536];
        private int pos = 0;
        private int len = 0;

        SocketByteReader(InputStream in) {
            this.in = in;
        }

        private int fill() throws IOException {
            pos = 0;
            len = in.read(buf);
            return len;
        }

        JSONObject readJsonLine() throws Exception {
            lineBuf.reset();
            while (true) {
                while (pos < len) {
                    byte b = buf[pos++];
                    if (b == '\n') {
                        return new JSONObject(lineBuf.toString(StandardCharsets.UTF_8));
                    }
                    if (b != '\r') {
                        lineBuf.write(b);
                        if (lineBuf.size() > MAX_HEADER_BYTES) {
                            throw new IOException("Header line exceeds limit");
                        }
                    }
                }
                if (fill() < 0) {
                    throw new EOFException("Unexpected EOF while reading header");
                }
            }
        }

        void copyExact(
                OutputStream out,
                long size,
                MessageDigest sha,
                TransferCallbacks cb,
                String relPath,
                int fileIdx,
                int fileCount,
                long[] doneTotalRef,
                long totalBytes,
                SpeedMeter speedMeter,
                AtomicBoolean cancelFlag
        ) throws Exception {
            long rem = size;
            long lastReportMs = 0L;
            while (rem > 0) {
                if (cancelFlag != null && cancelFlag.get()) {
                    throw new TransferCancelledException("传输已取消");
                }
                if (pos >= len) {
                    int nRead;
                    try {
                        nRead = fill();
                    } catch (IOException ioe) {
                        if (cancelFlag != null && cancelFlag.get()) {
                            throw new TransferCancelledException("传输已取消");
                        }
                        throw ioe;
                    }
                    if (nRead < 0) {
                        if (cancelFlag != null && cancelFlag.get()) {
                            throw new TransferCancelledException("传输已取消");
                        }
                        throw new EOFException("Unexpected EOF (" + rem + " bytes remaining)");
                    }
                }
                int avail = len - pos;
                int take = (int) Math.min(avail, rem);
                out.write(buf, pos, take);
                sha.update(buf, pos, take);
                pos += take;
                rem -= take;
                doneTotalRef[0] += take;
                long speedBps = speedMeter.update(doneTotalRef[0]);
                if (cb != null) {
                    long now = SystemClock.elapsedRealtime();
                    if (now - lastReportMs >= PROGRESS_THROTTLE_MS || doneTotalRef[0] == totalBytes) {
                        lastReportMs = now;
                        cb.onProgress(relPath, fileIdx, fileCount, doneTotalRef[0], totalBytes, speedBps);
                    }
                }
            }
            out.flush();
        }
    }

    private static final class UploadItem {
        final Uri uri;
        final File tempFile;
        final String name;
        final String mime;
        final long size;

        UploadItem(Uri uri, File tempFile, String name, String mime, long size) {
            this.uri = uri;
            this.tempFile = tempFile;
            this.name = name;
            this.mime = mime;
            this.size = size;
        }
    }

    private static UploadItem resolveUploadItem(Context ctx, Uri uri, int idx) throws IOException {
        ContentResolver resolver = ctx.getContentResolver();
        String mime = resolver.getType(uri);
        if (mime == null || mime.isEmpty()) {
            mime = "application/octet-stream";
        }
        String name = "";
        long size = -1L;

        try (Cursor c = resolver.query(uri, new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE}, null, null, null)) {
            if (c != null && c.moveToFirst()) {
                int nameCol = c.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                int sizeCol = c.getColumnIndex(OpenableColumns.SIZE);
                if (nameCol >= 0 && !c.isNull(nameCol)) {
                    name = c.getString(nameCol);
                }
                if (sizeCol >= 0 && !c.isNull(sizeCol)) {
                    size = c.getLong(sizeCol);
                }
            }
        } catch (Exception ignored) {
        }

        if (size < 0L) {
            try (AssetFileDescriptor afd = resolver.openAssetFileDescriptor(uri, "r")) {
                if (afd != null && afd.getLength() >= 0L) {
                    size = afd.getLength();
                }
            } catch (Exception ignored) {
            }
        }

        if (name == null || name.trim().isEmpty()) {
            String ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime);
            name = "file-" + idx + (ext != null && !ext.isEmpty() ? "." + ext : "");
        }
        String safeName = sanitizeRelPath(name)[1];

        File tempFile = null;
        if (size < 0L) {
            tempFile = File.createTempFile("opd_send_", ".tmp", ctx.getCacheDir());
            byte[] buf = new byte[65536];
            try (InputStream in = resolver.openInputStream(uri);
                 FileOutputStream fos = new FileOutputStream(tempFile)) {
                if (in == null) {
                    throw new IOException("无法读取源文件: " + safeName);
                }
                int n;
                while ((n = in.read(buf)) > 0) {
                    fos.write(buf, 0, n);
                }
                fos.flush();
            } catch (IOException e) {
                tempFile.delete();
                throw e;
            }
            size = tempFile.length();
        }

        return new UploadItem(uri, tempFile, safeName, mime, size);
    }

    public static TransferResult pushUrisToTablet(
            Context ctx,
            String localP2pIp,
            String gw,
            String transferToken,
            List<Uri> uris,
            TransferCallbacks cb,
            AtomicBoolean cancelFlag,
            AtomicReference<Socket> activeSocketRef
    ) throws Exception {
        if (uris == null || uris.isEmpty()) {
            throw new IllegalArgumentException("未选择发送文件");
        }
        if (uris.size() > MAX_FILES_PER_BATCH) {
            throw new IllegalArgumentException("单次最多发送 " + MAX_FILES_PER_BATCH + " 个文件");
        }

        ContentResolver resolver = ctx.getContentResolver();
        List<UploadItem> items = new ArrayList<>(uris.size());
        long totalBytes = 0L;
        try {
            for (int i = 0; i < uris.size(); i++) {
                if (cancelFlag != null && cancelFlag.get()) {
                    throw new TransferCancelledException("传输已取消");
                }
                UploadItem item = resolveUploadItem(ctx, uris.get(i), i + 1);
                items.add(item);
                totalBytes += item.size;
            }

            try (Socket sock = openBoundSocket(localP2pIp, gw, TRANSFER_PORT)) {
                if (activeSocketRef != null) {
                    activeSocketRef.set(sock);
                }
                try {
                    OutputStream out = sock.getOutputStream();
                    SocketByteReader reader = new SocketByteReader(sock.getInputStream());

                    JSONArray filesArr = new JSONArray();
                    for (UploadItem it : items) {
                        JSONObject f = new JSONObject();
                        f.put("rel_path", it.name);
                        f.put("size", it.size);
                        f.put("mime", it.mime);
                        filesArr.put(f);
                    }
                    JSONObject hdr = new JSONObject();
                    hdr.put("op", "push");
                    hdr.put("token", transferToken);
                    hdr.put("files", filesArr);
                    sendJsonLine(out, hdr);

                    JSONObject ack = reader.readJsonLine();
                    if (!ack.optBoolean("ok", false)) {
                        throw new IOException("平板拒绝接收: " + ack.optString("error", "unknown"));
                    }

                    byte[] buf = new byte[CHUNK_SIZE];
                    long doneBytes = 0L;
                    long lastReportMs = 0L;
                    SpeedMeter speedMeter = new SpeedMeter();
                    speedMeter.update(0L);
                    int count = items.size();

                    for (int i = 0; i < count; i++) {
                        if (cancelFlag != null && cancelFlag.get()) {
                            throw new TransferCancelledException("传输已取消");
                        }
                        UploadItem it = items.get(i);
                        if (cb != null) {
                            cb.onProgress(it.name, i + 1, count, doneBytes, totalBytes, speedMeter.update(doneBytes));
                        }
                        MessageDigest sha = MessageDigest.getInstance("SHA-256");
                        try (InputStream in = it.tempFile != null
                                ? new FileInputStream(it.tempFile)
                                : resolver.openInputStream(it.uri)) {
                            if (in == null) {
                                throw new IOException("无法打开文件流: " + it.name);
                            }
                            long rem = it.size;
                            while (rem > 0) {
                                if (cancelFlag != null && cancelFlag.get()) {
                                    throw new TransferCancelledException("传输已取消");
                                }
                                int n = in.read(buf, 0, (int) Math.min(buf.length, rem));
                                if (n < 0) {
                                    throw new EOFException("文件长度小于预期: " + it.name);
                                }
                                out.write(buf, 0, n);
                                sha.update(buf, 0, n);
                                rem -= n;
                                doneBytes += n;
                                long speedBps = speedMeter.update(doneBytes);
                                if (cb != null) {
                                    long now = SystemClock.elapsedRealtime();
                                    if (now - lastReportMs >= PROGRESS_THROTTLE_MS || doneBytes == totalBytes) {
                                        lastReportMs = now;
                                        cb.onProgress(it.name, i + 1, count, doneBytes, totalBytes, speedBps);
                                    }
                                }
                            }
                        }
                        out.flush();

                        JSONObject trailer = new JSONObject();
                        trailer.put("sha256", toHex(sha.digest()));
                        sendJsonLine(out, trailer);

                        JSONObject fileAck = reader.readJsonLine();
                        if (!fileAck.optBoolean("ok", false)) {
                            throw new IOException("平板保存失败 (" + it.name + "): " + fileAck.optString("error", "unknown"));
                        }
                    }

                    String summary = buildSummaryNames(items);
                    return new TransferResult(count, totalBytes, summary, List.of());
                } catch (Exception ex) {
                    if (cancelFlag != null && cancelFlag.get() && !(ex instanceof TransferCancelledException)) {
                        throw new TransferCancelledException("传输已取消");
                    }
                    throw ex;
                } finally {
                    if (activeSocketRef != null) {
                        activeSocketRef.compareAndSet(sock, null);
                    }
                }
            }
        } finally {
            for (UploadItem it : items) {
                if (it.tempFile != null) {
                    it.tempFile.delete();
                }
            }
        }
    }

    public static TransferResult pushTextToTablet(
            String localP2pIp,
            String gw,
            String transferToken,
            String text,
            TransferCallbacks cb,
            AtomicBoolean cancelFlag,
            AtomicReference<Socket> activeSocketRef
    ) throws Exception {
        byte[] payload = (text == null ? "" : text).getBytes(StandardCharsets.UTF_8);
        String ts = new SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(new Date());
        String fname = "shared-text-" + ts + ".txt";

        if (cancelFlag != null && cancelFlag.get()) {
            throw new TransferCancelledException("传输已取消");
        }
        try (Socket sock = openBoundSocket(localP2pIp, gw, TRANSFER_PORT)) {
            if (activeSocketRef != null) {
                activeSocketRef.set(sock);
            }
            try {
                OutputStream out = sock.getOutputStream();
                SocketByteReader reader = new SocketByteReader(sock.getInputStream());

                JSONArray filesArr = new JSONArray();
                JSONObject f = new JSONObject();
                f.put("rel_path", fname);
                f.put("size", payload.length);
                f.put("mime", "text/plain");
                filesArr.put(f);

                JSONObject hdr = new JSONObject();
                hdr.put("op", "push");
                hdr.put("token", transferToken);
                hdr.put("files", filesArr);
                sendJsonLine(out, hdr);

                JSONObject ack = reader.readJsonLine();
                if (!ack.optBoolean("ok", false)) {
                    throw new IOException("平板拒绝接收: " + ack.optString("error", "unknown"));
                }

                SpeedMeter speedMeter = new SpeedMeter();
                speedMeter.update(0L);
                if (cb != null) {
                    cb.onProgress(fname, 1, 1, 0, payload.length, 0L);
                }
                MessageDigest sha = MessageDigest.getInstance("SHA-256");
                out.write(payload);
                out.flush();
                sha.update(payload);
                long speedBps = speedMeter.update(payload.length);
                if (cb != null) {
                    cb.onProgress(fname, 1, 1, payload.length, payload.length, speedBps);
                }

                JSONObject trailer = new JSONObject();
                trailer.put("sha256", toHex(sha.digest()));
                sendJsonLine(out, trailer);

                JSONObject fileAck = reader.readJsonLine();
                if (!fileAck.optBoolean("ok", false)) {
                    throw new IOException("平板保存失败: " + fileAck.optString("error", "unknown"));
                }
                return new TransferResult(1, payload.length, fname, List.of());
            } catch (Exception ex) {
                if (cancelFlag != null && cancelFlag.get() && !(ex instanceof TransferCancelledException)) {
                    throw new TransferCancelledException("传输已取消");
                }
                throw ex;
            } finally {
                if (activeSocketRef != null) {
                    activeSocketRef.compareAndSet(sock, null);
                }
            }
        }
    }

    public static TransferResult pullOfferFromTablet(
            Context ctx,
            String localP2pIp,
            String gw,
            int port,
            String transferToken,
            String offerId,
            TransferCallbacks cb,
            AtomicBoolean cancelFlag,
            AtomicReference<Socket> activeSocketRef
    ) throws Exception {
        ContentResolver resolver = ctx.getContentResolver();
        List<Uri> savedUris = new ArrayList<>();
        List<String> savedNames = new ArrayList<>();

        if (cancelFlag != null && cancelFlag.get()) {
            throw new TransferCancelledException("传输已取消");
        }
        try (Socket sock = openBoundSocket(localP2pIp, gw, port)) {
            if (activeSocketRef != null) {
                activeSocketRef.set(sock);
            }
            try {
                OutputStream out = sock.getOutputStream();
                SocketByteReader reader = new SocketByteReader(sock.getInputStream());

                JSONObject req = new JSONObject();
                req.put("op", "pull");
                req.put("token", transferToken);
                req.put("id", offerId);
                sendJsonLine(out, req);

                JSONObject manifest = reader.readJsonLine();
                if (!manifest.optBoolean("ok", false)) {
                    throw new IOException("电脑端拒绝拉取: " + manifest.optString("error", "unknown"));
                }
                JSONArray files = manifest.getJSONArray("files");
                int count = files.length();
                if (count <= 0 || count > MAX_FILES_PER_BATCH) {
                    throw new IOException("非法文件数量: " + count);
                }

                long totalBytes = 0L;
                for (int i = 0; i < count; i++) {
                    long sz = files.getJSONObject(i).optLong("size", -1L);
                    if (sz < 0L) {
                        throw new IOException("非法文件大小");
                    }
                    totalBytes += sz;
                }

                SpeedMeter speedMeter = new SpeedMeter();
                speedMeter.update(0L);
                long[] doneRef = new long[]{0L};
                for (int i = 0; i < count; i++) {
                    if (cancelFlag != null && cancelFlag.get()) {
                        throw new TransferCancelledException("传输已取消");
                    }
                    JSONObject entry = files.getJSONObject(i);
                    String rawRel = entry.optString("rel_path", "file");
                    long size = entry.getLong("size");
                    String mime = entry.optString("mime", "");
                    String[] safe = sanitizeRelPath(rawRel);
                    String subdir = safe[0];
                    String fileName = safe[1];
                    String fullRel = safe[2];

                    if (cb != null) {
                        cb.onProgress(fullRel, i + 1, count, doneRef[0], totalBytes, speedMeter.update(doneRef[0]));
                    }

                    ContentValues cv = new ContentValues();
                    cv.put(MediaStore.Downloads.DISPLAY_NAME, fileName);
                    String relDir = Environment.DIRECTORY_DOWNLOADS + "/OPD-NetShare"
                            + (subdir.isEmpty() ? "" : "/" + subdir);
                    cv.put(MediaStore.Downloads.RELATIVE_PATH, relDir);
                    if (!mime.isEmpty()) {
                        cv.put(MediaStore.Downloads.MIME_TYPE, mime);
                    }
                    cv.put(MediaStore.Downloads.IS_PENDING, 1);

                    Uri itemUri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv);
                    if (itemUri == null) {
                        throw new IOException("无法在 Download/OPD-NetShare 创建文件: " + fileName);
                    }

                    boolean committed = false;
                    try {
                        MessageDigest sha = MessageDigest.getInstance("SHA-256");
                        try (OutputStream fileOut = resolver.openOutputStream(itemUri, "w")) {
                            if (fileOut == null) {
                                throw new IOException("无法写入目标文件: " + fileName);
                            }
                            reader.copyExact(
                                    fileOut, size, sha, cb, fullRel, i + 1, count,
                                    doneRef, totalBytes, speedMeter, cancelFlag
                            );
                        }

                        JSONObject trailer = reader.readJsonLine();
                        String expectedSha = trailer.optString("sha256", "").trim().toLowerCase(Locale.ROOT);
                        String actualSha = toHex(sha.digest()).toLowerCase(Locale.ROOT);
                        if (expectedSha.isEmpty()
                                || !MessageDigest.isEqual(
                                        expectedSha.getBytes(StandardCharsets.UTF_8),
                                        actualSha.getBytes(StandardCharsets.UTF_8))) {
                            throw new IOException("SHA-256 校验失败: " + fullRel);
                        }

                        ContentValues doneCv = new ContentValues();
                        doneCv.put(MediaStore.Downloads.IS_PENDING, 0);
                        resolver.update(itemUri, doneCv, null, null);
                        committed = true;
                        savedUris.add(itemUri);
                        savedNames.add(fileName);

                        JSONObject okAck = new JSONObject();
                        okAck.put("ok", true);
                        sendJsonLine(out, okAck);
                    } catch (Exception ex) {
                        if (!committed) {
                            try {
                                resolver.delete(itemUri, null, null);
                            } catch (Exception ignored) {
                            }
                        }
                        try {
                            JSONObject errAck = new JSONObject();
                            errAck.put("ok", false);
                            errAck.put("error", ex.getMessage() == null ? "save failed" : ex.getMessage());
                            sendJsonLine(out, errAck);
                        } catch (Exception ignored) {
                        }
                        if (cancelFlag != null && cancelFlag.get() && !(ex instanceof TransferCancelledException)) {
                            throw new TransferCancelledException("传输已取消");
                        }
                        throw ex;
                    }
                }

                String summary;
                if (savedNames.size() <= 2) {
                    summary = String.join(", ", savedNames);
                } else {
                    summary = savedNames.get(0) + ", " + savedNames.get(1) + " 等";
                }
                return new TransferResult(count, totalBytes, summary, savedUris);
            } catch (Exception ex) {
                if (cancelFlag != null && cancelFlag.get() && !(ex instanceof TransferCancelledException)) {
                    throw new TransferCancelledException("传输已取消");
                }
                throw ex;
            } finally {
                if (activeSocketRef != null) {
                    activeSocketRef.compareAndSet(sock, null);
                }
            }
        }
    }

    private static String buildSummaryNames(List<UploadItem> items) {
        if (items.size() == 1) {
            return items.get(0).name;
        }
        if (items.size() == 2) {
            return items.get(0).name + ", " + items.get(1).name;
        }
        return items.get(0).name + ", " + items.get(1).name + " 等";
    }
}
