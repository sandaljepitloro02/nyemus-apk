mkdir -p app/src/main/java/id/nyemus/app app/src/main/assets app/src/main/res/mipmap-xxxhdpi
cat > app/build.gradle <<'SELESAI'
plugins { id 'com.android.application' version '8.7.3' }
android {
    namespace 'id.nyemus.app'
    compileSdk 34
    signingConfigs { debug { storeFile file('debug.keystore'); storePassword 'android'; keyAlias 'androiddebugkey'; keyPassword 'android' } }
    defaultConfig { applicationId 'id.nyemus.app'; minSdk 26; targetSdk 34; versionCode((System.getenv('GITHUB_RUN_NUMBER') ?: '1') as int); versionName '1.0' }
}
SELESAI
cat > settings.gradle <<'SELESAI'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = 'NyeMus'
include ':app'
SELESAI
cat > app/src/main/AndroidManifest.xml <<'SELESAI'
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <uses-permission android:name="android.permission.READ_MEDIA_AUDIO"/>
  <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>
  <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
  <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
  <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>
  <uses-permission android:name="android.permission.WAKE_LOCK"/>
  <application android:label="NyeMus" android:icon="@mipmap/ic_launcher" android:allowBackup="true"
      android:theme="@android:style/Theme.Material.NoActionBar">
    <activity android:name=".MainActivity" android:exported="true" android:launchMode="singleTask"
        android:configChanges="orientation|screenSize|screenLayout|smallestScreenSize|keyboardHidden|uiMode">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
    </activity>
    <service android:name=".PlayerService" android:exported="false" android:foregroundServiceType="mediaPlayback"/>
  </application>
</manifest>
SELESAI
cat > app/src/main/java/id/nyemus/app/MainActivity.java <<'SELESAI'
package id.nyemus.app;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.*;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.MediaStore;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.*;
import android.widget.EditText;
import org.json.JSONArray;
import org.json.JSONObject;

public class MainActivity extends Activity {
    static WebView web;
    static MutableContextWrapper wrapper;
    static boolean adaIzin;
    static final String HOST = "nyemus.local";

    // Tetap dianggap terlihat agar musik tidak dihentikan saat layar ditutup
    static class PlayerView extends WebView {
        PlayerView(Context c) { super(c); }
        @Override protected void onWindowVisibilityChanged(int v) { super.onWindowVisibilityChanged(View.VISIBLE); }
    }

    public static class Bridge {
        private final Context app;
        Bridge(Context c) { app = c; }

        @JavascriptInterface public String tracks() {
            JSONArray list = new JSONArray();
            String[] cols = {"_id", "title", "artist", "duration", "date_added"};
            try (Cursor c = app.getContentResolver().query(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, cols,
                    "is_ringtone=0 AND is_notification=0 AND is_alarm=0", null, "date_added DESC")) {
                while (c != null && c.moveToNext()) {
                    list.put(new JSONObject().put("id", "m" + c.getLong(0)).put("title", c.getString(1))
                        .put("artist", c.getString(2)).put("duration", Math.max(1, c.getLong(3) / 1000)).put("addedAt", c.getLong(4)));
                }
            } catch (Exception e) { /* izin ditolak: daftar kosong */ }
            return list.toString();
        }

        @JavascriptInterface public void state(String title, String artist, boolean playing) {
            try {
                app.startForegroundService(new Intent(app, PlayerService.class)
                    .putExtra("title", title).putExtra("artist", artist).putExtra("playing", playing));
            } catch (Exception e) { /* sistem menolak layanan latar belakang */ }
        }
    }

