package com.slovo.app;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.text.Normalizer;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Pure Java local storage engine for Android (zero Android SDK imports for easy JVM testing).
 * Keeps a single words.json plus up to 5 rolling daily snapshots in backups/.
 */
public final class SlovoStorageEngine {
    public static final String DB_FILENAME = "words.json";
    public static final String BACKUPS_DIR = "backups";
    public static final int MAX_DAILY_BACKUPS = 5;
    public static final int TOMBSTONE_RETENTION_DAYS = 90;
    public static final int MAX_TOMBSTONES = 500;
    public static final int REVIEW_LOG_RETENTION_DAYS = 14;
    private static final int STUDY_DAY_ROLLOVER_HOUR = 4;

    private static final Pattern BACKUP_FILE_PATTERN = Pattern.compile("^words_\\d{4}-\\d{2}-\\d{2}\\.json$");
    private static final Pattern EN_HINT_SUFFIX_PATTERN = Pattern.compile("\\s*\\[EN:\\s*([^\\]]+)\\]\\s*$");
    private static final Pattern FRENCH_DIACRITICS_PATTERN = Pattern.compile("[éèêëàâäçùûüôöîïÿœæÉÈÊËÀÂÄÇÙÛÜÔÖÎÏŸŒÆ]");
    private static final Set<String> CEFR_TAGS = new HashSet<>(Arrays.asList("A1", "A2", "B1", "B2", "C1", "C2"));
    private static final List<String> FRENCH_PREFIXES = Arrays.asList(
            "le ", "la ", "les ", "un ", "une ", "des ", "du ", "au ", "aux ",
            "l'", "d'", "s'", "qu'", "c'est ", "se ", "ne ", "avoir ", "être "
    );

    public static final class ImportResult {
        public final int changedCount;
        public final Map<String, Object> mergedPayload;

        public ImportResult(int changedCount, Map<String, Object> mergedPayload) {
            this.changedCount = changedCount;
            this.mergedPayload = mergedPayload;
        }
    }

    private final File storageDir;
    private final File wordsFile;
    private int lastPersistedCardCount;
    private boolean unrecoveredCorruptPrimary = false;

    public SlovoStorageEngine(File storageDir) {
        this.storageDir = storageDir;
        this.wordsFile = new File(storageDir, DB_FILENAME);
        if (!storageDir.exists()) {
            storageDir.mkdirs();
        }
        if (wordsFile.exists()) {
            Map<String, Object> existing = loadCurrentPayloadOrRecover();
            this.lastPersistedCardCount = asList(existing.get("cards")).size();
        } else {
            this.lastPersistedCardCount = 0;
        }
    }

    public synchronized String readDatabaseJson() {
        if (!wordsFile.exists()) {
            return SlovoJson.stringifyPretty(emptyPayload());
        }
        return SlovoJson.stringifyPretty(loadCurrentPayloadOrRecover());
    }

