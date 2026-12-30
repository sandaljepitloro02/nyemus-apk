# NyeMus versi 9
mkdir -p app/src/main/java/id/nyemus/app app/src/main/assets app/src/main/res/mipmap-xxxhdpi
cat > app/build.gradle <<'SELESAI'
plugins { id 'com.android.application' version '8.7.3' }
android {
    namespace 'id.nyemus.app'
    compileSdk 34
    signingConfigs { debug { storeFile file('debug.keystore'); storePassword 'android'; keyAlias 'androiddebugkey'; keyPassword 'android' } }
    defaultConfig { applicationId 'id.nyemus.app'; minSdk 26; targetSdk 34; versionCode((System.getenv('GITHUB_RUN_NUMBER') ?: '1') as int); versionName '9' }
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
    <activity android:name=".MainActivity" android:exported="true" android:excludeFromRecents="true" android:launchMode="singleTask"
        android:configChanges="orientation|screenSize|screenLayout|smallestScreenSize|keyboardHidden|uiMode">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
    </activity>
    <service android:name=".PlayerService" android:process=":pemutar" android:exported="false" android:foregroundServiceType="mediaPlayback"/>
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

        private boolean shuffle, repeat, repeatTercatat;

        private void send(Intent i) {
            try { app.startForegroundService(i.setClass(app, PlayerService.class)
                .putExtra("shuffle", shuffle).putExtra("repeat", repeat)); }
            catch (Exception e) { /* sistem menolak layanan */ }
        }
        @SuppressWarnings("deprecation")
        private boolean running() {
            for (android.app.ActivityManager.RunningServiceInfo r :
                    app.getSystemService(android.app.ActivityManager.class).getRunningServices(50))
                if (PlayerService.class.getName().equals(r.service.getClassName())) return true;
            return false;
        }
        @JavascriptInterface public void play(String queue, int index) {
            send(new Intent("play").putExtra("queue", queue).putExtra("index", index));
        }
        @JavascriptInterface public void command(String name) { send(new Intent(name)); }
        @JavascriptInterface public void seek(float part) {
            if (running()) send(new Intent("seek").putExtra("part", part));
        }
        @JavascriptInterface public void options(boolean s, boolean r) {
            shuffle = s;
            repeat = r;
            if (running()) send(new Intent("options"));
        }
        @JavascriptInterface public String status() {
            try (java.io.FileInputStream in = new java.io.FileInputStream(new java.io.File(app.getFilesDir(), "status.json"))) {
                byte[] b = new byte[4096];
                int n = in.read(b);
                JSONObject o = new JSONObject(new String(b, 0, n, "UTF-8"));
                if (!running()) o.put("playing", false);
                // Ikuti perubahan dari tombol notifikasi
                else if (o.optBoolean("repeat") != repeatTercatat) repeat = repeatTercatat = o.optBoolean("repeat");
                return o.toString();
            } catch (Exception e) {
                return "{\"id\":null,\"playing\":false,\"pos\":0,\"dur\":0}";
            }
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
import android.content.*;
import android.media.*;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.net.Uri;
import android.os.*;
import android.provider.MediaStore;
import org.json.JSONArray;
import org.json.JSONObject;

public class PlayerService extends Service {
    static volatile String id;
    static volatile boolean playing, shuffle, repeat;
    static volatile int pos, dur;

    private JSONArray queue = new JSONArray();
    private int index, errors, resumeAt, ticks;
    private boolean ready, wantPlay, resumeOnFocus;
    private MediaPlayer player;
    private MediaSession session;
    private AudioManager am;
    private AudioFocusRequest focus;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (ready) pos = player.getCurrentPosition();
            tulis();
            if (playing && ++ticks % 6 == 0) save();
            handler.postDelayed(this, 500);
        }
    };
    private final BroadcastReceiver noisy = new BroadcastReceiver() {
        @Override public void onReceive(Context c, Intent i) { pause(); }
    };

    @Override public IBinder onBind(Intent i) { return null; }

    @Override public void onCreate() {
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel("musik", "Pemutaran musik", NotificationManager.IMPORTANCE_LOW));
        am = getSystemService(AudioManager.class);
        AudioAttributes attr = new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build();
        focus = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN).setAudioAttributes(attr)
            .setOnAudioFocusChangeListener(change -> {
                if (change == AudioManager.AUDIOFOCUS_GAIN) {
                    if (resumeOnFocus) resume();
                } else if (change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                    boolean was = wantPlay;
                    pause();
                    resumeOnFocus = was;
                } else if (change == AudioManager.AUDIOFOCUS_LOSS) pause();
            }, handler).build();
        player = new MediaPlayer();
        player.setAudioAttributes(attr);
        player.setWakeMode(getApplicationContext(), PowerManager.PARTIAL_WAKE_LOCK);
        player.setOnPreparedListener(p -> {
            ready = true;
            errors = 0;
            dur = p.getDuration();
            if (resumeAt > 0) { p.seekTo(resumeAt); pos = resumeAt; resumeAt = 0; }
            if (wantPlay) p.start();
            show();
        });
        player.setOnCompletionListener(p -> {
            if (repeat) { p.seekTo(0); p.start(); } else skip(1);
        });
        player.setOnErrorListener((p, what, extra) -> {
            ready = false;
            if (++errors < queue.length()) skip(1); else pause();
            return true;
        });
        session = new MediaSession(this, "NyeMus");
        session.setCallback(new MediaSession.Callback() {
            @Override public void onPlay() { resume(); }
            @Override public void onPause() { pause(); }
            @Override public void onSkipToNext() { skip(1); }
            @Override public void onSkipToPrevious() { skip(-1); }
            @Override public void onSeekTo(long ms) { seek((int) ms); }
            @Override public void onCustomAction(String name, android.os.Bundle extras) {
                if (name.equals("ulang")) ulang();
            }
        });
        session.setActive(true);
        registerReceiver(noisy, new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY));
        handler.post(tick);
    }

    @Override public int onStartCommand(Intent i, int flags, int startId) {
        show();
        String a = i == null ? null : i.getAction();
        if (a == null) { stopSelf(); return START_NOT_STICKY; }
        if (i.hasExtra("shuffle")) {
            shuffle = i.getBooleanExtra("shuffle", false);
            repeat = i.getBooleanExtra("repeat", false);
        }
        if (a.equals("options")) {
            if (queue.length() == 0) stopSelf();
            else show(); // gambar ulang notifikasi dengan status ulangi yang baru
            return START_NOT_STICKY;
        }
        if (a.equals("play")) {
            try { queue = new JSONArray(i.getStringExtra("queue")); } catch (Exception e) { queue = new JSONArray(); }
            index = i.getIntExtra("index", 0);
            errors = 0;
            load();
        } else if (queue.length() == 0) {
            SharedPreferences sp = getSharedPreferences("nyemus", MODE_PRIVATE);
            try { queue = new JSONArray(sp.getString("queue", "[]")); } catch (Exception e) { queue = new JSONArray(); }
            index = sp.getInt("index", 0);
            resumeAt = sp.getInt("pos", 0);
            if (queue.length() == 0) stopSelf();
            else if (a.equals("next")) skip(1);
            else if (a.equals("prev")) skip(-1);
            else load();
        }
        else if (a.equals("ulang")) ulang();
        else if (a.equals("toggle")) { if (wantPlay) pause(); else resume(); }
        else if (a.equals("next")) skip(1);
        else if (a.equals("prev")) skip(-1);
        else if (a.equals("seek")) seek((int) (dur * i.getFloatExtra("part", 0)));
        return START_NOT_STICKY;
    }

    private JSONObject song() {
        JSONObject s = queue.optJSONObject(index);
        return s == null ? new JSONObject() : s;
    }

    private void load() {
        if (queue.length() == 0) return;
        ready = false;
        pos = resumeAt;
        dur = 0;
        id = song().optString("id");
        wantPlay = am.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
        playing = wantPlay;
        try {
            player.reset();
            Uri u = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, Long.parseLong(id.substring(1)));
            player.setDataSource(this, u);
            player.prepareAsync();
        } catch (Exception e) {
            if (++errors < queue.length()) handler.post(() -> skip(1)); else pause();
        }
        show();
    }

    private void skip(int step) {
        int n = queue.length();
        if (n == 0) return;
        resumeAt = 0;
        if (shuffle && step > 0 && n > 1) index = (index + 1 + (int) (Math.random() * (n - 1))) % n;
        else index = (index + step + n) % n;
        load();
    }

    private void resume() {
        resumeOnFocus = false;
        if (am.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return;
        wantPlay = playing = true;
        if (ready) player.start();
        show();
    }

    private void pause() {
        resumeOnFocus = false;
        wantPlay = playing = false;
        if (ready && player.isPlaying()) player.pause();
        show();
    }

    private void ulang() {
        repeat = !repeat;
        show();
    }

    private void seek(int ms) {
        if (!ready) return;
        player.seekTo(ms);
        pos = ms;
        show();
    }

    private Notification.Action action(int icon, String label, String command) {
        PendingIntent p = PendingIntent.getForegroundService(this, command.hashCode(),
            new Intent(this, PlayerService.class).setAction(command), PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Action.Builder(icon, label, p).build();
    }

    private void tulis() {
        if (queue.length() == 0) return;
        try {
            java.io.File t = new java.io.File(getFilesDir(), "status.tmp");
            try (java.io.FileOutputStream o = new java.io.FileOutputStream(t)) {
                o.write(new JSONObject().put("id", id).put("playing", playing).put("pos", pos).put("dur", dur).put("repeat", repeat).toString().getBytes("UTF-8"));
            }
            t.renameTo(new java.io.File(getFilesDir(), "status.json"));
        } catch (Exception e) { /* status dicoba lagi pada detak berikutnya */ }
    }

    private void save() {
        if (queue.length() == 0) return;
        tulis();
        getSharedPreferences("nyemus", MODE_PRIVATE).edit().putString("queue", queue.toString())
            .putInt("index", index).putInt("pos", pos).putInt("dur", dur > 0 ? dur : getSharedPreferences("nyemus", MODE_PRIVATE).getInt("dur", 0)).apply();
    }

    private void show() {
        save();
        String title = song().optString("title", "NyeMus"), artist = song().optString("artist", "");
        session.setMetadata(new MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, dur).build());
        session.setPlaybackState(new PlaybackState.Builder()
            .setActions(PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE
                | PlaybackState.ACTION_SKIP_TO_NEXT | PlaybackState.ACTION_SKIP_TO_PREVIOUS | PlaybackState.ACTION_SEEK_TO)
            .addCustomAction("ulang", repeat ? "Ulangi aktif" : "Ulangi",
                repeat ? R.drawable.ic_ulang_aktif : R.drawable.ic_ulang)
            .setState(playing ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED, pos, playing ? 1f : 0f).build());
        PendingIntent open = PendingIntent.getActivity(this, 0,
            new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        startForeground(1, new Notification.Builder(this, "musik")
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title).setContentText(artist).setContentIntent(open)
            .addAction(action(android.R.drawable.ic_media_previous, "Sebelumnya", "prev"))
            .addAction(action(playing ? android.R.drawable.ic_media_pause : android.R.drawable.ic_media_play, "Putar/Jeda", "toggle"))
            .addAction(action(android.R.drawable.ic_media_next, "Berikutnya", "next"))
            .addAction(action(repeat ? R.drawable.ic_ulang_aktif : R.drawable.ic_ulang, "Ulangi", "ulang"))
            .setStyle(new Notification.MediaStyle().setMediaSession(session.getSessionToken()).setShowActionsInCompactView(0, 1, 2))
            .build());
    }

    @Override public void onTaskRemoved(Intent root) { if (!playing) stopSelf(); }

    @Override public void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        unregisterReceiver(noisy);
        am.abandonAudioFocusRequest(focus);
        ready = playing = false;
        tulis();
        id = null;
        player.release();
        session.release();
    }
}
SELESAI
mkdir -p app/src/main/res/drawable
cat > app/src/main/res/drawable/ic_ulang.xml <<'SELESAI'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">
  <path android:fillColor="#FFFFFFFF" android:pathData="M7,7h10v3l4,-4 -4,-4v3H5v6h2V7zM17,17H7v-3l-4,4 4,4v-3h12v-6h-2v4z"/>
