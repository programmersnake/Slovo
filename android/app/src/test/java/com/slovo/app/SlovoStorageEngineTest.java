package com.slovo.app;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.time.temporal.ChronoUnit;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/**
 * Pure JVM test runner for SlovoJson and SlovoStorageEngine (no JUnit/Android dependencies).
 */
public final class SlovoStorageEngineTest {
    public static void main(String[] args) throws Exception {
        testJsonRoundTrip();
        testStorageTagsNfcAndRollingBackups();
        testJsonMergeAndLegacyArray();
        testDuplicateWordDeduplication();
        testTombstoneTtlAndReviewLogCompaction();
        testSecurityAndIntegrityFixes();
        testAnkiTsvRoundTrip();
        System.out.println("ALL ANDROID JAVA TESTS PASSED");
    }

    @SuppressWarnings("unchecked")
    private static void testJsonRoundTrip() {
        String sample = "{\"emoji\":\"🇫🇷\",\"quote\":\"a\\\"b\\\\c\",\"term\":\"l'écureuil\",\"ua\":\"білка ($&)\",\"n\":1.5,\"arr\":[1,true,null]}";
        Map<String, Object> parsed = (Map<String, Object>) SlovoJson.parse(sample);
        assertEqual("🇫🇷", parsed.get("emoji"), "Emoji must survive JSON round-trip");
        assertEqual("a\"b\\c", parsed.get("quote"), "Escaped quotes/backslashes");
        assertEqual("білка ($&)", parsed.get("ua"), "Cyrillic and $& literal");
        String reserialized = SlovoJson.stringifyCompact(parsed);
        Map<String, Object> reparsed = (Map<String, Object>) SlovoJson.parse(reserialized);
        assertEqual(parsed.get("term"), reparsed.get("term"), "Term round-trip");
        System.out.println("✓ SlovoJson round-trip passed");
    }

    @SuppressWarnings("unchecked")
    private static void testStorageTagsNfcAndRollingBackups() throws Exception {
        File dir = Files.createTempDirectory("slovo-android-test-bk-").toFile();
        try {
            SlovoStorageEngine engine = new SlovoStorageEngine(dir);
            Map<String, Object> empty = (Map<String, Object>) SlovoJson.parse(engine.readDatabaseJson());
            assertEqual(0, ((List<?>) empty.get("cards")).size(), "Initial DB should be empty");

            // Save NFD café + messy tags
            String nfdCafe = "cafe\u0301";
            String firstSave = "{\"cards\":[{\"id\":\"C1\",\"term\":\"" + nfdCafe + "\",\"translationUA\":\"кава\",\"language\":\"fr\",\"tags\":[\"#a1\",\"Colors\",\"colors\"],\"createdAt\":\"2026-12-18T10:00:00Z\",\"updatedAt\":\"2026-12-18T10:00:00Z\"}]}";
            assertTrue(engine.saveFromUiJson(firstSave), "First save must succeed");

            Map<String, Object> afterFirst = (Map<String, Object>) SlovoJson.parse(engine.readDatabaseJson());
            Map<String, Object> card = (Map<String, Object>) ((List<?>) afterFirst.get("cards")).get(0);
            assertEqual("caf\u00E9", card.get("term"), "Term must be normalized to NFC");
            assertEqual(Arrays.asList("A1", "colors"), card.get("tags"), "Tags must be normalized");
            assertTrue(afterFirst.get("settings") == null, "Android must always persist settings: null");

            // Seed 6 older backup files and trigger daily backup rotation (max 5)
            File backupsDir = new File(dir, "backups");
            backupsDir.mkdirs();
            for (int d = 1; d <= 6; d++) {
                Files.write(new File(backupsDir, String.format("words_2026-11-%02d.json", d)).toPath(),
                        "{}".getBytes(StandardCharsets.UTF_8));
            }
            LocalDateTime today = LocalDateTime.of(2026, 12, 19, 12, 0);
            String todayName = SlovoStorageEngine.backupFilenameFor(today);
            assertEqual("words_2026-12-19.json", todayName, "Daytime backup filename");
            assertEqual("words_2026-12-18.json",
                    SlovoStorageEngine.backupFilenameFor(LocalDateTime.of(2026, 12, 19, 2, 30)),
                    "02:30 AM belongs to previous study day");

            Map<String, Object> twoCards = (Map<String, Object>) SlovoJson.parse(
                    "{\"cards\":["
                            + "{\"id\":\"C1\",\"term\":\"café\",\"translationUA\":\"кава\",\"language\":\"fr\",\"updatedAt\":\"2026-12-19T12:00:00Z\"},"
                            + "{\"id\":\"C2\",\"term\":\"bleu\",\"translationUA\":\"синій\",\"language\":\"fr\",\"updatedAt\":\"2026-12-19T12:00:00Z\"}"
                            + "]}");
            engine.persistAtomic(twoCards, today);

            String[] files = backupsDir.list();
            assertTrue(files != null && files.length == 5, "backups/ must be pruned to strictly 5 files");
            Arrays.sort(files);
            assertEqual(todayName, files[files.length - 1], "Today's backup must exist");
            String snap = new String(Files.readAllBytes(new File(backupsDir, todayName).toPath()), StandardCharsets.UTF_8);
            Map<String, Object> snapObj = (Map<String, Object>) SlovoJson.parse(snap);
            assertEqual(1, ((List<?>) snapObj.get("cards")).size(), "Daily backup must preserve pre-edit 1-card snapshot");

            // Same-day second write must not overwrite morning snapshot
            engine.persistAtomic((Map<String, Object>) SlovoJson.parse("{\"cards\":[]}"), today);
            String snap2 = new String(Files.readAllBytes(new File(backupsDir, todayName).toPath()), StandardCharsets.UTF_8);
            Map<String, Object> snapObj2 = (Map<String, Object>) SlovoJson.parse(snap2);
            assertEqual(1, ((List<?>) snapObj2.get("cards")).size(), "Morning snapshot must stay untouched");
            System.out.println("✓ SlovoStorageEngine NFC, tags & 5-day rolling backups passed");
        } finally {
            deleteRecursive(dir);
        }
    }

