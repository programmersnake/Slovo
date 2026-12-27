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
  req.headers = { "User-Agent": "Mozilla/5.0" };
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
  req.headers = { "User-Agent": "Mozilla/5.0" };
  const data = await req.loadJSON();
  if (!data || typeof data !== "object") return null;
  if (data.responseStatus !== undefined && Number(data.responseStatus) !== 200) return null;
  if (data.quotaFinished === true) return null;
  const textOut = data.responseData && typeof data.responseData.translatedText === "string"
    ? data.responseData.translatedText.trim()
    : "";
  if (!textOut) return null;
  const upper = textOut.toUpperCase();
  if (upper.startsWith("MYMEMORY WARNING") ||
      upper.startsWith("INVALID LANGUAGE PAIR") ||
      upper.includes("PLEASE SELECT TWO DISTINCT LANGUAGES")) {
    return null;
  }
  return { text: textOut, alternatives: [] };
}

function isSafeForMyMemory(text) {
  return text.length <= 80 && !/[\r\n]/.test(text) && text.indexOf("://") === -1;
}

async function translatePair(text, src, dst) {
  try {
    const res = await fetchGoogleTranslate(text, src, dst);
    if (res) return res;
  } catch (e) {
    // Fallback below
  }
  if (!isSafeForMyMemory(text)) return null;
  try {
    return await fetchMyMemory(text, src, dst);
  } catch (e) {
    return null;
  }
}

