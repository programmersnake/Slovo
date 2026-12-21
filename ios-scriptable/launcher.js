// Variables used by Scriptable.
// These must be at the very top of the file. Do not edit.
// icon-color: deep-blue; icon-glyph: book;

// Slovo for iPhone (Scriptable)
// Працює напряму з єдиним файлом words.json у твоїй папці iCloud Drive / Slovo.
// Без вебсервера, без Wi-Fi синхронізації, без сторонніх серверів.
//
// Налаштування (один раз):
// 1. Встанови безкоштовний додаток Scriptable з App Store.
// 2. У Scriptable: Settings (шестерня) → File Bookmarks → "+" →
//    обери папку Slovo в iCloud Drive → назви точно: Slovo
// 3. Запусти цей скрипт (можна додати на екран «Додому» через Share → Add to Home Screen).

const BOOKMARK_NAME = "Slovo";
const DB_FILENAME = "words.json";
const BACKUPS_FOLDER = "backups";
const MAX_DAILY_BACKUPS = 5;
const BACKUP_FILE_RX = /^words_\d{4}-\d{2}-\d{2}\.json$/;

function backupFilenameForDate(date) {
  const d = new Date(date.getTime());
  if (d.getHours() < 4) {
    d.setDate(d.getDate() - 1);
  }
  const y = String(d.getFullYear());
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return "words_" + y + "-" + m + "-" + day + ".json";
}

function rotateDailyBackupIfNeeded(fm, dirPath, filePath) {
  try {
    if (!fm.fileExists(filePath)) return;
    const backupsDir = fm.joinPath(dirPath, BACKUPS_FOLDER);
    if (!fm.fileExists(backupsDir)) {
      fm.createDirectory(backupsDir, true);
    }
    const todayName = backupFilenameForDate(new Date());
    const todayPath = fm.joinPath(backupsDir, todayName);
    if (!fm.fileExists(todayPath)) {
      const existing = fm.readString(filePath);
      if (existing && existing.trim()) {
        fm.writeString(todayPath, existing);
      }
    }
    const files = fm.listContents(backupsDir)
      .filter(function(name) { return BACKUP_FILE_RX.test(name); })
      .sort();
    if (files.length > MAX_DAILY_BACKUPS) {
      const removeCount = files.length - MAX_DAILY_BACKUPS;
      for (let i = 0; i < removeCount; i++) {
        fm.remove(fm.joinPath(backupsDir, files[i]));
      }
    }
  } catch (e) {
    console.error("Backup rotation failed: " + e);
  }
}

function normalizePayload(raw) {
  if (Array.isArray(raw)) {
    return {
      cards: raw,
      deletedCards: [],
      reviewLogs: [],
      dailyReviewCounts: {},
      settings: null,
      serverTimestamp: new Date().toISOString()
    };
  }
  if (!raw || typeof raw !== "object") {
    return {
      cards: [],
      deletedCards: [],
      reviewLogs: [],
      dailyReviewCounts: {},
      settings: null,
      serverTimestamp: new Date().toISOString()
    };
  }
  const out = {
    cards: Array.isArray(raw.cards) ? raw.cards : [],
    deletedCards: Array.isArray(raw.deletedCards) ? raw.deletedCards : [],
    reviewLogs: Array.isArray(raw.reviewLogs) ? raw.reviewLogs : [],
    dailyReviewCounts: (raw.dailyReviewCounts && typeof raw.dailyReviewCounts === "object" && !Array.isArray(raw.dailyReviewCounts))
      ? raw.dailyReviewCounts
      : {},
    settings: raw.settings && typeof raw.settings === "object" ? raw.settings : null,
    serverTimestamp: typeof raw.serverTimestamp === "string" ? raw.serverTimestamp : new Date().toISOString()
  };
  if (Array.isArray(raw.deletedCardIDs) && raw.deletedCardIDs.length > 0) {
    out.deletedCardIDs = raw.deletedCardIDs;
  }
  return out;
}

