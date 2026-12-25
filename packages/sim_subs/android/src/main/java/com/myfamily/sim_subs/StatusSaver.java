package com.myfamily.sim_subs;

import android.content.ContentResolver;
import android.content.Context;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.Point;
import android.net.Uri;
import android.provider.DocumentsContract;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedList;
import java.util.List;
import java.util.Map;

/**
 * WhatsApp Status Saver ka native hissa. User Storage Access Framework se WhatsApp ka
 * ".Statuses" folder allow karta hai; yahan us folder ki photos/videos list hoti hain,
 * thumbnail milta hai aur file app ke cache me copy hoti hai (gallery me Dart/gal save karta hai).
 */
final class StatusSaver {
    static final String STATUS_DIR = ".Statuses";

    private final Context ctx;

    StatusSaver(Context ctx) {
        this.ctx = ctx;
    }

    private static final String[] COLS = {
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
    };

    private List<Map<String, Object>> children(Uri tree, String parentDocId) {
        ContentResolver cr = ctx.getContentResolver();
        Uri childUri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parentDocId);
        List<Map<String, Object>> out = new ArrayList<>();
        try (Cursor c = cr.query(childUri, COLS, null, null, null)) {
            if (c == null) return out;
            while (c.moveToNext()) {
                Map<String, Object> m = new HashMap<>();
                m.put("docId", c.getString(0));
                m.put("name", c.getString(1));
                m.put("mime", c.getString(2));
                m.put("size", c.isNull(3) ? 0L : c.getLong(3));
                m.put("modified", c.isNull(4) ? 0L : c.getLong(4));
                out.add(m);
            }
        }
        return out;
    }

    private String rootName(Uri tree, String rootDocId) {
        Uri doc = DocumentsContract.buildDocumentUriUsingTree(tree, rootDocId);
        try (Cursor c = ctx.getContentResolver().query(doc,
                new String[]{DocumentsContract.Document.COLUMN_DISPLAY_NAME}, null, null, null)) {
            if (c != null && c.moveToFirst()) return c.getString(0);
        }
        return "";
    }

    /** ".Statuses" folder ka document id (chuna hua folder khud ya uske andar, max 4 level). */
    private String findStatusDir(Uri tree) {
        String root = DocumentsContract.getTreeDocumentId(tree);
        if (STATUS_DIR.equals(rootName(tree, root))) return root;
        LinkedList<String> queue = new LinkedList<>();
        LinkedList<Integer> depth = new LinkedList<>();
        queue.add(root);
        depth.add(0);
        while (!queue.isEmpty()) {
            String id = queue.removeFirst();
            int d = depth.removeFirst();
            for (Map<String, Object> ch : children(tree, id)) {
                if (!DocumentsContract.Document.MIME_TYPE_DIR.equals(ch.get("mime"))) continue;
                if (STATUS_DIR.equals(ch.get("name"))) return (String) ch.get("docId");
                if (d < 3) {
                    queue.add((String) ch.get("docId"));
                    depth.add(d + 1);
                }
            }
        }
        return null;
    }

    /** Photos/videos, nayi pehle. Folder na mile to IOException("no_statuses"). */
    List<Map<String, Object>> list(Uri tree) throws IOException {
        String dir = findStatusDir(tree);
        if (dir == null) throw new IOException("no_statuses");
        List<Map<String, Object>> out = new ArrayList<>();
        for (Map<String, Object> ch : children(tree, dir)) {
            String mime = (String) ch.get("mime");
            if (mime == null) continue;
            boolean img = mime.startsWith("image/");
            boolean vid = mime.startsWith("video/");
            if (!img && !vid) continue;
            Map<String, Object> m = new HashMap<>();
            m.put("uri", DocumentsContract.buildDocumentUriUsingTree(tree, (String) ch.get("docId")).toString());
            m.put("name", ch.get("name"));
            m.put("mime", mime);
            m.put("video", vid);
            m.put("size", ch.get("size"));
            m.put("modified", ch.get("modified"));
            out.add(m);
        }
        java.util.Collections.sort(out, (a, b) ->
                Long.compare((Long) b.get("modified"), (Long) a.get("modified")));
        return out;
    }

    byte[] thumbnail(Uri doc) {
        try {
            Bitmap bmp = DocumentsContract.getDocumentThumbnail(
                    ctx.getContentResolver(), doc, new Point(320, 320), null);
            if (bmp == null) return null;
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            bmp.compress(Bitmap.CompressFormat.JPEG, 80, bos);
            return bos.toByteArray();
        } catch (Exception e) {
            return null;
        }
    }

    /** File ko cache me copy karke path deta hai. */
    String copyToCache(Uri doc, String name) throws IOException {
        File dir = new File(ctx.getCacheDir(), "status_saver");
        if (!dir.exists() && !dir.mkdirs()) throw new IOException("cache dir");
        String safe = name == null ? "status" : name.replaceAll("[\\\\/:*?\"<>|]", "_");
        File out = new File(dir, safe);
        try (InputStream in = ctx.getContentResolver().openInputStream(doc);
             OutputStream os = new FileOutputStream(out)) {
            if (in == null) throw new IOException("open");
            byte[] buf = new byte[64 * 1024];
            int n;
            while ((n = in.read(buf)) > 0) os.write(buf, 0, n);
        }
        return out.getAbsolutePath();
    }
}