    static void create(final Context app) {
        wrapper = new MutableContextWrapper(app);
        web = new PlayerView(wrapper);
        web.getSettings().setJavaScriptEnabled(true);
        web.getSettings().setDomStorageEnabled(true);
        web.getSettings().setMediaPlaybackRequiresUserGesture(false);
        web.addJavascriptInterface(new Bridge(app), "Android");
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                return !HOST.equals(r.getUrl().getHost());
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest r) {
                Uri u = r.getUrl();
                if (!HOST.equals(u.getHost())) return null;
                try {
                    String p = u.getPath().substring(1);
                    if (p.startsWith("audio/")) {
                        Uri song = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, Long.parseLong(p.substring(6)));
                        return new WebResourceResponse(app.getContentResolver().getType(song), null, app.getContentResolver().openInputStream(song));
                    }
                    String type = p.endsWith(".png") ? "image/png" : p.endsWith(".html") ? "text/html" : "text/plain";
                    return new WebResourceResponse(type, "UTF-8", app.getAssets().open(p));
                } catch (Exception e) {
                    return new WebResourceResponse("text/plain", "UTF-8", 404, "Tidak ada", null, null);
                }
            }
        });
    }

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        if (web == null) create(getApplicationContext());
        if (web.getParent() != null) ((ViewGroup) web.getParent()).removeView(web);
        wrapper.setBaseContext(this);
        web.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onJsConfirm(WebView v, String url, String msg, final JsResult result) {
                new AlertDialog.Builder(MainActivity.this).setMessage(msg)
                    .setPositiveButton("Ya", (d, w) -> result.confirm())
                    .setNegativeButton("Batal", (d, w) -> result.cancel())
                    .setOnCancelListener(d -> result.cancel()).show();
                return true;
            }
            @Override public boolean onJsPrompt(WebView v, String url, String msg, String def, final JsPromptResult result) {
                final EditText input = new EditText(MainActivity.this);
                new AlertDialog.Builder(MainActivity.this).setMessage(msg).setView(input)
                    .setPositiveButton("Simpan", (d, w) -> result.confirm(input.getText().toString()))
                    .setNegativeButton("Batal", (d, w) -> result.cancel())
                    .setOnCancelListener(d -> result.cancel()).show();
                return true;
            }
        });
        setContentView(web);
        String audio = audioPermission();
        requestPermissions(Build.VERSION.SDK_INT >= 33
            ? new String[]{audio, Manifest.permission.POST_NOTIFICATIONS} : new String[]{audio}, 1);
    }

    private String audioPermission() {
        return Build.VERSION.SDK_INT >= 33 ? Manifest.permission.READ_MEDIA_AUDIO : Manifest.permission.READ_EXTERNAL_STORAGE;
    }

    @Override public void onRequestPermissionsResult(int code, String[] p, int[] r) {
        boolean izin = checkSelfPermission(audioPermission()) == PackageManager.PERMISSION_GRANTED;
        if (web.getUrl() == null || (izin && !adaIzin)) web.loadUrl("https://" + HOST + "/index.html");
        adaIzin = izin;
    }

    @Override public void onBackPressed() { moveTaskToBack(true); }

    @Override protected void onDestroy() {
        if (web.getContext() == wrapper && wrapper.getBaseContext() == this) {
            if (web.getParent() != null) ((ViewGroup) web.getParent()).removeView(web);
            web.setWebChromeClient(new WebChromeClient());
            wrapper.setBaseContext(getApplicationContext());
        }
        super.onDestroy();
    }
}
SELESAI
cat > app/src/main/java/id/nyemus/app/PlayerService.java <<'SELESAI'
package id.nyemus.app;

import android.app.*;
import android.content.Intent;
import android.media.MediaMetadata;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.IBinder;
import android.os.PowerManager;

public class PlayerService extends Service {
    private MediaSession session;
    private PowerManager.WakeLock lock;
    private boolean sedangPutar;

    @Override public IBinder onBind(Intent i) { return null; }

    @Override public void onCreate() {
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel("musik", "Pemutaran musik", NotificationManager.IMPORTANCE_LOW));
        session = new MediaSession(this, "NyeMus");
        session.setCallback(new MediaSession.Callback() {
            @Override public void onPlay() { js("btnPlay.click()"); }
            @Override public void onPause() { js("audio.pause()"); }
            @Override public void onSkipToNext() { js("playNext()"); }
            @Override public void onSkipToPrevious() { js("playPrev()"); }
        });
        session.setActive(true);
        lock = getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "nyemus:putar");
        lock.setReferenceCounted(false);
    }

    private void js(String code) {
        if (MainActivity.web != null) MainActivity.web.evaluateJavascript(code, null);
    }

    private Notification.Action action(int icon, String name, int code) {
        PendingIntent p = PendingIntent.getService(this, code,
            new Intent(this, PlayerService.class).setAction(name), PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Action.Builder(icon, name, p).build();
    }

    @Override public int onStartCommand(Intent i, int flags, int id) {
        if (i == null) { stopSelf(); return START_NOT_STICKY; }
        String a = i.getAction();
        if (a != null) {
            js(a.equals("Berikutnya") ? "playNext()" : a.equals("Sebelumnya") ? "playPrev()" : "btnPlay.click()");
            return START_NOT_STICKY;
        }
        String title = i.getStringExtra("title"), artist = i.getStringExtra("artist");
        boolean playing = i.getBooleanExtra("playing", false);
        sedangPutar = playing;
        if (playing) lock.acquire(); else lock.acquire(30000);
        session.setMetadata(new MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist).build());
        session.setPlaybackState(new PlaybackState.Builder()
            .setActions(PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE
                | PlaybackState.ACTION_SKIP_TO_NEXT | PlaybackState.ACTION_SKIP_TO_PREVIOUS)
            .setState(playing ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED,
                PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1f).build());
        PendingIntent open = PendingIntent.getActivity(this, 0,
            new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        startForeground(1, new Notification.Builder(this, "musik")
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title).setContentText(artist).setContentIntent(open)
            .addAction(action(android.R.drawable.ic_media_previous, "Sebelumnya", 1))
            .addAction(action(playing ? android.R.drawable.ic_media_pause : android.R.drawable.ic_media_play, "Putar/Jeda", 2))
            .addAction(action(android.R.drawable.ic_media_next, "Berikutnya", 3))
            .setStyle(new Notification.MediaStyle().setMediaSession(session.getSessionToken()).setShowActionsInCompactView(0, 1, 2))
            .build());
        return START_NOT_STICKY;
    }

    @Override public void onTaskRemoved(Intent root) { if (!sedangPutar) stopSelf(); }

    @Override public void onDestroy() {
        if (lock.isHeld()) lock.release();
        session.release();
    }
}
SELESAI
cp index.html app/src/main/assets/
cp debug.keystore app/
grep 'id="logo"' index.html | sed 's/.*base64,//; s/".*//' | base64 -d > app/src/main/res/mipmap-xxxhdpi/ic_launcher.png