function parseQuery(urlString) {
  const qIndex = urlString.indexOf("?");
  if (qIndex === -1) return {};
  const query = urlString.slice(qIndex + 1).split("#")[0];
  const params = {};
  for (const part of query.split("&")) {
    if (!part) continue;
    const eq = part.indexOf("=");
    const k = eq === -1 ? part : part.slice(0, eq);
    const v = eq === -1 ? "" : part.slice(eq + 1);
    params[decodeURIComponent(k.replace(/\+/g, " "))] = decodeURIComponent(v.replace(/\+/g, " "));
  }
  return params;
}

async function fetchGoogleTranslate(text, src, dst) {
  const url =
    "https://translate.googleapis.com/translate_a/single?client=gtx" +
    "&sl=" + encodeURIComponent(src) +
    "&tl=" + encodeURIComponent(dst) +
    "&dt=t&dt=bd&q=" + encodeURIComponent(text);
  const req = new Request(url);
  req.timeoutInterval = 6;
  const root = await req.loadJSON();
  if (!Array.isArray(root)) return null;

  let mainText = "";
  if (Array.isArray(root[0])) {
    for (const chunk of root[0]) {
      if (Array.isArray(chunk) && typeof chunk[0] === "string") {
        mainText += chunk[0];
      }
    }
  }
  mainText = mainText.trim();
  if (!mainText) return null;

  const alternatives = [];
  const seen = new Set([mainText.toLowerCase()]);
  if (Array.isArray(root[1])) {
    for (const group of root[1]) {
      if (!Array.isArray(group) || !Array.isArray(group[1])) continue;
      for (const item of group[1]) {
        if (typeof item !== "string") continue;
        const clean = item.trim();
        if (clean && !seen.has(clean.toLowerCase())) {
          seen.add(clean.toLowerCase());
          alternatives.push(clean);
          if (alternatives.length >= 5) break;
        }
      }
      if (alternatives.length >= 5) break;
    }
  }
  return { text: mainText, alternatives };
}

async function fetchMyMemory(text, src, dst) {
  const url =
    "https://api.mymemory.translated.net/get?q=" + encodeURIComponent(text) +
    "&langpair=" + encodeURIComponent(src + "|" + dst);
  const req = new Request(url);
  req.timeoutInterval = 6;
  const data = await req.loadJSON();
  const textOut = data && data.responseData && typeof data.responseData.translatedText === "string"
    ? data.responseData.translatedText.trim()
    : "";
  if (!textOut) return null;
  return { text: textOut, alternatives: [] };
}

async function translatePair(text, src, dst) {
  try {
    const res = await fetchGoogleTranslate(text, src, dst);
    if (res) return res;
  } catch (e) {
    // Fallback below
  }
  try {
    return await fetchMyMemory(text, src, dst);
  } catch (e) {
    return null;
  }
}

async function performTranslation(text, lang, wantsEnglishHint) {
  const clean = (text || "").trim();
  if (!clean) return { ok: false };
  const src = String(lang || "fr").toLowerCase();

  if (wantsEnglishHint) {
    const [uaRes, enRes] = await Promise.all([
      translatePair(clean, src, "uk"),
      translatePair(clean, src, "en")
    ]);
    if (!uaRes && !enRes) return { ok: false };
    return {
      ok: true,
      translationUA: uaRes ? uaRes.text : "",
      alternativesUA: uaRes ? uaRes.alternatives : [],
      englishHint: enRes ? enRes.text : ""
    };
  }

  const uaRes = await translatePair(clean, src, "uk");
  if (!uaRes) return { ok: false };
  return {
    ok: true,
    translationUA: uaRes.text,
    alternativesUA: uaRes.alternatives,
    englishHint: ""
  };
}


const MOBILE_HTML_TEMPLATE = /*__MOBILE_HTML_JSON__*/ "";

function buildHTML(initialPayload) {
  const safeEmbeddedJSON = JSON.stringify(initialPayload)
    .replace(/</g, "\\u003c")
    .replace(/\u2028/g, "\\u2028")
    .replace(/\u2029/g, "\\u2029");

  return MOBILE_HTML_TEMPLATE.replace("/*__SLOVO_BOOT__*/", function() {
    return "window.__SLOVO_INITIAL_PAYLOAD__ = " + safeEmbeddedJSON + ";";
  });
}