    @SuppressWarnings("unchecked")
    private static void testJsonMergeAndLegacyArray() throws Exception {
        File dir = Files.createTempDirectory("slovo-android-test-merge-").toFile();
        try {
            SlovoStorageEngine engine = new SlovoStorageEngine(dir);
            String localJson = "{"
                    + "\"cards\":["
                    + "{\"id\":\"A\",\"term\":\"bonjour\",\"translationUA\":\"привіт\",\"language\":\"fr\",\"createdAt\":\"2026-12-10T10:00:00Z\",\"updatedAt\":\"2026-12-10T10:00:00Z\"},"
                    + "{\"id\":\"B\",\"term\":\"obsolete\",\"translationUA\":\"старе\",\"language\":\"en\",\"createdAt\":\"2026-12-10T10:00:00Z\",\"updatedAt\":\"2026-12-10T10:00:00Z\"}"
                    + "]}";
            engine.saveFromUiJson(localJson);

            // Incoming payload updates A (fractional ISO-8601 newer), deletes B, adds C
            String incoming = "{"
                    + "\"cards\":["
                    + "{\"id\":\"A\",\"term\":\"bonjour\",\"translationUA\":\"добрий день\",\"language\":\"fr\",\"createdAt\":\"2026-12-10T10:00:00Z\",\"updatedAt\":\"2026-12-15T10:00:00.250Z\"},"
                    + "{\"id\":\"C\",\"term\":\"merci\",\"translationUA\":\"дякую\",\"language\":\"fr\",\"createdAt\":\"2026-12-15T11:00:00Z\",\"updatedAt\":\"2026-12-15T11:00:00Z\"}"
                    + "],\"deletedCardIDs\":[\"B\"]}";
            SlovoStorageEngine.ImportResult res = engine.importContent(incoming, "words.json");
            assertEqual(2, res.changedCount, "1 updated + 1 added = 2 changed");
            List<Object> cards = (List<Object>) res.mergedPayload.get("cards");
            assertEqual(2, cards.size(), "Tombstoned card B must stay deleted");

            // Legacy bare array import
            String legacyArr = "[{\"id\":\"D\",\"term\":\"ubiquitous\",\"translationUA\":\"всюдисущий\",\"language\":\"en\"}]";
            SlovoStorageEngine.ImportResult res2 = engine.importContent(legacyArr, "legacy.json");
            assertEqual(1, res2.changedCount, "Legacy array should import 1 card");
            assertEqual(3, ((List<?>) res2.mergedPayload.get("cards")).size(), "Total cards should be 3");
            System.out.println("✓ Non-destructive JSON LWW merge & legacy array import passed");
        } finally {
            deleteRecursive(dir);
        }
    }

