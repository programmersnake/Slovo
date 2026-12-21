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
