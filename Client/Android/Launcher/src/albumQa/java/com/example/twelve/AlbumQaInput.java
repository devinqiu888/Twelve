package com.example.twelve;

import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.os.PersistableBundle;

// Shell-only input support for the isolated QA variant. Never part of the distributed APK.
public class AlbumQaInput extends BroadcastReceiver {
    @Override public void onReceive(Context ctx, Intent intent) {
        if (intent.getBooleanExtra("legacySession", false)) {
            try {
                var prefs = ctx.getSharedPreferences("album-connections", Context.MODE_PRIVATE);
                var store = java.security.KeyStore.getInstance("AndroidKeyStore");
                store.load(null);
                var key = store.getKey("twelve-active-session-v1", null);
                var bytes = android.util.Base64.decode(prefs.getString("active", null), android.util.Base64.NO_WRAP);
                var cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(javax.crypto.Cipher.DECRYPT_MODE, key, new javax.crypto.spec.GCMParameterSpec(128, bytes, 0, 12));
                var data = new org.json.JSONObject(new String(cipher.doFinal(bytes, 12, bytes.length - 12),
                        java.nio.charset.StandardCharsets.UTF_8));
                if (!data.has("member") || !data.optBoolean("installationProof")) throw new IllegalStateException("Missing current session metadata");
                data.remove("member");
                data.remove("installationProof");
                cipher.init(javax.crypto.Cipher.ENCRYPT_MODE, key);
                var output = new java.io.ByteArrayOutputStream();
                output.write(cipher.getIV());
                output.write(cipher.doFinal(data.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8)));
                String record = android.util.Base64.encodeToString(output.toByteArray(), android.util.Base64.NO_WRAP);
                if (!prefs.edit().putString("active", record).putString("session:" + data.getString("api"), record).commit())
                    throw new IllegalStateException("Could not write old session");
                setResultCode(1);
            } catch (Exception error) {
                setResultCode(-1);
            }
            return;
        }
        ClipboardManager clipboard = ctx.getSystemService(ClipboardManager.class);
        String value = intent.getStringExtra("value");
        if (value == null) { clipboard.clearPrimaryClip(); return; }
        ClipData clip = ClipData.newPlainText("QA", value);
        PersistableBundle flags = new PersistableBundle();
        flags.putBoolean("android.content.extra.IS_SENSITIVE", true);
        clip.getDescription().setExtras(flags);
        clipboard.setPrimaryClip(clip);
    }
}