async function main() {
  const fm = FileManager.iCloud();
  if (!fm.bookmarkExists(BOOKMARK_NAME)) {
    const alert = new Alert();
    alert.title = "Підключи папку Slovo";
    alert.message =
      "Один раз зроби закладку на папку в iCloud Drive:\n\n" +
      "1. Відкрий налаштування Scriptable (шестерня внизу).\n" +
      "2. Зайди в File Bookmarks → натисни «+».\n" +
      "3. Обери папку Slovo в iCloud Drive і назви точно: Slovo.\n\n" +
      "Після цього просто запусти скрипт ще раз.";
    alert.addAction("Зрозуміло");
    await alert.presentAlert();
    return;
  }

  const dirPath = fm.bookmarkedPath(BOOKMARK_NAME);
  const filePath = fm.joinPath(dirPath, DB_FILENAME);

  let preservedSettings = null;
  let initialPayload = normalizePayload(null);

  if (fm.fileExists(filePath)) {
    try {
      await fm.downloadFileFromiCloud(filePath);
    } catch (e) {
      // Працюємо з локальним кешем офлайн
    }
    try {
      const content = fm.readString(filePath);
      if (content && content.trim()) {
        initialPayload = normalizePayload(JSON.parse(content));
        preservedSettings = initialPayload.settings || null;
      }
    } catch (e) {
      const alert = new Alert();
      alert.title = "Помилка читання words.json";
      alert.message = String(e && e.message ? e.message : e);
      alert.addAction("OK");
      await alert.presentAlert();
      return;
    }
  }

  const wv = new WebView();
  let isSaving = false;
  let saveQueued = false;
  let hadCardsOnDisk = initialPayload.cards.length > 0;
  let didCheckBackup = false;

  async function saveFromWebView() {
    if (isSaving) {
      saveQueued = true;
      return;
    }
    isSaving = true;
    try {
      const jsonStr = await wv.evaluateJavaScript("window.__exportPayloadJSON()");
      if (jsonStr && typeof jsonStr === "string") {
        const parsed = normalizePayload(JSON.parse(jsonStr));
        if (preservedSettings && !parsed.settings) {
          parsed.settings = preservedSettings;
        } else if (parsed.settings) {
          preservedSettings = parsed.settings;
        }
        if (hadCardsOnDisk && !didCheckBackup) {
          rotateDailyBackupIfNeeded(fm, dirPath, filePath);
          didCheckBackup = true;
        }
        parsed.serverTimestamp = new Date().toISOString();
        fm.writeString(filePath, JSON.stringify(parsed, null, 2));
        if (parsed.cards.length > 0) {
          hadCardsOnDisk = true;
        }
      }
      await wv.evaluateJavaScript("window.__markSaved && window.__markSaved()");
    } catch (e) {
      console.error("Save failed: " + e);
    } finally {
      isSaving = false;
      if (saveQueued) {
        saveQueued = false;
        await saveFromWebView();
      }
    }
  }

  async function handleTranslate(urlString) {
    const params = parseQuery(urlString);
    const id = parseInt(params.id || "0", 10);
    const lang = String(params.lang || "fr").toLowerCase();
    const wantsHint = params.hint === "1" || (params.hint === undefined && lang === "fr");
    const q = params.q || "";
    const result = await performTranslation(q, lang, wantsHint);
    result.id = id;
    try {
      await wv.evaluateJavaScript("window.__onTranslateResult(" + JSON.stringify(result) + ")");
    } catch (e) {
      console.error("Translate callback failed: " + e);
    }
  }

  wv.shouldAllowRequest = function(req) {
    const url = req.url || "";
    if (url.startsWith("slovo://save")) {
      saveFromWebView();
      return false;
    }
    if (url.startsWith("slovo://translate")) {
      handleTranslate(url);
      return false;
    }
    return true;
  };

  const html = buildHTML(initialPayload);
  await wv.loadHTML(html);
  await wv.present(true);
  await saveFromWebView();
}

main();
