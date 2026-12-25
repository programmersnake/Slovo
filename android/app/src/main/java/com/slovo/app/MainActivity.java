package com.slovo.app;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.speech.tts.TextToSpeech;
import android.view.View;
import android.view.Window;
import android.webkit.JavascriptInterface;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Thin Android WebView launcher for Slovo.
 * Loads the shared offline UI (assets/index.html) and provides native bridges:
 * local words.json + 5-day backups, Android TextToSpeech, CORS-free translation, and SAF Import/Export.
 */
public class MainActivity extends Activity implements TextToSpeech.OnInitListener {
    private static final int REQ_IMPORT_FILE = 1001;
    private static final int REQ_EXPORT_JSON = 1002;
    private static final int REQ_EXPORT_TSV = 1003;
    private static final int MAX_HTTP_RESPONSE_BYTES = 1_048_576;
    private static final int MAX_IMPORT_FILE_BYTES = 25 * 1_048_576;
    private static final String APP_ASSET_URL = "file:///android_asset/index.html";
    private static final String APP_ASSET_PREFIX = "file:///android_asset/";

    private WebView webView;
    private SlovoStorageEngine storage;
    private TextToSpeech tts;
    private boolean ttsReady = false;
    private final ExecutorService executor = Executors.newSingleThreadExecutor();

    @SuppressLint("SetJavaScriptEnabled")
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        applySystemBarAppearance();

        storage = new SlovoStorageEngine(getFilesDir());
        tts = new TextToSpeech(this, this);

        webView = new WebView(this);
        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setCacheMode(WebSettings.LOAD_DEFAULT);