    @SuppressWarnings("unchecked")
    private static void testDuplicateWordDeduplication() throws Exception {
        File dir = Files.createTempDirectory("slovo-android-test-dup-").toFile();
        try {
            SlovoStorageEngine engine = new SlovoStorageEngine(dir);
            String payloadWithDuplicates = "{"
                    + "\"cards\":["
                    + "{\"id\":\"E1\",\"term\":\"happy\",\"translationUA\":\"щасливий\",\"language\":\"en\",\"createdAt\":\"2026-12-10T10:00:00Z\",\"updatedAt\":\"2026-12-10T10:00:00Z\"},"
                    + "{\"id\":\"E2\",\"term\":\"  HAPPY \",\"translationUA\":\"радісний\",\"language\":\"en\",\"createdAt\":\"2026-12-11T10:00:00Z\",\"updatedAt\":\"2026-12-11T10:00:00Z\"},"
                    + "{\"id\":\"F1\",\"term\":\"happy\",\"translationUA\":\"щасливий (FR)\",\"language\":\"fr\",\"createdAt\":\"2026-12-12T10:00:00Z\",\"updatedAt\":\"2026-12-12T10:00:00Z\"}"
                    + "]}";
            assertTrue(engine.saveFromUiJson(payloadWithDuplicates), "Save with duplicates must succeed");
            Map<String, Object> loaded = (Map<String, Object>) SlovoJson.parse(engine.readDatabaseJson());
            List<Object> cards = (List<Object>) loaded.get("cards");
            assertEqual(2, cards.size(), "Duplicate EN term must be deduplicated while keeping FR term separate");

            // Importing a newer card with a different UUID but same normalized term+language must merge in place
            String incomingSameTerm = "{"
                    + "\"cards\":["
                    + "{\"id\":\"E99\",\"term\":\"Happy\",\"translationUA\":\"щасливий, радісний\",\"language\":\"en\",\"createdAt\":\"2026-12-15T10:00:00Z\",\"updatedAt\":\"2026-12-15T10:00:00Z\"}"
                    + "]}";
            SlovoStorageEngine.ImportResult merged = engine.importContent(incomingSameTerm, "words.json");
            List<Object> afterMerge = (List<Object>) merged.mergedPayload.get("cards");
            assertEqual(2, afterMerge.size(), "Importing same normalized term+language with new UUID must not create duplicate");

            String incomingPunctuation = "{"
                    + "\"cards\":["
                    + "{\"id\":\"Q1\",\"term\":\"Where is the restroom?\",\"translationUA\":\"Де тут туалет?\",\"language\":\"en\",\"createdAt\":\"2026-12-16T10:00:00Z\",\"updatedAt\":\"2026-12-16T10:00:00Z\"},"
                    + "{\"id\":\"Q2\",\"term\":\"where is the restroom\",\"translationUA\":\"Де туалет?\",\"language\":\"en\",\"createdAt\":\"2026-12-17T10:00:00Z\",\"updatedAt\":\"2026-12-17T10:00:00Z\"}"
                    + "]}";
            SlovoStorageEngine.ImportResult punctMerged = engine.importContent(incomingPunctuation, "words.json");
            List<Object> afterPunct = (List<Object>) punctMerged.mergedPayload.get("cards");
            assertEqual(3, afterPunct.size(), "Punctuation differences must deduplicate on Android import");
            System.out.println("✓ Duplicate word deduplication tests passed");
        } finally {
            deleteRecursive(dir);
        }
    }

