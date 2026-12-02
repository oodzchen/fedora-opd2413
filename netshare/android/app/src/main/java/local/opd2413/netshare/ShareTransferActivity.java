package local.opd2413.netshare;

import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

public class ShareTransferActivity extends Activity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        handleShareIntent(getIntent());
        finish();
    }

    private void handleShareIntent(Intent intent) {
        if (intent == null) {
            return;
        }
        String action = intent.getAction();
        Set<Uri> uris = new LinkedHashSet<>();

        if (Intent.ACTION_SEND.equals(action)) {
            Uri single = intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri.class);
            if (single != null) {
                uris.add(single);
            }
        } else if (Intent.ACTION_SEND_MULTIPLE.equals(action)) {
            List<Uri> multi = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri.class);
            if (multi != null) {
                for (Uri u : multi) {
                    if (u != null) {
                        uris.add(u);
                    }
                }
            }
        }

        ClipData incomingClip = intent.getClipData();
        if (incomingClip != null) {
            for (int i = 0; i < incomingClip.getItemCount(); i++) {
                Uri u = incomingClip.getItemAt(i).getUri();
                if (u != null) {
                    uris.add(u);
                }
            }
        }

        String sharedText = null;
        if (uris.isEmpty()) {
            CharSequence txt = intent.getCharSequenceExtra(Intent.EXTRA_TEXT);
            if (txt != null && txt.length() > 0) {
                sharedText = txt.toString();
            }
        }

        if (uris.isEmpty() && sharedText == null) {
            Toast.makeText(this, "未收到可发送的文件或文本", Toast.LENGTH_SHORT).show();
            return;
        }

        Intent svc = new Intent(this, NetShareService.class);
        svc.setAction(NetSharePrefs.ACTION_SEND_FILES);

        if (!uris.isEmpty()) {
            List<Uri> uriList = new ArrayList<>(uris);
            ClipData clip = ClipData.newRawUri("opd-send", uriList.get(0));
            for (int i = 1; i < uriList.size(); i++) {
                clip.addItem(new ClipData.Item(uriList.get(i)));
            }
            svc.setClipData(clip);
            svc.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            Toast.makeText(this, "正在发送 " + uriList.size() + " 个文件到平板...", Toast.LENGTH_SHORT).show();
        } else {
            svc.putExtra(NetSharePrefs.EXTRA_SHARED_TEXT, sharedText);
            Toast.makeText(this, "正在发送文本到平板...", Toast.LENGTH_SHORT).show();
        }

        try {
            startForegroundService(svc);
        } catch (Exception e) {
            Toast.makeText(this, "启动发送服务失败: " + e.getMessage(), Toast.LENGTH_LONG).show();
        }
    }
}