        webView.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri uri = request == null ? null : request.getUrl();
                String url = uri == null ? "" : uri.toString();
                return !(APP_ASSET_URL.equals(url) || "about:blank".equals(url));
            }

            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                Uri uri = request == null ? null : request.getUrl();
                String url = uri == null ? "" : uri.toString();
                if (url.startsWith(APP_ASSET_PREFIX) || "about:blank".equals(url)) {
                    return null;
                }
                return new WebResourceResponse("text/plain", "UTF-8", 403, "Blocked", null, null);
            }
        });
        webView.addJavascriptInterface(new Bridge(), "SlovoAndroid");
        webView.setBackgroundColor(isDarkMode() ? Color.parseColor("#0C0D10") : Color.parseColor("#F4F5F7"));
        setContentView(webView);

        webView.loadUrl(APP_ASSET_URL);
    }

    @Override
    public void onInit(int status) {
        ttsReady = (status == TextToSpeech.SUCCESS);
    }

    @Override
    protected void onPause() {
        super.onPause();
        if (webView != null) {
            webView.evaluateJavascript("window.__flushPendingSave && window.__flushPendingSave()", null);
        }
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        if (webView != null) {
            webView.evaluateJavascript("window.__closeModalIfOpen ? window.__closeModalIfOpen() : false", value -> {
                if (!"true".equals(value)) {
                    runOnUiThread(MainActivity.super::onBackPressed);
                }
            });
            return;
        }
        super.onBackPressed();
    }

    @Override
    protected void onDestroy() {
        executor.shutdownNow();
        if (tts != null) {
            tts.stop();
            tts.shutdown();
        }
        if (webView != null) {
            webView.destroy();
        }
        super.onDestroy();
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (resultCode != RESULT_OK || data == null || data.getData() == null) {
            return;
        }
        Uri uri = data.getData();
        if (requestCode == REQ_IMPORT_FILE) {
            executor.execute(() -> handleImportUri(uri));
        } else if (requestCode == REQ_EXPORT_JSON) {
            executor.execute(() -> handleExportUri(uri, false));
        } else if (requestCode == REQ_EXPORT_TSV) {
            executor.execute(() -> handleExportUri(uri, true));
        }
    }

    private void handleImportUri(Uri uri) {
        Map<String, Object> response = new LinkedHashMap<>();
        try (InputStream is = getContentResolver().openInputStream(uri)) {
            if (is == null) {
                throw new IllegalStateException("Не вдалося відкрити файл");
            }
            String content = readAllUtf8(is, MAX_IMPORT_FILE_BYTES);
            SlovoStorageEngine.ImportResult result = storage.importContent(content, uri.getLastPathSegment());
            response.put("ok", true);
            response.put("changed", result.changedCount);
            response.put("payload", result.mergedPayload);
        } catch (Exception e) {
            response.put("ok", false);
            response.put("error", "Помилка імпорту: " + e.getMessage());
        }
        String jsArg = safeJsJson(SlovoJson.stringifyCompact(response));
        postJs("window.__onAndroidImportComplete && window.__onAndroidImportComplete(" + jsArg + ")");
    }

    private void handleExportUri(Uri uri, boolean asTsv) {
        Map<String, Object> response = new LinkedHashMap<>();
        try (OutputStream os = getContentResolver().openOutputStream(uri, "wt")) {
            if (os == null) {
                throw new IllegalStateException("Не вдалося створити файл");
            }
            int count = storage.currentCardCount();
            String content = asTsv ? storage.exportAnkiTsv() : storage.exportPortableJson();
            os.write(content.getBytes(StandardCharsets.UTF_8));
            os.flush();
            response.put("ok", true);
            response.put("count", count);
        } catch (Exception e) {
            response.put("ok", false);
            response.put("error", "Помилка експорту: " + e.getMessage());
        }
        String jsArg = safeJsJson(SlovoJson.stringifyCompact(response));
        postJs("window.__onAndroidExportComplete && window.__onAndroidExportComplete(" + jsArg + ")");
    }

    private static String safeJsJson(String json) {
        return json
                .replace("<", "\\u003c")
                .replace("\u2028", "\\u2028")
                .replace("\u2029", "\\u2029");
    }

    private void postJs(String script) {
        runOnUiThread(() -> {
            if (webView != null) {
                webView.evaluateJavascript(script, null);
            }
        });
    }

    private boolean isDarkMode() {
        int mask = getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK;
        return mask == Configuration.UI_MODE_NIGHT_YES;
    }

    @SuppressWarnings("deprecation")
    private void applySystemBarAppearance() {
        Window window = getWindow();
        if (window == null) return;
        boolean dark = isDarkMode();
        int barColor = Color.parseColor(dark ? "#17191F" : "#FFFFFF");
        window.setStatusBarColor(barColor);
        window.setNavigationBarColor(barColor);
        View decor = window.getDecorView();
        int flags = decor.getSystemUiVisibility();
        if (dark) {
            flags &= ~View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            flags &= ~View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        } else {
            flags |= View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            flags |= View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        }
        decor.setSystemUiVisibility(flags);
    }

    private static String readAllUtf8(InputStream is, int maxBytes) throws Exception {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int total = 0;
        int n;
        while ((n = is.read(buf)) != -1) {
            total += n;
            if (total > maxBytes) {
                throw new IllegalArgumentException("Перевищено ліміт розміру файлу (" + (maxBytes / 1_048_576) + " МБ)");
            }
            bos.write(buf, 0, n);
        }
        return bos.toString("UTF-8");
    }

    private static boolean isSafeForMyMemory(String text) {
        return text.length() <= 80 && !text.contains("\n") && !text.contains("\r") && !text.contains("://");
    }

    private Map<String, Object> translatePair(String text, String src, String dst) {
        if (text == null) return null;
        String clean = text.trim();
        if (clean.isEmpty() || clean.length() > 500) return null;
        Map<String, Object> gtx = fetchGoogleTranslate(clean, src, dst);
        if (gtx != null) return gtx;
        if (isSafeForMyMemory(clean)) {
            return fetchMyMemory(clean, src, dst);
        }
        return null;
    }

    @SuppressWarnings("unchecked")
    private Map<String, Object> fetchGoogleTranslate(String text, String src, String dst) {
        try {
            String urlStr = "https://translate.googleapis.com/translate_a/single?client=gtx"
                    + "&sl=" + URLEncoder.encode(src, "UTF-8")
                    + "&tl=" + URLEncoder.encode(dst, "UTF-8")
                    + "&dt=t&dt=bd&q=" + URLEncoder.encode(text, "UTF-8");
            String body = httpGet(urlStr);
            if (body == null) return null;
            Object parsed = SlovoJson.parse(body);
            if (!(parsed instanceof List)) return null;
            List<Object> root = (List<Object>) parsed;
            if (root.isEmpty() || !(root.get(0) instanceof List)) return null;

            StringBuilder primaryBuilder = new StringBuilder();
            for (Object chunkObj : (List<Object>) root.get(0)) {
                if (chunkObj instanceof List) {
                    List<Object> pair = (List<Object>) chunkObj;
                    if (!pair.isEmpty() && pair.get(0) instanceof String) {
                        primaryBuilder.append((String) pair.get(0));
                    }
                }
            }
            String primary = primaryBuilder.toString().trim();
            if (primary.isEmpty()) return null;

            List<String> alternatives = new ArrayList<>();
            Set<String> seen = new HashSet<>();
            seen.add(primary.toLowerCase(Locale.ROOT));
            if (root.size() > 1 && root.get(1) instanceof List) {
                for (Object groupObj : (List<Object>) root.get(1)) {
                    if (!(groupObj instanceof List)) continue;
                    List<Object> group = (List<Object>) groupObj;
                    if (group.size() < 2 || !(group.get(1) instanceof List)) continue;
                    for (Object altObj : (List<Object>) group.get(1)) {
                        if (!(altObj instanceof String)) continue;
                        String clean = ((String) altObj).trim();
                        if (!clean.isEmpty() && seen.add(clean.toLowerCase(Locale.ROOT))) {
                            alternatives.add(clean);
                            if (alternatives.size() >= 5) break;
                        }
                    }
                    if (alternatives.size() >= 5) break;
                }
            }
            Map<String, Object> out = new LinkedHashMap<>();
            out.put("text", primary);
            out.put("alternatives", alternatives);
            return out;
        } catch (Exception e) {
            return null;
        }
    }

    @SuppressWarnings("unchecked")
    private Map<String, Object> fetchMyMemory(String text, String src, String dst) {
        try {
            String urlStr = "https://api.mymemory.translated.net/get?q="
                    + URLEncoder.encode(text, "UTF-8")
                    + "&langpair=" + URLEncoder.encode(src + "|" + dst, "UTF-8");
            String body = httpGet(urlStr);
            if (body == null) return null;
            Object parsed = SlovoJson.parse(body);
            if (!(parsed instanceof Map)) return null;
            Map<String, Object> root = (Map<String, Object>) parsed;
            if (!(root.get("responseData") instanceof Map)) return null;
            Map<String, Object> data = (Map<String, Object>) root.get("responseData");
            Object translated = data.get("translatedText");
            if (!(translated instanceof String)) return null;
            String clean = ((String) translated).trim();
            if (clean.isEmpty()) return null;
            Map<String, Object> out = new LinkedHashMap<>();
            out.put("text", clean);
            out.put("alternatives", new ArrayList<String>());
            return out;
        } catch (Exception e) {
            return null;
        }
    }

    private String httpGet(String urlStr) {
        HttpURLConnection conn = null;
        try {
            conn = (HttpURLConnection) new URL(urlStr).openConnection();
            conn.setRequestMethod("GET");
            conn.setConnectTimeout(6000);
            conn.setReadTimeout(6000);
            conn.setRequestProperty("User-Agent", "Mozilla/5.0");
            int code = conn.getResponseCode();
            if (code < 200 || code >= 300) return null;
            try (InputStream is = conn.getInputStream()) {
                return readAllUtf8(is, MAX_HTTP_RESPONSE_BYTES);
            }
        } catch (Exception e) {
            return null;
        } finally {
            if (conn != null) conn.disconnect();
        }
    }

    private final class Bridge {
        @JavascriptInterface
        public String readDatabaseJson() {
            return storage.readDatabaseJson();
        }

        @JavascriptInterface
        public boolean saveDatabaseJson(String json) {
            return storage.saveFromUiJson(json);
        }

        @JavascriptInterface
        public int getDailyNewLimit() {
            return Math.max(0, getSharedPreferences("slovo_prefs", MODE_PRIVATE).getInt("daily_new_limit", 20));
        }

        @JavascriptInterface
        public void setDailyNewLimit(int limit) {
            getSharedPreferences("slovo_prefs", MODE_PRIVATE)
                    .edit()
                    .putInt("daily_new_limit", Math.max(0, limit))
                    .apply();
        }

        @JavascriptInterface
        public void speak(String text, String localeTag, boolean slow) {
            runOnUiThread(() -> {
                if (!ttsReady || tts == null || text == null || text.trim().isEmpty()) {
                    return;
                }
                Locale locale = Locale.forLanguageTag(localeTag == null ? "fr-FR" : localeTag);
                tts.setLanguage(locale);
                tts.setSpeechRate(slow ? 0.32f : 0.92f);
                tts.speak(text.trim(), TextToSpeech.QUEUE_FLUSH, null, "slovo_" + System.currentTimeMillis());
            });
        }

        @JavascriptInterface
        public void translateAsync(String lang, boolean wantsEnglishHint, int reqId, String query) {
            executor.execute(() -> {
                Map<String, Object> res = new LinkedHashMap<>();
                res.put("id", reqId);
                String src = (lang == null || lang.trim().isEmpty()) ? "fr" : lang.trim().toLowerCase(Locale.ROOT);
                Map<String, Object> uaRes = translatePair(query, src, "uk");
                Map<String, Object> enRes = wantsEnglishHint ? translatePair(query, src, "en") : null;
                if (uaRes == null && enRes == null) {
                    res.put("ok", false);
                } else {
                    res.put("ok", true);
                    res.put("translationUA", uaRes != null ? uaRes.get("text") : "");
                    res.put("alternativesUA", uaRes != null ? uaRes.get("alternatives") : new ArrayList<>());
                    res.put("englishHint", enRes != null ? enRes.get("text") : "");
                }
                postJs("window.__onTranslateResult && window.__onTranslateResult(" + safeJsJson(SlovoJson.stringifyCompact(res)) + ")");
            });
        }

        @JavascriptInterface
        public void requestImportFile() {
            runOnUiThread(() -> {
                Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                intent.setType("*/*");
                intent.putExtra(Intent.EXTRA_MIME_TYPES, new String[]{
                        "application/json", "text/tab-separated-values", "text/plain", "text/csv"
                });
                startActivityForResult(intent, REQ_IMPORT_FILE);
            });
        }

        @JavascriptInterface
        public void requestExportFile(String format) {
            runOnUiThread(() -> {
                boolean isTsv = "tsv".equalsIgnoreCase(format);
                Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                intent.setType(isTsv ? "text/tab-separated-values" : "application/json");
                intent.putExtra(Intent.EXTRA_TITLE, isTsv ? "slovo-anki-export.tsv" : "words.json");
                startActivityForResult(intent, isTsv ? REQ_EXPORT_TSV : REQ_EXPORT_JSON);
            });
        }
    }
}