    private static void testAnkiTsvRoundTrip() throws Exception {
        File dir1 = Files.createTempDirectory("slovo-android-tsv-1-").toFile();
        File dir2 = Files.createTempDirectory("slovo-android-tsv-2-").toFile();
        try {
            SlovoStorageEngine e1 = new SlovoStorageEngine(dir1);
            e1.saveFromUiJson("{\"cards\":[{\"id\":\"T1\",\"term\":\"l'écureuil\",\"translationUA\":\"білка\",\"englishHint\":\"squirrel\",\"example\":\"Un écureuil roux\",\"tags\":[\"A1\",\"animals\"],\"language\":\"fr\"}]}");
            String tsv = e1.exportAnkiTsv();
            assertTrue(tsv.contains("#separator:tab"), "TSV header missing");
            assertTrue(tsv.contains("білка [EN: squirrel]"), "FR EN-hint missing");
            assertTrue(tsv.contains("slovo::fr A1 animals"), "TSV tags missing");

            SlovoStorageEngine e2 = new SlovoStorageEngine(dir2);
            SlovoStorageEngine.ImportResult imported = e2.importContent(tsv, "slovo-anki-export.tsv");
            assertEqual(1, imported.changedCount, "Should import 1 card from TSV");
            SlovoStorageEngine.ImportResult dup = e2.importContent(tsv, "slovo-anki-export.tsv");
            assertEqual(0, dup.changedCount, "Re-importing duplicate TSV must add 0");
            System.out.println("✓ Anki TSV export/import round-trip passed");
        } finally {
            deleteRecursive(dir1);
            deleteRecursive(dir2);
        }
    }