async function performTranslation(text, lang, wantsEnglishHint) {
  const clean = (text || "").trim();
  if (!clean || clean.length > 500) return { ok: false };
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

function safeJsJson(value) {
  return JSON.stringify(value)
    .replace(/</g, "\\u003c")
    .replace(/\u2028/g, "\\u2028")
    .replace(/\u2029/g, "\\u2029");
}

function studyDayStartMs(ms) {
  const d = new Date(ms);
  if (d.getHours() < 4) {
    d.setDate(d.getDate() - 1);
  }
  d.setHours(4, 0, 0, 0);
  return d.getTime();
}

function studyDayKeyFromMs(ms) {
  const d = new Date(studyDayStartMs(ms));
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return y + "-" + m + "-" + day;
}

function normalizeComparableTerm(str) {
  return String(str == null ? "" : str)
    .normalize("NFC")
    .replace(/[\u2019\u2018\u02bc`]/g, "'")
    .trim()
    .replace(/(?:\s+\([^)]*\)|^\([^)]*\)|\((?:m|f|masc|fem|fém|pl)\.?\))\s*$/i, "")
    .replace(/[.,!?;:"“”„«»…¡¿()\[\]\-–—]/g, " ")
    .split(/\s+/)
    .map(function(t) { return t.replace(/^'+|'+$/g, ""); })
    .filter(Boolean)
    .join(" ")
    .toLowerCase();
}

function mergePayloadsLWW(diskRaw, uiRaw, fallbackSettings) {
  const nowMs = Date.now();
  const nowIso = new Date(nowMs).toISOString();
  const disk = normalizePayload(diskRaw);
  const ui = normalizePayload(uiRaw);

  const tombstones = {};
  function addTombstone(id, tsMs) {
    const cleanId = String(id || "").trim();
    if (!cleanId) return;
    if (tombstones[cleanId] === undefined || tsMs > tombstones[cleanId]) {
      tombstones[cleanId] = tsMs;
    }
  }
  [disk, ui].forEach(function(p) {
    const fallbackMs = Date.parse(p.serverTimestamp || "") || nowMs;
    (Array.isArray(p.deletedCards) ? p.deletedCards : []).forEach(function(rec) {
      if (!rec || typeof rec !== "object") return;
      const parsed = Date.parse(rec.deletedAt || "");
      addTombstone(rec.id, Number.isFinite(parsed) ? parsed : fallbackMs);
    });
    (Array.isArray(p.deletedCardIDs) ? p.deletedCardIDs : []).forEach(function(rawId) {
      addTombstone(rawId, fallbackMs);
    });
  });

  const tombstoneCutoff = nowMs - 90 * 86400 * 1000;
  function pruneTombstones() {
    const activeIds = Object.keys(tombstones)
      .filter(function(id) { return tombstones[id] >= tombstoneCutoff; })
      .sort(function(a, b) {
        if (tombstones[b] !== tombstones[a]) return tombstones[b] - tombstones[a];
        return a < b ? -1 : (a > b ? 1 : 0);
      })
      .slice(0, 500);
    const activeSet = new Set(activeIds);
    return {
      set: activeSet,
      records: activeIds.map(function(id) { return { id: id, deletedAt: new Date(tombstones[id]).toISOString() }; })
    };
  }

  let pruned = pruneTombstones();
  const byId = {};
  const termKeyToId = {};

  function cardPreferred(cand, prev) {
    const cr = Number(cand.reviewCount) || 0;
    const pr = Number(prev.reviewCount) || 0;
    if (cr !== pr) return cr > pr;
    return (Date.parse(cand.updatedAt || "") || 0) > (Date.parse(prev.updatedAt || "") || 0);
  }

  disk.cards.forEach(function(c) {
    if (!c || typeof c !== "object") return;
    const id = String(c.id || "").trim();
    if (!id || pruned.set.has(id)) return;
    const norm = normalizeComparableTerm(c.term);
    const key = norm ? ((c.language || "fr") + "::" + norm) : "";
    if (key && termKeyToId[key] && byId[termKeyToId[key]]) {
      const existingId = termKeyToId[key];
      if (existingId !== id) addTombstone(id, nowMs);
      if (cardPreferred(c, byId[existingId])) {
        byId[existingId] = Object.assign({}, c, { id: existingId });
      }
      return;
    }
    byId[id] = c;
    if (key) termKeyToId[key] = id;
  });

  ui.cards.forEach(function(remote) {
    if (!remote || typeof remote !== "object") return;
    const id = String(remote.id || "").trim();
    if (!id || pruned.set.has(id)) return;
    const norm = normalizeComparableTerm(remote.term);
    const key = norm ? ((remote.language || "fr") + "::" + norm) : "";
    let targetId = id;
    if (!byId[targetId] && key && termKeyToId[key]) {
      targetId = termKeyToId[key];
      if (targetId !== id) addTombstone(id, nowMs);
    }
    if (byId[targetId]) {
      const remoteTs = Date.parse(remote.updatedAt || "") || 0;
      const localTs = Date.parse(byId[targetId].updatedAt || "") || 0;
      if (remoteTs >= localTs) {
        byId[targetId] = Object.assign({}, remote, { id: targetId });
        if (key) termKeyToId[key] = targetId;
      }
    } else {
      byId[targetId] = remote;
      if (key) termKeyToId[key] = targetId;
    }
  });

  pruned = pruneTombstones();
  const mergedCards = Object.keys(byId)
    .map(function(id) { return byId[id]; })
    .filter(function(c) { return !pruned.set.has(String(c.id || "")); })
    .sort(function(a, b) {
      return (Date.parse(b.createdAt || "") || 0) - (Date.parse(a.createdAt || "") || 0);
    });

  const logsById = {};
  [disk.reviewLogs, ui.reviewLogs].forEach(function(arr) {
    (Array.isArray(arr) ? arr : []).forEach(function(l) {
      if (!l || typeof l !== "object") return;
      const ts = Date.parse(l.timestamp || "");
      if (!Number.isFinite(ts)) return;
      const key = String(l.id || (l.cardId + "::" + l.timestamp));
      logsById[key] = l;
    });
  });

  const cutoffDate = new Date(studyDayStartMs(nowMs));
  cutoffDate.setDate(cutoffDate.getDate() - 14);
  const cutoffMs = cutoffDate.getTime();
  const keptLogs = [];
  const oldCounts = {};
  Object.keys(logsById).forEach(function(k) {
    const l = logsById[k];
    const ts = Date.parse(l.timestamp || "");
    if (studyDayStartMs(ts) < cutoffMs) {
      const dayKey = studyDayKeyFromMs(ts);
      oldCounts[dayKey] = (oldCounts[dayKey] || 0) + 1;
    } else {
      keptLogs.push(l);
    }
  });
  keptLogs.sort(function(a, b) {
    return (Date.parse(a.timestamp || "") || 0) - (Date.parse(b.timestamp || "") || 0);
  });

  const daily = {};
  [disk.dailyReviewCounts, ui.dailyReviewCounts, oldCounts].forEach(function(srcMap) {
    if (!srcMap || typeof srcMap !== "object" || Array.isArray(srcMap)) return;
    Object.keys(srcMap).forEach(function(dayKey) {
      const c = Number(srcMap[dayKey]) || 0;
      if (dayKey && c > 0) daily[dayKey] = Math.max(daily[dayKey] || 0, Math.floor(c));
    });
  });
  const sortedDaily = {};
  Object.keys(daily).sort().forEach(function(dayKey) {
    sortedDaily[dayKey] = daily[dayKey];
  });

  const baseSettings = disk.settings || fallbackSettings || null;
  let mergedSettings = baseSettings;
  if (ui.settings && typeof ui.settings.dailyNewCardsLimit === "number" && ui.settings.dailyNewCardsLimit >= 0) {
    const uiTs = Date.parse(ui.settings.updatedAt || "") || nowMs;
    const diskTs = (disk.settings && Date.parse(disk.settings.updatedAt || "")) || 0;
    if (uiTs >= diskTs) {
      const limitVal = Math.floor(ui.settings.dailyNewCardsLimit);
      const tsIso = new Date(uiTs).toISOString();
      if (baseSettings && typeof baseSettings === "object") {
        mergedSettings = Object.assign({}, baseSettings, {
          dailyNewCardsLimit: limitVal,
          updatedAt: tsIso
        });
      } else {
        mergedSettings = { dailyNewCardsLimit: limitVal, updatedAt: tsIso };
      }
    }
  }

  return {
    cards: mergedCards,
    deletedCards: pruned.records,
    reviewLogs: keptLogs,
    dailyReviewCounts: sortedDaily,
    settings: mergedSettings,
    serverTimestamp: nowIso
  };
}

function quarantineCorruptIfUnique(fm, dirPath, rawBad) {
  if (!rawBad || !rawBad.trim()) return;
  try {
    const existing = fm.listContents(dirPath);
    for (let i = 0; i < existing.length; i++) {
      const name = existing[i];
      if (name.startsWith("words.corrupt_") && name.endsWith(".json")) {
        try {
          if (fm.readString(fm.joinPath(dirPath, name)) === rawBad) {
            return;
          }
        } catch (cmpErr) {}
      }
    }
    const corruptPath = fm.joinPath(dirPath, "words.corrupt_" + Math.floor(Date.now() / 1000) + ".json");
    fm.writeString(corruptPath, rawBad);
  } catch (qErr) {}
}

function buildHTML(initialPayload) {
  const safeEmbeddedJSON = safeJsJson(initialPayload);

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
      // Quarantine corrupt words.json and attempt recovery from newest daily backup
      try {
        quarantineCorruptIfUnique(fm, dirPath, fm.readString(filePath));
      } catch (qErr) {}
      let recovered = false;
      try {
        const backupsDir = fm.joinPath(dirPath, BACKUPS_FOLDER);
        if (fm.fileExists(backupsDir)) {
          const backups = fm.listContents(backupsDir)
            .filter(function(name) { return BACKUP_FILE_RX.test(name); })
            .sort()
            .reverse();
          for (let i = 0; i < backups.length; i++) {
            const bkPath = fm.joinPath(backupsDir, backups[i]);
            try { await fm.downloadFileFromiCloud(bkPath); } catch (dlErr) {}
            try {
              const bkRaw = fm.readString(bkPath);
              if (!bkRaw || !bkRaw.trim()) continue;
              const bkParsed = normalizePayload(JSON.parse(bkRaw));
              initialPayload = bkParsed;
              preservedSettings = bkParsed.settings || null;
              fm.writeString(filePath, JSON.stringify(bkParsed, null, 2));
              recovered = true;
              break;
            } catch (bkErr) {}
          }
        }
      } catch (scanErr) {}
      if (!recovered) {
        const alert = new Alert();
        alert.title = "Помилка читання words.json";
        alert.message = String(e && e.message ? e.message : e);
        alert.addAction("OK");
        await alert.presentAlert();
        return;
      }
    }
  }

  const wv = new WebView();
  let isSaving = false;
  let saveQueued = false;
  let activeSavePromise = null;
  let hadCardsOnDisk = initialPayload.cards.length > 0;
  let lastCheckedBackupName = "";

  async function saveFromWebView() {
    if (isSaving) {
      saveQueued = true;
      return activeSavePromise;
    }
    isSaving = true;
    activeSavePromise = (async function() {
      try {
        do {
          saveQueued = false;
          const jsonStr = await wv.evaluateJavaScript("window.__exportPayloadJSON()");
          if (jsonStr && typeof jsonStr === "string") {
            const uiParsed = normalizePayload(JSON.parse(jsonStr));
            let diskRaw = null;
            if (fm.fileExists(filePath)) {
              try {
                const diskText = fm.readString(filePath);
                if (diskText && diskText.trim()) {
                  diskRaw = JSON.parse(diskText);
                }
              } catch (readErr) {
                try {
                  quarantineCorruptIfUnique(fm, dirPath, fm.readString(filePath));
                } catch (qErr) {}
              }
            }
            const merged = diskRaw
              ? mergePayloadsLWW(diskRaw, uiParsed, preservedSettings)
              : Object.assign({}, uiParsed, {
                  settings: uiParsed.settings || preservedSettings || null,
                  serverTimestamp: new Date().toISOString()
                });
            if (merged.settings) {
              preservedSettings = merged.settings;
            }
            const todayBackupName = backupFilenameForDate(new Date());
            if (hadCardsOnDisk && lastCheckedBackupName !== todayBackupName) {
              rotateDailyBackupIfNeeded(fm, dirPath, filePath);
              lastCheckedBackupName = todayBackupName;
            }
            fm.writeString(filePath, JSON.stringify(merged, null, 2));
            if (merged.cards.length > 0) {
              hadCardsOnDisk = true;
            }
          }
        } while (saveQueued);
        await wv.evaluateJavaScript("window.__markSaved && window.__markSaved()");
      } catch (e) {
        console.error("Save failed: " + e);
      } finally {
        isSaving = false;
        activeSavePromise = null;
      }
    })();
    await activeSavePromise;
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
      await wv.evaluateJavaScript("window.__onTranslateResult(" + safeJsJson(result) + ")");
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
    return url === "" || url.startsWith("about:");
  };

  const html = buildHTML(initialPayload);
  await wv.loadHTML(html);
  await wv.present(true);
  if (activeSavePromise) {
    await activeSavePromise;
  }
  let dirty = false;
  try {
    dirty = Boolean(await wv.evaluateJavaScript("Boolean(window.__isSaveDirty && window.__isSaveDirty())"));
  } catch (e) {}
  if (dirty || saveQueued) {
    await saveFromWebView();
  }
}

main();