</vector>
SELESAI
cat > app/src/main/res/drawable/ic_ulang_aktif.xml <<'SELESAI'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">
  <path android:fillColor="#FFFFFFFF" android:pathData="M7,7h10v3l4,-4 -4,-4v3H5v6h2V7zM17,17H7v-3l-4,4 4,4v-3h12v-6h-2v4zM13,15V9h-1l-2,1v1h1.5v4H13z"/>
</vector>
SELESAI
cp index.html app/src/main/assets/
cat >> app/src/main/assets/index.html <<'TAMBAHAN'
<style>.volume-wrap { display: none !important; }
#side { margin-left: auto; display: flex; flex-direction: column; align-items: flex-end; gap: 8px; }
#eq { display: flex; align-items: flex-end; gap: 3px; height: 22px; }
#eq i { width: 4px; height: 100%; border-radius: 2px; background: linear-gradient(#d4ff00, #22c55e); transform-origin: bottom; transform: scaleY(.25); }
#eq.on i { animation: eq .9s ease-in-out infinite alternate; }
#eq i:nth-child(2n) { animation-delay: -.5s !important; }
#eq i:nth-child(3n) { animation-delay: -.8s !important; }
@keyframes eq { from { transform: scaleY(.2); } to { transform: scaleY(1); } }
#mix { display: flex; align-items: center; gap: 6px; padding: 6px 12px; border-radius: 999px; border: 1px solid #3f6b1f; background: #14240f; color: #a3e635; font-size: 12px; font-weight: 600; }
#mix svg { width: 14px; height: 14px; }</style>
<script>
(() => {
  let st = { id: null, playing: false, pos: 0, dur: 0 };
  const el = i => document.getElementById(i);
  let shown = "", ulangTercatat = false;
  const side = document.createElement("div");
  side.id = "side";
  side.innerHTML = '<div id="eq">' + "<i></i>".repeat(7) + '</div><button id="mix">' + el("btn-shuffle").innerHTML + "<span>Acak Putar</span></button>";
  const brand = document.querySelector(".logo-sub").parentElement.parentElement;
  brand.style.cssText += ";display:flex;align-items:center;width:100%";
  brand.appendChild(side);
  el("mix").onclick = () => {
    const list = getFilteredTracks();
    if (!list.length) return;
    if (!isShuffle) el("btn-shuffle").click();
    const t = list[Math.floor(Math.random() * list.length)];
    if (t.id === st.id) Android.command("next"); else playTrack(t.id);
  };
  Object.defineProperty(audio, "paused", { configurable: true, get: () => !st.playing });
  updatePlayButtonUI = () => { btnPlay.innerHTML = st.playing ? SVG_PAUSE : SVG_PLAY; };
  playTrack = id => {
    if (id === st.id) return Android.command("toggle");
    let list = getFilteredTracks();
    if (!list.some(t => t.id === id)) list = tracks;
    const q = list.map(t => ({ id: t.id, title: t.title, artist: t.artist }));
    Android.play(JSON.stringify(q), q.findIndex(t => t.id === id));
  };
  btnPlay.onclick = () => {
    if (st.id) return Android.command("toggle");
    const list = getFilteredTracks();
    if (list.length) playTrack(list[0].id);
  };
  el("btn-next").onclick = () => Android.command("next");
  el("btn-prev").onclick = () => Android.command("prev");
  for (const i of ["btn-shuffle", "btn-repeat"]) {
    const old = el(i).onclick;
    el(i).onclick = e => { old(e); Android.options(isShuffle, isRepeat); };
  }
  el("seek-bar").oninput = e => Android.seek(e.target.value / 100);
  setInterval(() => {
    const now = JSON.parse(Android.status());
    st = now;
    if (st.repeat !== undefined && st.repeat !== ulangTercatat) {
      ulangTercatat = isRepeat = st.repeat;
      el("btn-repeat").classList.toggle("active", isRepeat);
    }
    el("eq").classList.toggle("on", st.playing);
    el("seek-bar").value = st.dur ? st.pos / st.dur * 100 : 0;
    el("time-current").textContent = formatTime(st.pos / 1000);
    el("time-total").textContent = formatTime(st.dur / 1000);
    const key = st.id + " " + st.playing;
    if (key === shown || !tracks.length) return;
    const first = !shown;
    shown = key;
    currentTrackId = st.id;
    const t = tracks.find(x => x.id === st.id);
    if (t) { el("now-title").textContent = t.title; el("now-artist").textContent = t.artist; }
    updatePlayButtonUI();
    renderTracks();
    if (first) document.querySelector(".track-item.playing")?.scrollIntoView({ block: "center" });
  }, 500);
})();
</script>
TAMBAHAN
cp debug.keystore app/
grep -o 'src="data:image/png;base64,[^"]*' index.html | head -n 1 | sed 's/.*base64,//' | base64 -d > app/src/main/res/mipmap-xxxhdpi/ic_launcher.png