    @SuppressWarnings("unchecked")
    private static void testTombstoneTtlAndReviewLogCompaction() throws Exception {
        File dir = Files.createTempDirectory("slovo-android-test-compact-").toFile();
        try {
            SlovoStorageEngine engine = new SlovoStorageEngine(dir);
            Instant now = Instant.now();
            ZoneId zone = ZoneId.systemDefault();
            LocalDate todayStudy = SlovoStorageEngine.studyDateForInstant(now, zone);
            Instant oldDeletedAt = now.minus(95, ChronoUnit.DAYS);
            Instant recentDeletedAt = now.minus(5, ChronoUnit.DAYS);
            Instant oldLog1 = todayStudy.minusDays(16).atTime(12, 0).atZone(zone).toInstant();
            Instant oldLog2 = oldLog1.plusSeconds(120);
            Instant recentLog = todayStudy.minusDays(2).atTime(12, 0).atZone(zone).toInstant();
            String oldDayKey = todayStudy.minusDays(16).format(DateTimeFormatter.ISO_LOCAL_DATE);

            String raw = "{"
                    + "\"cards\":["
                    + "{\"id\":\"KEEP\",\"term\":\"bonjour\",\"translationUA\":\"привіт\",\"language\":\"fr\",\"createdAt\":\"" + recentDeletedAt + "\",\"updatedAt\":\"" + recentDeletedAt + "\"},"
                    + "{\"id\":\"DEL_RECENT\",\"term\":\"ancien\",\"translationUA\":\"старе\",\"language\":\"fr\",\"createdAt\":\"" + recentDeletedAt + "\",\"updatedAt\":\"" + recentDeletedAt + "\"},"
                    + "{\"id\":\"DEL_EXPIRED\",\"term\":\"ressuscite\",\"translationUA\":\"відновлене\",\"language\":\"fr\",\"createdAt\":\"" + recentDeletedAt + "\",\"updatedAt\":\"" + recentDeletedAt + "\"}"
                    + "],"
                    + "\"deletedCards\":["
                    + "{\"id\":\"DEL_EXPIRED\",\"deletedAt\":\"" + oldDeletedAt + "\"}"
                    + "],"
                    + "\"deletedCardIDs\":[\"DEL_RECENT\"],"
                    + "\"reviewLogs\":["
                    + "{\"id\":\"L1\",\"cardId\":\"KEEP\",\"timestamp\":\"" + oldLog1 + "\",\"grade\":3,\"mode\":\"flashcard\"},"
                    + "{\"id\":\"L2\",\"cardId\":\"KEEP\",\"timestamp\":\"" + oldLog2 + "\",\"grade\":4,\"mode\":\"flashcard\"},"
                    + "{\"id\":\"L3\",\"cardId\":\"KEEP\",\"timestamp\":\"" + recentLog + "\",\"grade\":3,\"mode\":\"flashcard\"}"
                    + "],"
                    + "\"serverTimestamp\":\"" + recentDeletedAt + "\""
                    + "}";

            assertTrue(engine.saveFromUiJson(raw), "Saving legacy+new payload must succeed");
            String persistedRaw = engine.readDatabaseJson();
            assertTrue(!persistedRaw.contains("\"deletedCardIDs\""), "Serialized JSON must never emit legacy deletedCardIDs");
            Map<String, Object> parsed = (Map<String, Object>) SlovoJson.parse(persistedRaw);
            List<Object> cards = (List<Object>) parsed.get("cards");
            assertEqual(2, cards.size(), "KEEP and DEL_EXPIRED (>90d TTL) remain; DEL_RECENT filtered out");

            List<Object> deletedCards = (List<Object>) parsed.get("deletedCards");
            assertEqual(1, deletedCards.size(), "Only active <90d tombstone DEL_RECENT must remain");
            Map<String, Object> rec = (Map<String, Object>) deletedCards.get(0);
            assertEqual("DEL_RECENT", rec.get("id"), "Legacy deletedCardIDs entry must migrate into deletedCards");

            List<Object> logs = (List<Object>) parsed.get("reviewLogs");
            assertEqual(1, logs.size(), "Only reviewLog within 14 study days must remain");
            Map<String, Object> daily = (Map<String, Object>) parsed.get("dailyReviewCounts");
            assertEqual(2, ((Number) daily.get(oldDayKey)).intValue(), "Two logs from day -16 must compact to 2");

            // Idempotent re-import of uncompacted logs must NOT double-count
            String reimport = "{"
                    + "\"cards\":[],"
                    + "\"reviewLogs\":["
                    + "{\"id\":\"L1\",\"cardId\":\"KEEP\",\"timestamp\":\"" + oldLog1 + "\",\"grade\":3,\"mode\":\"flashcard\"},"
                    + "{\"id\":\"L2\",\"cardId\":\"KEEP\",\"timestamp\":\"" + oldLog2 + "\",\"grade\":4,\"mode\":\"flashcard\"}"
                    + "]}";
            SlovoStorageEngine.ImportResult merged = engine.importContent(reimport, "words.json");
            Map<String, Object> mergedDaily = (Map<String, Object>) merged.mergedPayload.get("dailyReviewCounts");
            assertEqual(2, ((Number) mergedDaily.get(oldDayKey)).intValue(), "Re-importing uncompacted logs must be idempotent");
            System.out.println("✓ Tombstone TTL, legacy migration & reviewLogs compaction passed");
        } finally {
            deleteRecursive(dir);
        }
    }