    public synchronized boolean saveFromUiJson(String rawJson) {
        if (rawJson == null || rawJson.trim().isEmpty()) {
            return false;
        }
        try {
            Map<String, Object> normalized = parsePayloadOrEmpty(rawJson);
            if (unrecoveredCorruptPrimary && asList(normalized.get("cards")).isEmpty()) {
                return false;
            }
            normalized.put("settings", null);
            normalized.put("serverTimestamp", Instant.now().toString());
            persistAtomic(normalized, LocalDateTime.now());
            unrecoveredCorruptPrimary = false;
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    public synchronized String exportPortableJson() {
        Map<String, Object> payload = loadCurrentPayload();
        payload.put("settings", null);
        payload.put("serverTimestamp", Instant.now().toString());
        return SlovoJson.stringifyPretty(payload) + "\n";
    }

    public synchronized int currentCardCount() {
        return asList(loadCurrentPayload().get("cards")).size();
    }

    public synchronized String exportAnkiTsv() {
        Map<String, Object> payload = loadCurrentPayload();
        List<Object> cards = asList(payload.get("cards"));
        StringBuilder sb = new StringBuilder();
        sb.append("#separator:tab\n");
        sb.append("#html:false\n");
        sb.append("#tags column:5\n");

        for (Object item : cards) {
            Map<String, Object> card = asMap(item);
            if (card == null) continue;
            String term = sanitizeTsvField(asString(card.get("term"), ""));
            String back = sanitizeTsvField(asString(card.get("translationUA"), ""));
            String lang = asString(card.get("language"), "fr");
            String enHint = asString(card.get("englishHint"), "");
            if ("fr".equals(lang) && !enHint.trim().isEmpty()) {
                back = back + " [EN: " + sanitizeTsvField(enHint) + "]";
            }
            String example = sanitizeTsvField(asString(card.get("example"), ""));
            List<String> tagTokens = new ArrayList<>();
            tagTokens.add("slovo::" + lang);
            for (String tag : normalizeTags(asList(card.get("tags")))) {
                tagTokens.add(sanitizeTsvField(tag).replace(' ', '_'));
            }
            sb.append(term).append('\t')
              .append(back).append('\t')
              .append(example).append('\t')
              .append(lang).append('\t')
              .append(String.join(" ", tagTokens))
              .append('\n');
        }
        return sb.toString();
    }

    public synchronized ImportResult importContent(String rawContent, String filenameHint) {
        if (rawContent == null || rawContent.trim().isEmpty()) {
            throw new IllegalArgumentException("Файл порожній");
        }
        String trimmed = rawContent.trim();
        String lowerName = filenameHint == null ? "" : filenameHint.toLowerCase(Locale.ROOT);
        boolean looksLikeJson = lowerName.endsWith(".json") || trimmed.startsWith("{") || trimmed.startsWith("[");
        if (looksLikeJson) {
            return importJson(trimmed);
        }
        return importSeparatedText(rawContent);
    }

    public synchronized ImportResult importJson(String rawJson) {
        Instant now = Instant.now();
        ZoneId zone = ZoneId.systemDefault();
        Map<String, Object> local = loadCurrentPayload();
        Map<String, Object> incoming = parsePayloadOrEmpty(rawJson);

        Map<String, Instant> mergedTombstones = mergeTombstoneMaps(
                extractDeletedCardsMap(local, parseInstantSafe(asString(local.get("serverTimestamp"), now.toString()))),
                extractDeletedCardsMap(incoming, parseInstantSafe(asString(incoming.get("serverTimestamp"), now.toString())))
        );
        List<Map<String, Object>> prunedDeletedCards = pruneAndFormatDeletedCards(mergedTombstones, now);
        Set<String> activeDeletedIds = new LinkedHashSet<>();
        for (Map<String, Object> rec : prunedDeletedCards) {
            activeDeletedIds.add(asString(rec.get("id"), ""));
        }

        Map<String, Map<String, Object>> byId = new LinkedHashMap<>();
        Map<String, String> termKeyToId = new LinkedHashMap<>();
        for (Object item : asList(local.get("cards"))) {
            Map<String, Object> card = normalizeCard(asMap(item));
            if (card == null) continue;
            String id = asString(card.get("id"), "");
            if (activeDeletedIds.contains(id)) continue;
            String termKey = duplicateKey(asString(card.get("term"), ""), asString(card.get("language"), "fr"));
            String existingId = termKey.isEmpty() ? null : termKeyToId.get(termKey);
            if (existingId != null && byId.containsKey(existingId)) {
                if (!existingId.equals(id)) {
                    mergedTombstones.put(id, now);
                }
                if (isCardPreferred(card, byId.get(existingId))) {
                    card.put("id", existingId);
                    byId.put(existingId, card);
                }
                continue;
            }
            byId.put(id, card);
            if (!termKey.isEmpty()) {
                termKeyToId.put(termKey, id);
            }
        }

        int changedCount = 0;
        for (Object item : asList(incoming.get("cards"))) {
            Map<String, Object> remote = normalizeCard(asMap(item));
            if (remote == null) continue;
            String id = asString(remote.get("id"), "");
            if (activeDeletedIds.contains(id)) continue;

            String termKey = duplicateKey(asString(remote.get("term"), ""), asString(remote.get("language"), "fr"));
            Map<String, Object> existing = byId.get(id);
            String targetId = id;
            if (existing == null && !termKey.isEmpty() && termKeyToId.containsKey(termKey)) {
                targetId = termKeyToId.get(termKey);
                existing = byId.get(targetId);
                if (!targetId.equals(id)) {
                    mergedTombstones.put(id, now);
                }
            }
            if (existing == null) {
                byId.put(id, remote);
                if (!termKey.isEmpty()) {
                    termKeyToId.put(termKey, id);
                }
                changedCount++;
            } else {
                Instant remoteTime = parseInstantSafe(asString(remote.get("updatedAt"), ""));
                Instant localTime = parseInstantSafe(asString(existing.get("updatedAt"), ""));
                if (remoteTime.isAfter(localTime)) {
                    remote.put("id", targetId);
                    byId.put(targetId, remote);
                    if (!termKey.isEmpty()) {
                        termKeyToId.put(termKey, targetId);
                    }
                    changedCount++;
                }
            }
        }
        prunedDeletedCards = pruneAndFormatDeletedCards(mergedTombstones, now);

        List<Map<String, Object>> mergedCards = new ArrayList<>(byId.values());
        mergedCards.sort((a, b) -> {
            Instant ib = parseInstantSafe(asString(b.get("createdAt"), ""));
            Instant ia = parseInstantSafe(asString(a.get("createdAt"), ""));
            return ib.compareTo(ia);
        });

        Map<String, Map<String, Object>> logsById = new LinkedHashMap<>();
        for (Object item : asList(local.get("reviewLogs"))) {
            Map<String, Object> log = asMap(item);
            if (log != null) {
                String id = asString(log.get("id"), "");
                if (!id.isEmpty()) logsById.put(id, log);
            }
        }
        for (Object item : asList(incoming.get("reviewLogs"))) {
            Map<String, Object> log = asMap(item);
            if (log != null) {
                String id = asString(log.get("id"), "");
                if (!id.isEmpty()) logsById.put(id, log);
            }
        }
        List<Map<String, Object>> combinedLogs = new ArrayList<>(logsById.values());
        Map<String, Integer> mergedDailyCounts = mergeDailyCounts(
                extractDailyCounts(local.get("dailyReviewCounts")),
                extractDailyCounts(incoming.get("dailyReviewCounts"))
        );
        CompactedHistory compacted = compactReviewHistory(combinedLogs, mergedDailyCounts, now, zone);

        Map<String, Object> merged = new LinkedHashMap<>();
        merged.put("cards", mergedCards);
        merged.put("deletedCards", prunedDeletedCards);
        merged.put("reviewLogs", compacted.reviewLogs);
        merged.put("dailyReviewCounts", compacted.dailyReviewCounts);
        merged.put("settings", null);
        merged.put("serverTimestamp", now.toString());

        persistAtomic(merged, LocalDateTime.ofInstant(now, zone));
        return new ImportResult(changedCount, merged);
    }

    public synchronized ImportResult importSeparatedText(String content) {
        Map<String, Object> local = loadCurrentPayload();
        List<Map<String, Object>> cards = new ArrayList<>();
        Set<String> existingKeys = new HashSet<>();
        for (Object item : asList(local.get("cards"))) {
            Map<String, Object> card = normalizeCard(asMap(item));
            if (card == null) continue;
            cards.add(card);
            String existingKey = duplicateKey(asString(card.get("term"), ""), asString(card.get("language"), "fr"));
            if (!existingKey.isEmpty()) {
                existingKeys.add(existingKey);
            }
        }

        int addedCount = 0;
        String[] lines = content.split("\\r?\\n");
        for (String rawLine : lines) {
            String line = rawLine.trim();
            if (line.isEmpty() || line.startsWith("#")) continue;
            String sep = line.contains("\t") ? "\t" : ";";
            String[] cols = line.split(Pattern.quote(sep), -1);
            if (cols.length < 2) continue;

            String term = toNFC(cols[0]).trim();
            String rawBack = toNFC(cols[1]).trim();
            if (term.isEmpty() || rawBack.isEmpty()) continue;

            String[] backParts = extractEnglishHint(rawBack);
            String translationUA = backParts[0];
            String englishHint = backParts[1];
            String example = (cols.length > 2 && !cols[2].trim().isEmpty()) ? toNFC(cols[2]).trim() : null;

            String lang = "fr";
            if (cols.length > 3 && ("fr".equalsIgnoreCase(cols[3].trim()) || "en".equalsIgnoreCase(cols[3].trim()))) {
                lang = cols[3].trim().toLowerCase(Locale.ROOT);
            } else {
                lang = detectLanguage(term);
            }

            List<String> tags = new ArrayList<>();
            if (cols.length > 4 && !cols[4].trim().isEmpty()) {
                String[] rawTags = cols[4].trim().split("[\\s,]+");
                List<String> filtered = new ArrayList<>();
                for (String token : rawTags) {
                    if (!token.toLowerCase(Locale.ROOT).startsWith("slovo::")) {
                        filtered.add(token.replace('_', ' '));
                    }
                }
                tags = normalizeTags(filtered);
            }

            String key = duplicateKey(term, lang);
            if (!key.isEmpty()) {
                if (existingKeys.contains(key)) continue;
                existingKeys.add(key);
            }

            String nowIso = Instant.now().toString();
            Map<String, Object> card = new LinkedHashMap<>();
            card.put("id", UUID.randomUUID().toString().toUpperCase(Locale.ROOT));
            card.put("term", term);
            card.put("translationUA", translationUA);
            card.put("englishHint", "fr".equals(lang) ? englishHint : null);
            card.put("example", example);
            card.put("alternatives", new ArrayList<String>());
            card.put("tags", tags);
            card.put("language", lang);
            card.put("repetition", 0);
            card.put("intervalDays", 0.0);
            card.put("easeFactor", 2.5);
            card.put("dueDate", nowIso);
            card.put("lastReviewedAt", null);
            card.put("reviewCount", 0);
            card.put("lapseCount", 0);
            card.put("createdAt", nowIso);
            card.put("updatedAt", nowIso);

            cards.add(0, card);
            addedCount++;
        }

        Instant now = Instant.now();
        ZoneId zone = ZoneId.systemDefault();
        Map<String, Object> merged = new LinkedHashMap<>();
        merged.put("cards", cards);
        merged.put("deletedCards", asList(local.get("deletedCards")));
        merged.put("reviewLogs", asList(local.get("reviewLogs")));
        merged.put("dailyReviewCounts", extractDailyCounts(local.get("dailyReviewCounts")));
        merged.put("settings", null);
        merged.put("serverTimestamp", now.toString());

        if (addedCount > 0) {
            persistAtomic(merged, LocalDateTime.ofInstant(now, zone));
        }
        return new ImportResult(addedCount, merged);
    }

    public static LocalDate studyDateForInstant(Instant instant, ZoneId zone) {
        LocalDateTime dateTime = LocalDateTime.ofInstant(instant, zone);
        return dateTime.getHour() < STUDY_DAY_ROLLOVER_HOUR
                ? dateTime.toLocalDate().minusDays(1)
                : dateTime.toLocalDate();
    }

    public static String backupFilenameFor(LocalDateTime dateTime) {
        LocalDate studyDate = dateTime.getHour() < STUDY_DAY_ROLLOVER_HOUR
                ? dateTime.toLocalDate().minusDays(1)
                : dateTime.toLocalDate();
        return "words_" + studyDate.format(DateTimeFormatter.ISO_LOCAL_DATE) + ".json";
    }

    public static String toNFC(String value) {
        if (value == null) return "";
        return Normalizer.normalize(value, Normalizer.Form.NFC);
    }

    public static String normalizeTag(String raw) {
        if (raw == null) return "";
        String cleaned = toNFC(raw).trim().replaceAll("^#+", "").replaceAll("\\s+", " ");
        if (cleaned.isEmpty()) return "";
        String upper = cleaned.toUpperCase(Locale.ROOT);
        if (CEFR_TAGS.contains(upper)) return upper;
        return cleaned.toLowerCase(Locale.ROOT);
    }

    public static List<String> normalizeTags(List<?> rawList) {
        List<String> out = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for (Object item : rawList) {
            String tag = normalizeTag(item == null ? "" : String.valueOf(item));
            if (!tag.isEmpty() && seen.add(tag)) {
                out.add(tag);
            }
        }
        return out;
    }

    // Visible for unit testing
    synchronized void persistAtomic(Map<String, Object> payload, LocalDateTime nowLocal) {
        rotateDailyBackupIfNeeded(nowLocal);
        byte[] bytes = (SlovoJson.stringifyPretty(payload) + "\n").getBytes(StandardCharsets.UTF_8);
        File tmpFile = new File(storageDir, DB_FILENAME + ".tmp");
        try {
            Files.write(tmpFile.toPath(), bytes);
            try {
                Files.move(tmpFile.toPath(), wordsFile.toPath(),
                        StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
            } catch (IOException atomicFallback) {
                Files.move(tmpFile.toPath(), wordsFile.toPath(), StandardCopyOption.REPLACE_EXISTING);
            }
            lastPersistedCardCount = asList(payload.get("cards")).size();
        } catch (IOException e) {
            throw new RuntimeException("Failed to write " + wordsFile.getAbsolutePath(), e);
        }
    }

    private void rotateDailyBackupIfNeeded(LocalDateTime nowLocal) {
        if (lastPersistedCardCount <= 0 || !wordsFile.exists()) {
            return;
        }
        File backupsDir = new File(storageDir, BACKUPS_DIR);
        if (!backupsDir.exists()) {
            backupsDir.mkdirs();
        }
        File todayFile = new File(backupsDir, backupFilenameFor(nowLocal));
        if (!todayFile.exists()) {
            try {
                Files.copy(wordsFile.toPath(), todayFile.toPath());
            } catch (IOException ignored) {
                // Keep saving primary database even if backup copy fails
            }
        }
        String[] list = backupsDir.list();
        if (list == null) return;
        List<String> matching = new ArrayList<>();
        for (String name : list) {
            if (BACKUP_FILE_PATTERN.matcher(name).matches()) {
                matching.add(name);
            }
        }
        Collections.sort(matching);
        int removeCount = matching.size() - MAX_DAILY_BACKUPS;
        for (int i = 0; i < removeCount; i++) {
            new File(backupsDir, matching.get(i)).delete();
        }
    }

    private Map<String, Object> loadCurrentPayload() {
        return loadCurrentPayloadOrRecover();
    }

    private Map<String, Object> loadCurrentPayloadOrRecover() {
        if (!wordsFile.exists()) {
            unrecoveredCorruptPrimary = false;
            return emptyPayload();
        }
        String raw;
        try {
            raw = readUtf8(wordsFile);
        } catch (Exception e) {
            unrecoveredCorruptPrimary = true;
            return emptyPayload();
        }
        if (raw == null || raw.trim().isEmpty()) {
            unrecoveredCorruptPrimary = false;
            return emptyPayload();
        }
        try {
            Map<String, Object> parsed = parsePayloadOrEmpty(raw);
            unrecoveredCorruptPrimary = false;
            return parsed;
        } catch (Exception primaryError) {
            quarantineCorruptFile(wordsFile, raw);
            File backupsDir = new File(storageDir, BACKUPS_DIR);
            String[] list = backupsDir.list();
            if (list != null) {
                List<String> matching = new ArrayList<>();
                for (String name : list) {
                    if (BACKUP_FILE_PATTERN.matcher(name).matches()) {
                        matching.add(name);
                    }
                }
                Collections.sort(matching, Collections.reverseOrder());
                for (String name : matching) {
                    try {
                        Map<String, Object> recovered = parsePayloadOrEmpty(readUtf8(new File(backupsDir, name)));
                        unrecoveredCorruptPrimary = false;
                        return recovered;
                    } catch (Exception ignored) {
                        // Try older backup
                    }
                }
            }
            unrecoveredCorruptPrimary = true;
            return emptyPayload();
        }
    }

    private void quarantineCorruptFile(File sourceFile, String rawContent) {
        try {
            byte[] bytes = rawContent.getBytes(StandardCharsets.UTF_8);
            File[] existing = storageDir.listFiles();
            if (existing != null) {
                for (File f : existing) {
                    String name = f.getName();
                    if (name.startsWith("words.corrupt_") && name.endsWith(".json") && f.length() == bytes.length) {
                        if (Arrays.equals(Files.readAllBytes(f.toPath()), bytes)) {
                            return;
                        }
                    }
                }
            }
            File quarantine = new File(storageDir, "words.corrupt_" + Instant.now().getEpochSecond() + ".json");
            Files.write(quarantine.toPath(), bytes);
        } catch (IOException ignored) {
            // Keep original wordsFile untouched even if quarantine write fails
        }
    }

    private static boolean isCardPreferred(Map<String, Object> candidate, Map<String, Object> existing) {
        int candRev = asInt(candidate.get("reviewCount"), 0);
        int existRev = asInt(existing.get("reviewCount"), 0);
        if (candRev != existRev) {
            return candRev > existRev;
        }
        Instant candTs = parseInstantSafe(asString(candidate.get("updatedAt"), ""));
        Instant existTs = parseInstantSafe(asString(existing.get("updatedAt"), ""));
        return candTs.isAfter(existTs);
    }

    private List<Map<String, Object>> deduplicateCards(List<?> rawList, Set<String> activeDeletedIds) {
        Map<String, Map<String, Object>> byKey = new LinkedHashMap<>();
        for (Object item : rawList) {
            Map<String, Object> c = normalizeCard(asMap(item));
            if (c == null) continue;
            String id = asString(c.get("id"), "");
            if (activeDeletedIds != null && activeDeletedIds.contains(id)) continue;
            String key = duplicateKey(asString(c.get("term"), ""), asString(c.get("language"), "fr"));
            String mapKey = key.isEmpty() ? ("__id__::" + id) : key;
            Map<String, Object> existing = byKey.get(mapKey);
            if (existing == null || isCardPreferred(c, existing)) {
                byKey.put(mapKey, c);
            }
        }
        return new ArrayList<>(byKey.values());
    }

    private Map<String, Object> parsePayloadOrEmpty(String rawJson) {
        if (rawJson == null || rawJson.trim().isEmpty()) {
            return emptyPayload();
        }
        Object parsed = SlovoJson.parse(rawJson);
        Map<String, Object> result = emptyPayload();
        if (parsed instanceof List) {
            result.put("cards", deduplicateCards((List<?>) parsed, null));
            return result;
        }
        Map<String, Object> obj = asMap(parsed);
        if (obj == null) {
            throw new IllegalArgumentException("Очікувався JSON-об'єкт або масив карток");
        }
        Instant now = Instant.now();
        ZoneId zone = ZoneId.systemDefault();
        String serverTsRaw = asString(obj.get("serverTimestamp"), now.toString());
        Instant serverTimestamp = parseInstantSafe(serverTsRaw);
        if (serverTimestamp.equals(Instant.EPOCH)) {
            serverTimestamp = now;
        }

        Map<String, Instant> tombstones = extractDeletedCardsMap(obj, serverTimestamp);
        List<Map<String, Object>> prunedDeletedCards = pruneAndFormatDeletedCards(tombstones, now);
        Set<String> activeDeletedIds = new LinkedHashSet<>();
        for (Map<String, Object> rec : prunedDeletedCards) {
            activeDeletedIds.add(asString(rec.get("id"), ""));
        }

        List<Map<String, Object>> normalizedCards = deduplicateCards(asList(obj.get("cards")), activeDeletedIds);

        Map<String, Map<String, Object>> logsById = new LinkedHashMap<>();
        for (Object item : asList(obj.get("reviewLogs"))) {
            Map<String, Object> log = asMap(item);
            if (log == null) continue;
            String logId = asString(log.get("id"), "").trim();
            if (logId.isEmpty()) {
                logId = asString(log.get("cardId"), "") + "::" + asString(log.get("timestamp"), "");
            }
            logsById.put(logId, log);
        }
        Map<String, Integer> rawDailyCounts = extractDailyCounts(obj.get("dailyReviewCounts"));
        CompactedHistory compacted = compactReviewHistory(new ArrayList<>(logsById.values()), rawDailyCounts, now, zone);

        result.put("cards", normalizedCards);
        result.put("deletedCards", prunedDeletedCards);
        result.put("reviewLogs", compacted.reviewLogs);
        result.put("dailyReviewCounts", compacted.dailyReviewCounts);
        result.put("settings", null);
        result.put("serverTimestamp", serverTimestamp.toString());
        return result;
    }

    private Map<String, Object> normalizeCard(Map<String, Object> raw) {
        if (raw == null) return null;
        String term = toNFC(asString(raw.get("term"), "")).trim();
        String ua = toNFC(asString(raw.get("translationUA"), "")).trim();
        if (term.isEmpty() || ua.isEmpty()) return null;

        String nowIso = Instant.now().toString();
        String id = asString(raw.get("id"), "").trim().replaceAll("[^a-zA-Z0-9_.:-]", "");
        if (id.isEmpty()) id = UUID.randomUUID().toString().toUpperCase(Locale.ROOT);

        String lang = asString(raw.get("language"), "fr").toLowerCase(Locale.ROOT);
        if (!"fr".equals(lang) && !"en".equals(lang)) lang = "fr";

        String enHint = asStringNullable(raw.get("englishHint"));
        if (enHint != null) {
            enHint = toNFC(enHint).trim();
            if (enHint.isEmpty() || !"fr".equals(lang)) enHint = null;
        }
        String example = asStringNullable(raw.get("example"));
        if (example != null) {
            example = toNFC(example).trim();
            if (example.isEmpty()) example = null;
        }

        List<String> alternatives = new ArrayList<>();
        for (Object alt : asList(raw.get("alternatives"))) {
            String clean = toNFC(asString(alt, "")).trim();
            if (!clean.isEmpty()) alternatives.add(clean);
        }

        String createdAt = asString(raw.get("createdAt"), nowIso);
        String lastReviewedAt = asStringNullable(raw.get("lastReviewedAt"));
        String updatedAt = asStringNullable(raw.get("updatedAt"));
        if (updatedAt == null || updatedAt.trim().isEmpty()) {
            updatedAt = lastReviewedAt != null ? lastReviewedAt : createdAt;
        }

        Map<String, Object> card = new LinkedHashMap<>();
        card.put("id", id);
        card.put("term", term);
        card.put("translationUA", ua);
        card.put("englishHint", enHint);
        card.put("example", example);
        card.put("alternatives", alternatives);
        card.put("tags", normalizeTags(asList(raw.get("tags"))));
        card.put("language", lang);
        card.put("repetition", asInt(raw.get("repetition"), 0));
        card.put("intervalDays", asDouble(raw.get("intervalDays"), 0.0));
        card.put("easeFactor", asDouble(raw.get("easeFactor"), 2.5));
        card.put("dueDate", asString(raw.get("dueDate"), createdAt));
        card.put("lastReviewedAt", lastReviewedAt);
        card.put("reviewCount", asInt(raw.get("reviewCount"), 0));
        card.put("lapseCount", asInt(raw.get("lapseCount"), 0));
        card.put("createdAt", createdAt);
        card.put("updatedAt", updatedAt);
        return card;
    }

    private static final class CompactedHistory {
        final List<Map<String, Object>> reviewLogs;
        final Map<String, Integer> dailyReviewCounts;

        CompactedHistory(List<Map<String, Object>> reviewLogs, Map<String, Integer> dailyReviewCounts) {
            this.reviewLogs = reviewLogs;
            this.dailyReviewCounts = dailyReviewCounts;
        }
    }

    private static Map<String, Instant> extractDeletedCardsMap(Map<String, Object> obj, Instant fallbackTimestamp) {
        Map<String, Instant> out = new LinkedHashMap<>();
        if (obj == null) return out;
        for (Object item : asList(obj.get("deletedCards"))) {
            Map<String, Object> rec = asMap(item);
            if (rec == null) continue;
            String id = asString(rec.get("id"), "").trim();
            if (id.isEmpty()) continue;
            Instant deletedAt = parseInstantSafe(asString(rec.get("deletedAt"), ""));
            if (deletedAt.equals(Instant.EPOCH)) deletedAt = fallbackTimestamp;
            Instant existing = out.get(id);
            if (existing == null || deletedAt.isAfter(existing)) {
                out.put(id, deletedAt);
            }
        }
        for (Object item : asList(obj.get("deletedCardIDs"))) {
            String id = asString(item, "").trim();
            if (id.isEmpty() || out.containsKey(id)) continue;
            out.put(id, fallbackTimestamp);
        }
        return out;
    }

    private static Map<String, Instant> mergeTombstoneMaps(Map<String, Instant> a, Map<String, Instant> b) {
        Map<String, Instant> out = new LinkedHashMap<>(a);
        for (Map.Entry<String, Instant> entry : b.entrySet()) {
            Instant existing = out.get(entry.getKey());
            if (existing == null || entry.getValue().isAfter(existing)) {
                out.put(entry.getKey(), entry.getValue());
            }
        }
        return out;
    }

    private static List<Map<String, Object>> pruneAndFormatDeletedCards(Map<String, Instant> tombstones, Instant now) {
        Instant cutoff = now.minusSeconds((long) TOMBSTONE_RETENTION_DAYS * 86_400L);
        List<Map.Entry<String, Instant>> active = new ArrayList<>();
        for (Map.Entry<String, Instant> entry : tombstones.entrySet()) {
            if (!entry.getValue().isBefore(cutoff)) {
                active.add(entry);
            }
        }
        active.sort((x, y) -> {
            int cmp = y.getValue().compareTo(x.getValue());
            if (cmp != 0) return cmp;
            return x.getKey().compareTo(y.getKey());
        });
        if (active.size() > MAX_TOMBSTONES) {
            active = active.subList(0, MAX_TOMBSTONES);
        }
        List<Map<String, Object>> formatted = new ArrayList<>(active.size());
        for (Map.Entry<String, Instant> entry : active) {
            Map<String, Object> rec = new LinkedHashMap<>();
            rec.put("id", entry.getKey());
            rec.put("deletedAt", entry.getValue().toString());
            formatted.add(rec);
        }
        return formatted;
    }

    private static Map<String, Integer> extractDailyCounts(Object raw) {
        Map<String, Integer> out = new TreeMap<>();
        Map<String, Object> map = asMap(raw);
        if (map == null) return out;
        for (Map.Entry<String, Object> entry : map.entrySet()) {
            String key = entry.getKey() == null ? "" : entry.getKey().trim();
            int count = asInt(entry.getValue(), 0);
            if (!key.isEmpty() && count > 0) {
                out.put(key, count);
            }
        }
        return out;
    }

    private static Map<String, Integer> mergeDailyCounts(Map<String, Integer> a, Map<String, Integer> b) {
        Map<String, Integer> out = new TreeMap<>(a);
        for (Map.Entry<String, Integer> entry : b.entrySet()) {
            if (entry.getValue() > 0) {
                out.merge(entry.getKey(), entry.getValue(), Math::max);
            }
        }
        return out;
    }

    private static CompactedHistory compactReviewHistory(
            List<Map<String, Object>> logs,
            Map<String, Integer> existingDailyCounts,
            Instant now,
            ZoneId zone
    ) {
        LocalDate cutoffDay = studyDateForInstant(now, zone).minusDays(REVIEW_LOG_RETENTION_DAYS);
        Map<String, Integer> oldCounts = new TreeMap<>();
        List<Map<String, Object>> keptLogs = new ArrayList<>();
        for (Map<String, Object> log : logs) {
            Instant ts = parseInstantSafe(asString(log.get("timestamp"), ""));
            if (ts.equals(Instant.EPOCH)) continue;
            LocalDate studyDay = studyDateForInstant(ts, zone);
            if (studyDay.isBefore(cutoffDay)) {
                String dayKey = studyDay.format(DateTimeFormatter.ISO_LOCAL_DATE);
                oldCounts.merge(dayKey, 1, Integer::sum);
            } else {
                keptLogs.add(log);
            }
        }
        keptLogs.sort(Comparator.comparing(a -> parseInstantSafe(asString(a.get("timestamp"), ""))));
        Map<String, Integer> mergedDaily = mergeDailyCounts(existingDailyCounts, oldCounts);
        return new CompactedHistory(keptLogs, mergedDaily);
    }

    private static Map<String, Object> emptyPayload() {
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("cards", new ArrayList<>());
        map.put("deletedCards", new ArrayList<>());
        map.put("reviewLogs", new ArrayList<>());
        map.put("dailyReviewCounts", new TreeMap<String, Integer>());
        map.put("settings", null);
        map.put("serverTimestamp", Instant.now().toString());
        return map;
    }

    private static String[] extractEnglishHint(String rawBack) {
        Matcher matcher = EN_HINT_SUFFIX_PATTERN.matcher(rawBack);
        if (!matcher.find()) {
            return new String[]{rawBack.trim(), null};
        }
        String hint = matcher.group(1) == null ? null : matcher.group(1).trim();
        if (hint != null && hint.isEmpty()) hint = null;
        String ua = rawBack.substring(0, matcher.start()).trim();
        return new String[]{ua, hint};
    }

    private static String detectLanguage(String text) {
        String clean = toNFC(text).trim();
        if (FRENCH_DIACRITICS_PATTERN.matcher(clean).find()) {
            return "fr";
        }
        String lower = clean.toLowerCase(Locale.ROOT).replace('’', '\'');
        for (String prefix : FRENCH_PREFIXES) {
            if (lower.startsWith(prefix)) return "fr";
        }
        if (lower.startsWith("to ") || lower.startsWith("the ")
                || lower.contains("th") || lower.contains("sh") || lower.contains("wh")
                || lower.contains("ght") || lower.endsWith("ing") || lower.contains("oo")
                || lower.contains("ee") || lower.contains("w") || lower.contains("k")) {
            return "en";
        }
        return "fr";
    }

    @SuppressWarnings("unchecked")
    static String extractMyMemoryTranslation(String jsonBody) {
        if (jsonBody == null || jsonBody.trim().isEmpty()) return null;
        Object parsed;
        try {
            parsed = SlovoJson.parse(jsonBody);
        } catch (Exception e) {
            return null;
        }
        if (!(parsed instanceof Map)) return null;
        Map<String, Object> root = (Map<String, Object>) parsed;
        Object status = root.get("responseStatus");
        if (status instanceof Number) {
            if (((Number) status).intValue() != 200) return null;
        } else if (status instanceof String) {
            if (!"200".equals(((String) status).trim())) return null;
        }
        if (Boolean.TRUE.equals(root.get("quotaFinished"))) {
            return null;
        }
        if (!(root.get("responseData") instanceof Map)) return null;
        Map<String, Object> data = (Map<String, Object>) root.get("responseData");
        Object translated = data.get("translatedText");
        if (!(translated instanceof String)) return null;
        String clean = ((String) translated).trim();
        if (clean.isEmpty()) return null;
        String upper = clean.toUpperCase(Locale.ROOT);
        if (upper.startsWith("MYMEMORY WARNING")
                || upper.startsWith("INVALID LANGUAGE PAIR")
                || upper.contains("PLEASE SELECT TWO DISTINCT LANGUAGES")) {
            return null;
        }
        return clean;
    }

    private static String normalizeComparableTerm(String term) {
        String cleaned = toNFC(term)
                .replace('’', '\'')
                .replace('‘', '\'')
                .replace('ʼ', '\'')
                .replace('`', '\'')
                .trim()
                .replaceAll("(?i)(?:\\s+\\([^)]*\\)|^\\([^)]*\\)|\\((?:m|f|masc|fem|fém|pl)\\.?\\))\\s*$", "")
                .replaceAll("[.,!?;:\"“”„«»…¡¿()\\[\\]\\-–—]", " ");
        List<String> tokens = new ArrayList<>();
        for (String part : cleaned.split("\\s+")) {
            String t = part.replaceAll("^'+|'+$", "");
            if (!t.isEmpty()) {
                tokens.add(t);
            }
        }
        return String.join(" ", tokens).toLowerCase(Locale.ROOT);
    }

    private static String duplicateKey(String term, String lang) {
        String norm = normalizeComparableTerm(term);
        if (norm.isEmpty()) return "";
        return lang + "::" + norm;
    }

    private static String sanitizeTsvField(String value) {
        return value.replace('\t', ' ').replace("\r\n", " ").replace('\n', ' ').trim();
    }

    private static Instant parseInstantSafe(String iso) {
        if (iso == null || iso.trim().isEmpty()) return Instant.EPOCH;
        try {
            return Instant.parse(iso.trim());
        } catch (Exception e) {
            return Instant.EPOCH;
        }
    }

    private static String readUtf8(File file) throws IOException {
        return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> asMap(Object obj) {
        return obj instanceof Map ? (Map<String, Object>) obj : null;
    }

    private static List<Object> asList(Object obj) {
        return obj instanceof List ? new ArrayList<>((List<?>) obj) : new ArrayList<>();
    }

    private static String asString(Object obj, String fallback) {
        return obj == null ? fallback : String.valueOf(obj);
    }

    private static String asStringNullable(Object obj) {
        return obj == null ? null : String.valueOf(obj);
    }

    private static int asInt(Object obj, int fallback) {
        if (obj instanceof Number) return ((Number) obj).intValue();
        try {
            return obj == null ? fallback : Integer.parseInt(String.valueOf(obj));
        } catch (NumberFormatException e) {
            return fallback;
        }
    }

    private static double asDouble(Object obj, double fallback) {
        if (obj instanceof Number) return ((Number) obj).doubleValue();
        try {
            return obj == null ? fallback : Double.parseDouble(String.valueOf(obj));
        } catch (NumberFormatException e) {
            return fallback;
        }
    }
}