    @SuppressWarnings("unchecked")
    private static void testSecurityAndIntegrityFixes() throws Exception {
        // 1. SlovoJson depth limit prevents StackOverflowError
        StringBuilder deep = new StringBuilder();
        for (int i = 0; i < 100; i++) deep.append('[');
        for (int i = 0; i < 100; i++) deep.append(']');
        boolean threwDepth = false;
        try {
            SlovoJson.parse(deep.toString());
        } catch (IllegalArgumentException e) {
            threwDepth = true;
        }
        assertTrue(threwDepth, "SlovoJson must reject deeply nested JSON with IllegalArgumentException");

        // 2. SlovoJson escapes U+2028 / U+2029
        String escaped = SlovoJson.stringifyCompact("a\u2028b\u2029c");
        assertTrue(escaped.contains("\\u2028") && escaped.contains("\\u2029"), "U+2028 and U+2029 must be escaped");

        File dir = Files.createTempDirectory("slovo-android-test-sec-").toFile();
        try {
            // 3. Corrupt words.json must be quarantined and NEVER wiped
            File wordsFile = new File(dir, "words.json");
            String broken = "{ invalid json!!!";
            Files.write(wordsFile.toPath(), broken.getBytes(StandardCharsets.UTF_8));
            SlovoStorageEngine corruptEngine = new SlovoStorageEngine(dir);
            assertTrue(!corruptEngine.saveFromUiJson(""), "Empty saveFromUiJson must be rejected");
            assertTrue(!corruptEngine.saveFromUiJson("{\"cards\":[]}"), "Empty overwrite over unrecovered corrupt DB must be blocked");
            assertEqual(broken, new String(Files.readAllBytes(wordsFile.toPath()), StandardCharsets.UTF_8), "Corrupt words.json must stay intact");
            String[] names = dir.list();
            boolean hasQuarantine = false;
            if (names != null) {
                for (String n : names) if (n.startsWith("words.corrupt_")) hasQuarantine = true;
            }
            assertTrue(hasQuarantine, "Corrupt words.json must create quarantine copy");
        } finally {
            deleteRecursive(dir);
        }

        // 4. Smart dedup prefers higher reviewCount + deduplicates reviewLogs IDs + tombstones absorbed UUID
        File dir2 = Files.createTempDirectory("slovo-android-test-dedup2-").toFile();
        try {
            SlovoStorageEngine engine = new SlovoStorageEngine(dir2);
            Instant now = Instant.now();
            Instant oldLog = SlovoStorageEngine.studyDateForInstant(now, ZoneId.systemDefault())
                    .minusDays(18).atTime(12, 0).atZone(ZoneId.systemDefault()).toInstant();
            String oldDayKey = SlovoStorageEngine.studyDateForInstant(now, ZoneId.systemDefault())
                    .minusDays(18).format(DateTimeFormatter.ISO_LOCAL_DATE);

            String raw = "{"
                    + "\"cards\":["
                    + "{\"id\":\"NEW_0\",\"term\":\"bonjour\",\"translationUA\":\"привіт\",\"language\":\"fr\",\"reviewCount\":0,\"createdAt\":\"" + now + "\",\"updatedAt\":\"" + now + "\"},"
                    + "{\"id\":\"OLD_5\",\"term\":\"bonjour\",\"translationUA\":\"добрий день\",\"language\":\"fr\",\"reviewCount\":5,\"createdAt\":\"" + now.minus(1, ChronoUnit.DAYS) + "\",\"updatedAt\":\"" + now.minus(1, ChronoUnit.DAYS) + "\"}"
                    + "],"
                    + "\"reviewLogs\":["
                    + "{\"id\":\"DUP_LOG\",\"cardId\":\"OLD_5\",\"timestamp\":\"" + oldLog + "\",\"grade\":3,\"mode\":\"flashcard\"},"
                    + "{\"id\":\"DUP_LOG\",\"cardId\":\"OLD_5\",\"timestamp\":\"" + oldLog + "\",\"grade\":3,\"mode\":\"flashcard\"}"
                    + "]}";
            assertTrue(engine.saveFromUiJson(raw), "Save must succeed");
            Map<String, Object> loaded = (Map<String, Object>) SlovoJson.parse(engine.readDatabaseJson());
            List<Object> cards = (List<Object>) loaded.get("cards");
            assertEqual(1, cards.size(), "Duplicate term must collapse to 1");
            assertEqual("OLD_5", ((Map<String, Object>) cards.get(0)).get("id"), "Dedup must keep higher reviewCount card");
            Map<String, Object> daily = (Map<String, Object>) loaded.get("dailyReviewCounts");
            assertEqual(1, ((Number) daily.get(oldDayKey)).intValue(), "Duplicate reviewLog ID must not double-count");

            // Absorbed cross-UUID must be tombstoned on importJson
            String incoming = "{\"cards\":[{\"id\":\"REMOTE_99\",\"term\":\"Bonjour!\",\"translationUA\":\"салют\",\"language\":\"fr\",\"updatedAt\":\"" + now.plusSeconds(10) + "\"}]}";
            SlovoStorageEngine.ImportResult merged = engine.importContent(incoming, "words.json");
            List<Object> deleted = (List<Object>) merged.mergedPayload.get("deletedCards");
            boolean tombstonedRemote = false;
            for (Object item : deleted) {
                if ("REMOTE_99".equals(((Map<String, Object>) item).get("id"))) tombstonedRemote = true;
            }
            assertTrue(tombstonedRemote, "Absorbed cross-UUID REMOTE_99 must be tombstoned");

            // Empty-normalized cards like "(m)" and "(f)" must not overwrite each other
            String emptyNormJson = "{\"cards\":["
                    + "{\"id\":\"E1\",\"term\":\"(m)\",\"translationUA\":\"чоловічий\",\"language\":\"fr\",\"createdAt\":\"" + now + "\",\"updatedAt\":\"" + now + "\"},"
                    + "{\"id\":\"E2\",\"term\":\"(f)\",\"translationUA\":\"жіночий\",\"language\":\"fr\",\"createdAt\":\"" + now.minusSeconds(5) + "\",\"updatedAt\":\"" + now.minusSeconds(5) + "\"},"
                    + "{\"id\":\"S1\",\"term\":\"ami\",\"translationUA\":\"друг\",\"language\":\"fr\",\"createdAt\":\"" + now + "\",\"updatedAt\":\"" + now + "\"},"
                    + "{\"id\":\"S2\",\"term\":\"ami(e)\",\"translationUA\":\"друг/подруга\",\"language\":\"fr\",\"createdAt\":\"" + now.minusSeconds(2) + "\",\"updatedAt\":\"" + now.minusSeconds(2) + "\"}"
                    + "]}";
            assertTrue(engine.saveFromUiJson(emptyNormJson), "Empty-norm and ami(e) save must succeed");
            Map<String, Object> loaded2 = (Map<String, Object>) SlovoJson.parse(engine.readDatabaseJson());
            assertEqual(4, ((List<Object>) loaded2.get("cards")).size(), "(m)/(f) and ami/ami(e) must remain 4 distinct cards");

            // MyMemory quota/warning filtering
            assertTrue(SlovoStorageEngine.extractMyMemoryTranslation("{\"responseData\":{\"translatedText\":\"MYMEMORY WARNING: QUOTA\"},\"responseStatus\":429,\"quotaFinished\":true}") == null, "MyMemory 429 must be rejected");
            assertTrue(SlovoStorageEngine.extractMyMemoryTranslation("{\"responseData\":{\"translatedText\":\"MYMEMORY WARNING: TEST\"},\"responseStatus\":200}") == null, "MyMemory warning text must be rejected");
            assertEqual("привіт", SlovoStorageEngine.extractMyMemoryTranslation("{\"responseData\":{\"translatedText\":\"привіт\"},\"responseStatus\":200,\"quotaFinished\":false}"), "Valid MyMemory 200 must pass");

            System.out.println("✓ Security, depth cap, quarantine, smart dedup, empty-norm, MyMemory guard & absorbed UUID tombstone passed");
        } finally {
            deleteRecursive(dir2);
        }
    }

    private static void assertTrue(boolean cond, String msg) {
        if (!cond) {
            throw new AssertionError("ASSERTION FAILED: " + msg);
        }
    }

    private static void assertEqual(Object expected, Object actual, String msg) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new AssertionError("ASSERTION FAILED: expected=" + expected + ", actual=" + actual + " (" + msg + ")");
        }
    }

    private static void deleteRecursive(File file) {
        if (file == null || !file.exists()) return;
        File[] children = file.listFiles();
        if (children != null) {
            for (File c : children) deleteRecursive(c);
        }
        file.delete();
    }
}
