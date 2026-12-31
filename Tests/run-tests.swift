import Darwin
import CoreGraphics
import CoreText
import Foundation

var failures = 0

func expect(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    if !condition {
        fputs("FAIL (\(file):\(line)): \(message)\n", stderr)
        failures += 1
    }
}

func testParseAdbDevices() {
    let raw = """
    * daemon not running; starting now at tcp:5037
    * daemon started successfully
    List of devices attached
    3B15BK01ARM00000       device usb:18874368X product:CPH2747 model:CPH2747 device:OP611FL1 transport_id:3
    emulator-5554          unauthorized transport_id:4
    ABC123                 offline
    """
    let devs = CoreLogic.parseAdbDevices(raw)
    expect(devs.count == 3, "expected 3 devices, got \(devs.count)")
    expect(devs[0].serial == "3B15BK01ARM00000" && devs[0].isReady && devs[0].model == "CPH2747", "first device parse failed")
    expect(devs[0].displayName == "CPH2747 (3B15BK01ARM00000)", "displayName mismatch")
    expect(devs[0].shortName == "CPH2747", "shortName mismatch")
    expect(devs[2].shortName == "ABC123", "shortName fallback mismatch")
    expect(devs[1].state == "unauthorized" && !devs[1].isReady, "unauthorized parse failed")
    expect(devs[2].state == "offline" && !devs[2].isReady, "offline parse failed")
}

func testNtfsScanner() {
    let paths = [
        "DataBackup/DataBackup.apk",
        "music/Tintin Soundtrack/mp3./01 Main Theme.mp3",
        "music/Tintin Soundtrack/mp3.",
        "notes/bad:name?.txt",
        "notes/trailing space ",
        "clean/file.zip"
    ]
    let issues = CoreLogic.scanNtfsIssues(relPaths: paths)
    expect(issues.count == 4, "expected 4 NTFS issues, got \(issues.count): \(issues)")
    expect(issues.contains { $0.relPath == "music/Tintin Soundtrack/mp3." && $0.reasons == ["trailing dot"] }, "missing trailing dot issue")
    expect(issues.contains { $0.relPath == "notes/bad:name?.txt" && $0.reasons == ["illegal NTFS character"] }, "missing illegal char issue")
    expect(issues.contains { $0.relPath == "notes/trailing space " && $0.reasons == ["trailing space"] }, "missing trailing space issue")
}

func testPullPlannerNoNestingAndSkipNomedia() {
    let files = [
        RemoteFile(relPath: ".nomedia", sizeBytes: 44),
        RemoteFile(relPath: "ports.zip", sizeBytes: 1000),
        RemoteFile(relPath: "DataBackup/apps/a.tar", sizeBytes: 5000),
        RemoteFile(relPath: "music/.nomedia", sizeBytes: 0),
        RemoteFile(relPath: "music/track.flac", sizeBytes: 200),
        RemoteFile(relPath: "music/album/01.mp3", sizeBytes: 300),
        RemoteFile(relPath: "undervolt/uv.txt", sizeBytes: 12)
    ]
    let dirs = ["DataBackup", "DataBackup/apps", "music", "music/album", "undervolt"]

    let skipPlan = CoreLogic.planPullTasks(files: files, directories: dirs, skipNomedia: true)
    expect(skipPlan.skippedNomediaCount == 2, "expected 2 skipped .nomedia, got \(skipPlan.skippedNomediaCount)")
    expect(skipPlan.dirsToCreate == ["music"], "expected music dir created for split, got \(skipPlan.dirsToCreate)")
    // DataBackup and undervolt stay single whole-directory pulls; music is split cleanly.
    expect(skipPlan.tasks.contains(PullTask(remoteRelPath: "DataBackup", destSubdirRelPath: "", isDirectory: true)), "DataBackup should stay whole")
    expect(skipPlan.tasks.contains(PullTask(remoteRelPath: "undervolt", destSubdirRelPath: "", isDirectory: true)), "undervolt should stay whole")
    expect(skipPlan.tasks.contains(PullTask(remoteRelPath: "ports.zip", destSubdirRelPath: "", isDirectory: false)), "ports.zip missing")
    expect(skipPlan.tasks.contains(PullTask(remoteRelPath: "music/track.flac", destSubdirRelPath: "music", isDirectory: false)), "music/track.flac missing")
    expect(skipPlan.tasks.contains(PullTask(remoteRelPath: "music/album", destSubdirRelPath: "music", isDirectory: true)), "music/album should stay whole")
    expect(!skipPlan.tasks.contains { $0.remoteRelPath.contains(".nomedia") }, "plan should not contain .nomedia")

    let keepPlan = CoreLogic.planPullTasks(files: files, directories: dirs, skipNomedia: false)
    expect(keepPlan.skippedNomediaCount == 0, "expected 0 skipped when skipNomedia is false")
    expect(keepPlan.tasks.contains(PullTask(remoteRelPath: ".nomedia", destSubdirRelPath: "", isDirectory: false)), ".nomedia should be included")
    expect(keepPlan.tasks.contains(PullTask(remoteRelPath: "music", destSubdirRelPath: "", isDirectory: true)), "music should stay whole when keeping .nomedia")
}

func testSha256ManifestAndNfcComparison() {
    let h1 = String(repeating: "a", count: 64)
    let h2 = String(repeating: "b", count: 64)
    let h3 = String(repeating: "c", count: 64)

    // NFC "cafe\u{00E9}.txt" vs NFD "cafe\u{0065}\u{0301}.txt"
    let nfcName = "caf\u{00E9}.txt"
    let nfdName = "cafe\u{0301}.txt"

    let srcText = "\(h1)  ./\(nfcName)\r\n\(h2)  ./sub/file.bin\n"
    let dstText = "\(h1)  ./\(nfdName)\n\(h2)  ./sub/file.bin\n"

    let src = CoreLogic.parseSha256Manifest(srcText)
    let dst = CoreLogic.parseSha256Manifest(dstText)
    let report = CoreLogic.compareHashManifests(source: src, destination: dst)
    expect(report.isClean, "NFC vs NFD should match cleanly: \(report)")
    expect(report.matched == 2 && report.totalExpected == 2, "expected 2/2 matched")

    // Mismatch, missing, and extra
    let badDstText = "\(h3)  ./\(nfdName)\n\(h2)  ./extra.txt\n"
    let badDst = CoreLogic.parseSha256Manifest(badDstText)
    let badReport = CoreLogic.compareHashManifests(source: src, destination: badDst)
    expect(!badReport.isClean, "bad report should not be clean")
    expect(badReport.mismatched == [nfcName], "expected 1 mismatch")
    expect(badReport.missing == ["sub/file.bin"], "expected 1 missing")
    expect(badReport.extra == ["extra.txt"], "expected 1 extra")

    // Missing expected path omitted from source manifest must fail verification.
    let partialSrc = CoreLogic.parseSha256Manifest("\(h1)  ./a.txt\n\(h2)  ./b.txt\n")
    let fullDst = CoreLogic.parseSha256Manifest("\(h1)  ./a.txt\n\(h2)  ./b.txt\n\(h3)  ./c.txt\n")
    let omittedSrcReport = CoreLogic.compareHashManifests(source: partialSrc, destination: fullDst, expectedPaths: ["a.txt", "b.txt", "c.txt"])
    expect(!omittedSrcReport.isClean, "omitted source expected path should fail verification")
    expect(omittedSrcReport.totalExpected == 3, "expected totalExpected=3, got \(omittedSrcReport.totalExpected)")
    expect(omittedSrcReport.missing == ["c.txt"], "expected c.txt missing, got \(omittedSrcReport.missing)")
    expect(omittedSrcReport.matched == 2, "expected 2 matched, got \(omittedSrcReport.matched)")

    // Expected path omitted from both manifests must also fail verification.
    let partialDst = CoreLogic.parseSha256Manifest("\(h1)  ./a.txt\n\(h2)  ./b.txt\n")
    let bothMissing = CoreLogic.compareHashManifests(source: partialSrc, destination: partialDst, expectedPaths: ["a.txt", "b.txt", "c.txt"])
    expect(!bothMissing.isClean && bothMissing.totalExpected == 3 && bothMissing.missing == ["c.txt"], "both-missing expected path failed: \(bothMissing)")

    // Duplicate normalized paths in source or destination must fail verification.
    let dupSrc = CoreLogic.parseSha256Manifest("\(h1)  ./\(nfcName)\n\(h2)  ./\(nfdName)\n")
    let cleanOne = CoreLogic.parseSha256Manifest("\(h2)  ./\(nfcName)\n")
    let dupSrcReport = CoreLogic.compareHashManifests(source: dupSrc, destination: cleanOne, expectedPaths: ["./\(nfdName)"])
    expect(!dupSrcReport.isClean, "duplicate source path should fail verification")
    expect(dupSrcReport.summaryLine.contains("duplicate"), "summary should mention duplicate: \(dupSrcReport.summaryLine)")

    let dupDstReport = CoreLogic.compareHashManifests(source: cleanOne, destination: dupSrc, expectedPaths: [nfcName])
    expect(!dupDstReport.isClean, "duplicate destination path should fail verification")
    expect(dupDstReport.summaryLine.contains("duplicate"), "summary should mention duplicate: \(dupDstReport.summaryLine)")
}

func testShellQuoteAndFormatting() {
    expect(CoreLogic.shellQuote("/storage/emulated/0/Bob's Music") == "'/storage/emulated/0/Bob'\\''s Music'", "shellQuote failed")
    expect(CoreLogic.formatBytes(512) == "512 B", "formatBytes B failed")
    expect(CoreLogic.formatBytes(1024 * 1024 * 100) == "100.0 MB", "formatBytes MB failed")
    expect(CoreLogic.formatSpeed(75.5 * 1024 * 1024) == "75.5 MB/s", "formatSpeed failed")

    let pushStatus = CoreLogic.formatTransferStatus(
        phase: "Pushing",
        completedFiles: 803,
        totalFiles: 1472,
        completedBytes: 17577153003,
        totalBytes: 35197257809,
        speedBytesPerSec: 40.8 * 1024 * 1024
    )
    expect(pushStatus.components(separatedBy: "\n").count == 2, "push status should be 2 lines: \(pushStatus)")
    expect(pushStatus.hasPrefix("Pushing 803/1472 files\n"), "push status line 1 mismatch: \(pushStatus)")
    expect(pushStatus.hasSuffix("(40.8 MB/s)"), "push status speed mismatch: \(pushStatus)")

    let initialPull = CoreLogic.formatTransferStatus(
        phase: "Pulling",
        completedFiles: 0,
        totalFiles: 1472,
        completedBytes: 0,
        totalBytes: 35197257809,
        speedBytesPerSec: nil
    )
    expect(initialPull.hasPrefix("Pulling 0/1472 files\n0 B / "), "initial pull status mismatch: \(initialPull)")

    let verifyStatus = CoreLogic.formatVerifyStatus(
        completedFiles: 1255,
        totalFiles: 1472,
        completedBytes: 28217935790,
        totalBytes: 35197257809,
        speedBytesPerSec: 1495.8 * 1024 * 1024
    )
    expect(verifyStatus.hasPrefix("Verifying SHA-256: 1255/1472 files\n"), "verify status line 1 mismatch: \(verifyStatus)")
    expect(verifyStatus.hasSuffix("(1495.8 MB/s)"), "verify status speed mismatch: \(verifyStatus)")

    let singleVerify = CoreLogic.formatVerifyStatus(
        completedFiles: nil,
        totalFiles: nil,
        completedBytes: 512,
        totalBytes: 1024,
        speedBytesPerSec: 12 * 1024
    )
    expect(singleVerify == "Verifying SHA-256\n512 B / 1.0 KB (12 KB/s)", "single verify status mismatch: \(singleVerify)")
    expect(CoreLogic.accessibleStatusText(pushStatus).contains("Pushing 803/1472 files, ") && !CoreLogic.accessibleStatusText(pushStatus).contains("\n"), "accessible status mismatch")

    expect(CoreLogic.formatEta(seconds: 12) == "<1 min left", "eta <1 min mismatch")
    expect(CoreLogic.formatEta(seconds: 17 * 60 + 10) == "~17 min left", "eta mins mismatch")
    expect(CoreLogic.formatEta(seconds: 3600) == "~1 hr left", "eta exact hr mismatch")
    expect(CoreLogic.formatEta(seconds: 3600 + 25 * 60) == "~1 hr 25 min left", "eta hr+min mismatch")

    let phoneStart = CoreLogic.formatPhoneVerifyStatus(
        completedFiles: 0,
        totalFiles: 1472,
        completedBytes: 0,
        totalBytes: 35197257809,
        speedBytesPerSec: nil,
        etaSeconds: nil
    )
    expect(phoneStart.hasPrefix("Phone SHA-256: 0/1472 files\n0 B / "), "phone start status mismatch: \(phoneStart)")
    expect(!phoneStart.contains("left"), "phone start should not include ETA: \(phoneStart)")

    let phoneMid = CoreLogic.formatPhoneVerifyStatus(
        completedFiles: 640,
        totalFiles: 1472,
        completedBytes: 15247133900,
        totalBytes: 35197257809,
        speedBytesPerSec: 18.4 * 1024 * 1024,
        etaSeconds: 17 * 60
    )
    expect(phoneMid.hasPrefix("Phone SHA-256: 640/1472 files\n"), "phone mid line 1 mismatch: \(phoneMid)")
    expect(phoneMid.hasSuffix("(18.4 MB/s, ~17 min left)"), "phone mid speed/eta mismatch: \(phoneMid)")
}

func testParseRemoteEntriesAndPathKind() {
    let raw = """
    regular file\t2658767435\t./ports.zip
    directory\t3452\t./music
    directory\t3452\t./DataBackup
    directory\t3452\t./mp3.
    regular file\t44\t./.nomedia
    regular empty file\t0\t./empty.txt
    """
    let visible = CoreLogic.parseRemoteEntries(raw, includeHidden: false)
    expect(visible.count == 5, "expected 5 visible entries, got \(visible.count)")
    // Folders come first, sorted naturally, preserving trailing dots.
    expect(visible[0] == RemoteEntry(name: "DataBackup", isDirectory: true, sizeBytes: 0), "first dir mismatch: \(visible[0])")
    expect(visible[1] == RemoteEntry(name: "mp3.", isDirectory: true, sizeBytes: 0), "trailing dot dir mismatch: \(visible[1])")
    expect(visible[2] == RemoteEntry(name: "music", isDirectory: true, sizeBytes: 0), "third dir mismatch: \(visible[2])")
    expect(visible[3] == RemoteEntry(name: "empty.txt", isDirectory: false, sizeBytes: 0), "empty file mismatch: \(visible[3])")
    expect(visible[4] == RemoteEntry(name: "ports.zip", isDirectory: false, sizeBytes: 2658767435), "ports.zip mismatch: \(visible[4])")

    let withHidden = CoreLogic.parseRemoteEntries(raw, includeHidden: true)
    expect(withHidden.count == 6, "expected 6 entries with hidden")
    expect(withHidden.contains(RemoteEntry(name: ".nomedia", isDirectory: false, sizeBytes: 44)), "missing .nomedia when includeHidden is true")

    expect(CoreLogic.parseRemotePathKind("DIR\n") == .directory, "DIR kind failed")
    expect(CoreLogic.parseRemotePathKind("FILE 4096\r\n") == .file(sizeBytes: 4096), "FILE kind failed")
    expect(CoreLogic.parseRemotePathKind("NONE\n") == .missing, "NONE kind failed")

    let hash = String(repeating: "f", count: 64)
    expect(CoreLogic.parseSingleSha256("\(hash)  /storage/emulated/0/ports.zip\n") == hash, "parseSingleSha256 failed")
}

func testCharacterizationEdgeCases() {
    // Device parsing edges
    expect(CoreLogic.parseAdbDevices("").isEmpty, "empty devices output should be empty")
    expect(CoreLogic.parseAdbDevices("List of devices attached\r\n\r\n").isEmpty, "header-only CRLF should be empty")
    expect(CoreLogic.parseAdbDevices("* daemon not running\nList of devices attached\n\n").isEmpty, "noise-only should be empty")
    let multiState = CoreLogic.parseAdbDevices("List of devices attached\r\nS1\tdevice model:Pixel_9_Pro product:komodo\r\nS2\trecovery\r\nBAD\r\n")
    expect(multiState.count == 2, "expected 2 valid device rows, got \(multiState.count)")
    expect(multiState[0].model == "Pixel 9 Pro" && multiState[0].isReady, "underscore model replace failed")
    expect(multiState[1].state == "recovery" && !multiState[1].isReady, "recovery state should not be ready")

    // Remote files and directories parsing
    let rf = CoreLogic.parseRemoteFiles("123 ./normal.txt\n456 ./file with spaces.txt\n789 ./dir/ file.txt\n10 ./trailing \n20 ./cr\r\nbad\nabc ./x\n0 ./empty.bin\n50 ./\n")
    expect(rf.count == 6, "expected 6 parsed remote files, got \(rf.count)")
    expect(rf.contains(RemoteFile(relPath: "dir/ file.txt", sizeBytes: 789)), "leading space component lost")
    expect(rf.contains(RemoteFile(relPath: "trailing ", sizeBytes: 10)), "trailing space lost")
    expect(rf.contains(RemoteFile(relPath: "empty.bin", sizeBytes: 0)), "zero-byte file lost")
    expect(CoreLogic.parseRemoteDirectories("./\n.\n./a\n./a/b\r\n./trailing \n\n") == ["a", "a/b", "trailing "], "remote dirs mismatch")

    // Remote entry tab preservation and path kind edges
    let tabEntry = CoreLogic.parseRemoteEntries("regular file\t10\t./a\tb.txt\n", includeHidden: false)
    expect(tabEntry.count == 1 && tabEntry[0].name == "a\tb.txt", "tab inside filename should stay intact")
    let negAndNfc = CoreLogic.parseRemoteEntries(
        "regular file\t-5\t./neg.txt\nregular file\t12\t./caf\u{00E9}.txt\nregular file\t12\t./cafe\u{0301}.txt\n",
        includeHidden: false
    )
    expect(negAndNfc.count == 2, "NFC/NFD duplicate remote entries should dedup, got \(negAndNfc)")
    expect(negAndNfc.first { $0.name == "neg.txt" }?.sizeBytes == 0, "negative size should clamp to 0, got \(negAndNfc)")
    expect(CoreLogic.parseRemotePathKind("DIR\r\n") == .directory, "DIR CRLF failed")
    expect(CoreLogic.parseRemotePathKind("FILE 0\n") == .file(sizeBytes: 0), "FILE 0 failed")
    expect(CoreLogic.parseRemotePathKind("FILE 9999999999999\n") == .file(sizeBytes: 9999999999999), "FILE >4GB failed")
    expect(CoreLogic.parseRemotePathKind("") == .missing, "empty path kind should be missing")

    // Manifest parsing uppercase hex, binary mode, invalid lines
    let hUpper = String(repeating: "B", count: 64)
    let hLower = hUpper.lowercased()
    let pm = CoreLogic.parseSha256Manifest("\(hUpper) *./bin.dat\nshort\n\(String(repeating: "z", count: 64))  ./bad.txt\n\(hLower) ./onespace.txt\n\(hLower)  ./\n")
    expect(pm.hashes == ["bin.dat": hLower], "binary mode uppercase manifest mismatch: \(pm.hashes)")
    expect(pm.malformedLines == 4, "expected 4 malformed lines, got \(pm.malformedLines)")
    expect(CoreLogic.parseSingleSha256("\(hUpper)  /file\n") == hLower, "single uppercase hex failed")
    expect(CoreLogic.parseSingleSha256("ERROR: \(hLower)") == nil, "hash not at line start should be rejected")

    // GNU/toybox escaped lines and trailing delimiter checks.
    let escManifest = CoreLogic.parseSha256Manifest("\\\(hLower)  ./a\\\\b.txt\n\\\(hUpper) *./line1\\nline2.txt\n\\\(hLower)  ./cr\\rname.txt\n")
    expect(escManifest.malformedLines == 0, "escaped lines should not be malformed, got \(escManifest.malformedLines)")
    expect(escManifest.hashes["a\\b.txt"] == hLower, "escaped backslash mismatch: \(escManifest.hashes)")
    expect(escManifest.hashes["line1\nline2.txt"] == hLower, "escaped newline mismatch: \(escManifest.hashes)")
    expect(escManifest.hashes["cr\rname.txt"] == hLower, "escaped CR mismatch: \(escManifest.hashes)")
    expect(CoreLogic.parseSingleSha256("\\\(hLower)  /a\\\\b.txt\n") == hLower, "single escaped sha256 failed")
    expect(CoreLogic.parseSingleSha256("\(hLower)garbage\n") == nil, "trailing garbage after hash should be rejected")
    expect(CoreLogic.parseSingleSha256("\(hLower)\n") == hLower, "bare 64-hex line should pass")
    expect(CoreLogic.parseSingleSha256("\(hLower)\t/file\n") == hLower, "tab-delimited hash should pass")

    // shellQuote with special characters
    for s in ["", "simple", "a b", "it's", "a\"b", "$HOME", "`id`", "a\\b", "*?[]", "-flag", "semi;colon", "a\tb", "a\nb"] {
        let q = CoreLogic.shellQuote(s)
        expect(q.hasPrefix("'") && q.hasSuffix("'"), "shellQuote should wrap in single quotes for \(s)")
    }

    // chunkShellItems caps by item count and UTF-8 byte budget
    expect(CoreLogic.chunkShellItems([String](), quotedByteLength: { $0.utf8.count }).isEmpty, "empty chunk list")
    let short45 = (0..<45).map { "f\($0)" }
    let shortChunks = CoreLogic.chunkShellItems(short45, maxItems: 40, maxBytes: 16_000) { CoreLogic.shellQuote($0).utf8.count }
    expect(shortChunks.count == 2 && shortChunks[0].count == 40 && shortChunks[1].count == 5, "item-cap chunking failed")
    let long40 = (0..<40).map { "/storage/emulated/0/" + String(repeating: "a", count: 3640) + "/\($0)" }
    let longChunks = CoreLogic.chunkShellItems(long40, maxItems: 40, maxBytes: 16_000) { CoreLogic.shellQuote($0).utf8.count }
    expect(longChunks.count > 1 && longChunks.flatMap { $0 } == long40, "long path chunking should split cleanly in order")
    expect(longChunks.allSatisfy { $0.map { CoreLogic.shellQuote($0) }.joined(separator: " ").utf8.count <= 16_000 }, "every long chunk must fit byte budget")
    let multibyte = (0..<4).map { _ in String(repeating: "é", count: 10) }
    let mbChunks = CoreLogic.chunkShellItems(multibyte, maxItems: 40, maxBytes: 50) { CoreLogic.shellQuote($0).utf8.count }
    expect(mbChunks.count == 2, "multibyte UTF-8 chunking should count bytes, got \(mbChunks.count)")
    let oversized = [String(repeating: "x", count: 20_000), "small"]
    let overChunks = CoreLogic.chunkShellItems(oversized, maxItems: 40, maxBytes: 16_000) { CoreLogic.shellQuote($0).utf8.count }
    expect(overChunks.count == 2 && overChunks[0].count == 1 && overChunks[1] == ["small"], "oversized single item should stay its own chunk")

    // NTFS combo, dotfiles, and deduplication
    let combo = CoreLogic.scanNtfsIssues(relPaths: ["dir./bad:name ", ".nomedia", "./a./b", "a./b/"])
    expect(combo.count == 2, "expected 2 deduplicated NTFS issues, got \(combo.count)")
    expect(combo.first { $0.relPath == "dir./bad:name " }?.reasons.count == 3, "combo reasons mismatch")

    // NTFS reserved device names and control characters
    let reserved = ["CON", "prn", "Aux", "nul.txt", "COM1.log", "lpt9.tar.gz", "con .txt", "dir/NUL/file.txt"]
    let reservedIssues = CoreLogic.scanNtfsIssues(relPaths: reserved)
    expect(reservedIssues.count == reserved.count, "expected all \(reserved.count) reserved names flagged, got \(reservedIssues.count): \(reservedIssues)")
    expect(reservedIssues.allSatisfy { $0.reasons.contains("reserved NTFS name") }, "missing reserved NTFS name reason: \(reservedIssues)")
    let nonReserved = CoreLogic.scanNtfsIssues(relPaths: ["console.log", "icon.png", "com10.txt", "lpt0.txt"])
    expect(nonReserved.isEmpty, "non-reserved names should not be flagged: \(nonReserved)")
    let ctrlIssues = CoreLogic.scanNtfsIssues(relPaths: ["tab\there.txt", "bell\u{0007}.txt"])
    expect(ctrlIssues.count == 2 && ctrlIssues.allSatisfy { $0.reasons.contains("control character") }, "control chars should be flagged: \(ctrlIssues)")

    // Pull planning edges
    let emptyPlan = CoreLogic.planPullTasks(files: [], directories: ["empty1", "empty2/nested"], skipNomedia: true)
    expect(emptyPlan.tasks.count == 2 && emptyPlan.dirsToCreate.isEmpty, "empty dirs should stay whole tasks")
    let nmOnly = CoreLogic.planPullTasks(files: [RemoteFile(relPath: "a/.nomedia", sizeBytes: 0)], directories: ["a"], skipNomedia: true)
    expect(nmOnly.skippedNomediaCount == 1 && nmOnly.dirsToCreate == ["a"] && nmOnly.tasks.isEmpty, "nomedia-only dir mismatch")
    let falseNm = CoreLogic.planPullTasks(files: [RemoteFile(relPath: "foo.nomedia", sizeBytes: 5)], directories: [], skipNomedia: true)
    expect(falseNm.skippedNomediaCount == 0 && falseNm.tasks.count == 1, "foo.nomedia should not be skipped")

    // Validator boundary cases
    expect(CoreLogic.validatePullPaths(origin: "/Users/", destination: "/tmp") != nil, "/Users/ origin rejected")
    expect(CoreLogic.validatePullPaths(origin: "/UsersFoo/bar", destination: "/tmp") == nil, "/UsersFoo not false-positive")
    expect(CoreLogic.validatePushPaths(origin: "/storage/", destination: "/sdcard") != nil, "/storage/ origin rejected")
    expect(CoreLogic.validatePushPaths(origin: "/Users/me", destination: "/private/tmp") != nil, "/private/tmp dest rejected")
    expect(CoreLogic.validatePullPaths(origin: "", destination: "") == nil, "empty pull paths return nil")

    // df -k edge cases
    expect(CoreLogic.parseAndroidDfAvailableBytes("Header\n/dev/fuse 100 100 0 100% /x\n") == 0, "df 0 available")
    expect(CoreLogic.parseAndroidDfAvailableBytes("Header\n/dev/fuse 100 40 60 40% /mnt/my card\n") == 61440, "df mount with space")
    expect(CoreLogic.parseAndroidDfAvailableBytes("only one line") == nil, "df single line returns nil")
    expect(CoreLogic.parseAndroidDfAvailableBytes("Header\n/dev/fuse 100 110 -10 110% /x\n") == nil, "df negative available returns nil")
    expect(CoreLogic.parseAndroidDfAvailableBytes("Header\n/dev/fuse 100 0 9999999999999999 0% /x\n") == nil, "df overflow returns nil")
    expect(CoreLogic.parseAndroidDfAvailableBytes("Header\n/dev/fuse 100 0 \(Int64.max / 1024) 0% /x\n") == (Int64.max / 1024) * 1024, "df max safe value")

    // Formatter boundaries
    expect(CoreLogic.formatBytes(-100) == "0 B", "negative bytes clamped")
    expect(CoreLogic.formatBytes(0) == "0 B", "zero bytes")
    expect(CoreLogic.formatBytes(1023) == "1023 B", "1023 bytes")
    expect(CoreLogic.formatBytes(1024) == "1.0 KB", "1024 bytes")
    expect(CoreLogic.formatBytes(1024 * 1024 * 1024) == "1.00 GB", "1 GB")
    expect(CoreLogic.formatSpeed(0) == "0 MB/s", "zero speed")
    expect(CoreLogic.formatSpeed(-5) == "0 MB/s", "negative speed")
    expect(CoreLogic.formatSpeed(500) == "500 B/s", "sub-KB speed should show B/s")
    expect(CoreLogic.formatSpeed(1024) == "1 KB/s", "1 KB/s boundary")
    expect(CoreLogic.formatEta(seconds: 0) == "", "eta 0")
    expect(CoreLogic.formatEta(seconds: -10) == "", "eta negative")
    expect(CoreLogic.formatEta(seconds: .nan) == "", "eta NaN")
    expect(CoreLogic.formatEta(seconds: .infinity) == "", "eta infinity")
    expect(CoreLogic.formatEta(seconds: 1e30) == "", "eta huge finite")
    expect(CoreLogic.formatEta(seconds: Double.greatestFiniteMagnitude) == "", "eta greatestFiniteMagnitude")
    expect(CoreLogic.formatEta(seconds: Double(Int.max)) == "", "eta Int.max")
    expect(CoreLogic.formatEta(seconds: 59.5) == "~1 min left", "eta 59.5s")
    expect(CoreLogic.formatEta(seconds: 3599) == "~1 hr left", "eta 3599s")
    expect(CoreLogic.accessibleStatusText("a\n  b \n\nc") == "a, b, c", "accessible text flatten")
    expect(CoreLogic.formatPushFailureReport(phase: "push", file: nil, reason: "  ", written: [], partial: nil, notStarted: []).contains("unknown error"), "empty failure reason fallback")
}

func testEffectiveDestinationAndStructure() {
    expect(CoreLogic.defaultMaintainFolderStructure == true, "maintainFolderStructure default should be true")

    // Folder pull with maintainFolderStructure disabled keeps flat destination.
    let flat = CoreLogic.resolveEffectiveDestination(
        destinationPath: "/Volumes/Drive/backup/",
        originPath: "/storage/emulated/0/Music/newones/",
        isSingleFile: false,
        maintainFolderStructure: false
    )
    expect(flat == "/Volumes/Drive/backup", "flat dest mismatch: \(flat)")

    // Folder pull with maintainFolderStructure enabled keeps the origin folder inside destination.
    let nested = CoreLogic.resolveEffectiveDestination(
        destinationPath: "/Volumes/Drive/backup/",
        originPath: "/storage/emulated/0/Music/newones/",
        isSingleFile: false,
        maintainFolderStructure: true
    )
    expect(nested == "/Volumes/Drive/backup/newones", "nested dest mismatch: \(nested)")

    // Single file pull always lands directly inside destination.
    let single = CoreLogic.resolveEffectiveDestination(
        destinationPath: "/Volumes/Drive/backup",
        originPath: "/storage/emulated/0/ports.zip",
        isSingleFile: true,
        maintainFolderStructure: true
    )
    expect(single == "/Volumes/Drive/backup", "single file dest mismatch: \(single)")

    // Origin root "/" does not append an empty component.
    let rootOrigin = CoreLogic.resolveEffectiveDestination(
        destinationPath: "/Volumes/Drive/backup",
        originPath: "/",
        isSingleFile: false,
        maintainFolderStructure: true
    )
    expect(rootOrigin == "/Volumes/Drive/backup", "root origin dest mismatch: \(rootOrigin)")

    // Nested folder with skipNomedia + verification path alignment against effective destination.
    let files = [
        RemoteFile(relPath: "sub/.nomedia", sizeBytes: 0),
        RemoteFile(relPath: "sub/track.flac", sizeBytes: 512),
        RemoteFile(relPath: "cover.jpg", sizeBytes: 64)
    ]
    let plan = CoreLogic.planPullTasks(files: files, directories: ["sub"], skipNomedia: true)
    expect(plan.skippedNomediaCount == 1, "expected 1 skipped .nomedia in nested plan")
    expect(plan.dirsToCreate == ["sub"], "expected sub created under effective destination")
    expect(plan.tasks.contains(PullTask(remoteRelPath: "cover.jpg", destSubdirRelPath: "", isDirectory: false)), "missing cover.jpg task")
    expect(plan.tasks.contains(PullTask(remoteRelPath: "sub/track.flac", destSubdirRelPath: "sub", isDirectory: false)), "missing sub/track.flac task")

    let h1 = String(repeating: "1", count: 64)
    let h2 = String(repeating: "2", count: 64)
    let src = CoreLogic.parseSha256Manifest("\(h1)  ./cover.jpg\n\(h2)  ./sub/track.flac\n")
    let dst = CoreLogic.parseSha256Manifest("\(h1)  ./cover.jpg\n\(h2)  ./sub/track.flac\n")
    let report = CoreLogic.compareHashManifests(source: src, destination: dst, expectedPaths: ["cover.jpg", "sub/track.flac"])
    expect(report.isClean && report.matched == 2, "verification paths mismatch for maintained structure")
}

func testValidatePullPaths() {
    expect(CoreLogic.validatePullPaths(origin: "/storage/emulated/0/Music", destination: "/Users/gefaass/Desktop") == nil, "valid pull paths failed")
    expect(CoreLogic.validatePullPaths(origin: "/storage/emulated/0/Music", destination: "/Volumes/Drive") == nil, "valid volume dest failed")
    let macOrig = CoreLogic.validatePullPaths(origin: "/Users/gefaass/Desktop/newones", destination: "/storage/emulated/0/Music")
    expect(macOrig?.contains("pull-only") == true, "expected pull-only error for Mac origin")
    let androidDest = CoreLogic.validatePullPaths(origin: "/storage/emulated/0/DCIM", destination: "/sdcard/Backup")
    expect(androidDest?.contains("pull-only") == true, "expected pull-only error for Android destination")
    let relOrig = CoreLogic.validatePullPaths(origin: "Music/newones", destination: "/Users/gefaass/Desktop")
    expect(relOrig != nil, "expected error for relative origin")
    let relDest = CoreLogic.validatePullPaths(origin: "/storage/emulated/0/Music", destination: "Desktop")
    expect(relDest != nil, "expected error for relative destination")
}

func testValidatePushPathsAndDf() {
    expect(CoreLogic.validatePushPaths(origin: "/Users/gefaass/Desktop/album", destination: "/storage/emulated/0/Music") == nil, "valid push paths failed")
    expect(CoreLogic.validatePushPaths(origin: "/Volumes/Drive/photos", destination: "/sdcard/DCIM") == nil, "valid volume push failed")
    let androidOrig = CoreLogic.validatePushPaths(origin: "/storage/emulated/0/Music", destination: "/storage/emulated/0/Copy")
    expect(androidOrig?.contains("push-only") == true, "expected push-only error for Android origin")
    let macDest = CoreLogic.validatePushPaths(origin: "/Users/gefaass/Desktop/a", destination: "/Users/gefaass/Desktop/b")
    expect(macDest?.contains("push-only") == true, "expected push-only error for Mac destination")
    expect(CoreLogic.validatePushPaths(origin: "album", destination: "/storage/emulated/0") != nil, "relative push origin should fail")
    expect(CoreLogic.validatePushPaths(origin: "/Users/gefaass/album", destination: "Music") != nil, "relative push dest should fail")

    let dfNormal = """
    Filesystem     1K-blocks     Used Available Use% Mounted on
    /dev/fuse      232443904 98123456 134320448  43% /storage/emulated
    """
    expect(CoreLogic.parseAndroidDfAvailableBytes(dfNormal) == 134320448 * 1024, "df normal parse failed")

    let dfWrapped = """
    Filesystem                     1K-blocks     Used Available Use% Mounted on
    /dev/block/dm-52
                                   232443904 98123456 100000000  43% /storage/emulated
    """
    expect(CoreLogic.parseAndroidDfAvailableBytes(dfWrapped) == 100000000 * 1024, "df wrapped parse failed")
    expect(CoreLogic.parseAndroidDfAvailableBytes("not valid") == nil, "invalid df should return nil")

    let overwrites = CoreLogic.computeOverwritePaths(
        localRelPaths: ["caf\u{00E9}.txt", "new.txt", "sub/a.bin"],
        remoteExistingPaths: ["./cafe\u{0301}.txt", "other.txt", "sub/a.bin"]
    )
    expect(overwrites == ["caf\u{00E9}.txt", "sub/a.bin"], "overwrite NFC diff mismatch: \(overwrites)")

    let caseOverwrites = CoreLogic.computeOverwritePaths(
        localRelPaths: ["Album/Cover.JPG", "CAF\u{00C9}.txt", "unique.flac"],
        remoteExistingPaths: ["./album/cover.jpg", "cafe\u{0301}.txt"]
    )
    expect(caseOverwrites == ["Album/Cover.JPG", "CAF\u{00C9}.txt"], "case-insensitive overwrite mismatch: \(caseOverwrites)")

    let report = CoreLogic.formatPushCancelReport(written: ["a.txt"], partial: "b.bin", notStarted: ["c.txt", "d.txt"])
    expect(report.contains("Written: 1, partial: 1, not started: 2"), "cancel report counts mismatch: \(report)")
    expect(report.contains("b.bin") && report.contains("Nothing was deleted"), "cancel report detail mismatch: \(report)")

    let failReport = CoreLogic.formatPushFailureReport(
        phase: "push",
        file: "album/track.flac",
        reason: "  Bad file descriptor\n",
        written: ["a.txt", "b.txt"],
        partial: "album/track.flac",
        notStarted: ["c.txt"]
    )
    expect(failReport.contains("Failed during push on album/track.flac: Bad file descriptor."), "failure report header mismatch: \(failReport)")
    expect(failReport.contains("Written: 2, partial: 1, not started: 1."), "failure report counts mismatch: \(failReport)")
    expect(failReport.contains("Interrupted file: album/track.flac."), "failure report file mismatch: \(failReport)")
    expect(!failReport.contains("Cancelled."), "failure report should not say Cancelled: \(failReport)")
}

private func countOpenFileDescriptors() -> Int {
    var count = 0
    for fd: Int32 in 0..<4096 {
        if fcntl(fd, F_GETFD) != -1 {
            count += 1
        }
    }
    return count
}

func testRunProcessDoesNotLeakFileDescriptors() {
    do {
        // Warm up Dispatch worker pool before capturing baseline FD count.
        for _ in 0..<2 {
            let res = try AdbClient.runProcess(executable: "/usr/bin/true", arguments: [])
            expect(res.exitCode == 0, "warmup exitCode should be 0, got \(res.exitCode)")
        }

        let baseline = countOpenFileDescriptors()
        for _ in 0..<150 {
            let res = try AdbClient.runProcess(executable: "/usr/bin/true", arguments: [])
            expect(res.exitCode == 0, "runProcess exitCode should be 0, got \(res.exitCode)")
        }
        let after = countOpenFileDescriptors()
        expect(after <= baseline, "runProcess leaked file descriptors: baseline=\(baseline), after=\(after)")

        // Ensure pipe draining handles output larger than the default 64 KB pipe buffer.
        let big = try AdbClient.runProcess(
            executable: "/bin/sh",
            arguments: ["-c", "dd if=/dev/zero bs=1024 count=256 2>/dev/null | tr '\\0' x"]
        )
        expect(big.exitCode == 0 && big.stdout.count == 262144, "large stdout mismatch: exit=\(big.exitCode) len=\(big.stdout.count)")

        // Ensure failed proc.run() still closes pipes cleanly without leaking.
        let beforeErr = countOpenFileDescriptors()
        var threw = false
        do {
            _ = try AdbClient.runProcess(executable: "/nonexistent/pathp-test-binary", arguments: [])
        } catch {
            threw = true
        }
        let afterErr = countOpenFileDescriptors()
        expect(threw, "missing executable should throw")
        expect(afterErr <= beforeErr, "failed runProcess leaked file descriptors: before=\(beforeErr), after=\(afterErr)")

        // Non-UTF8 bytes in stdout or stderr should decode lossily instead of turning into "".
        let badUtf8 = try AdbClient.runProcess(
            executable: "/bin/sh",
            arguments: ["-c", "printf 'ok\\377end'; printf 'err\\376msg' >&2"]
        )
        expect(badUtf8.exitCode == 0, "non-UTF8 exitCode mismatch")
        expect(badUtf8.stdout.contains("ok") && badUtf8.stdout.contains("end"), "non-UTF8 stdout dropped: \(badUtf8.stdout.debugDescription)")
        expect(badUtf8.stderr.contains("err") && badUtf8.stderr.contains("msg"), "non-UTF8 stderr dropped: \(badUtf8.stderr.debugDescription)")
    } catch {
        expect(false, "unexpected error in runProcess test: \(error)")
    }
}

func testRemotePathKindSurfacesErrors() {
    let fm = FileManager.default
    let tmpDir = NSTemporaryDirectory() + "pathp-rpk-\(UUID().uuidString)"
    try? fm.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: tmpDir) }

    func makeScript(_ name: String, body: String) -> String {
        let path = "\(tmpDir)/\(name)"
        try! ("#!/bin/sh\n" + body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        chmod(path, 0o755)
        return path
    }

    let offlineAdb = makeScript("offline-adb", body: "echo 'adb: device offline' >&2; exit 1")
    do {
        _ = try AdbClient.remotePathKind(adbPath: offlineAdb, serial: "FAKE", remotePath: "/storage/emulated/0/src")
        expect(false, "remotePathKind should throw when adb exits non-zero")
    } catch let AdbError.commandFailed(msg) {
        expect(msg.contains("device offline"), "expected offline stderr in error, got: \(msg)")
    } catch {
        expect(false, "unexpected error type: \(error)")
    }

    let missingAdb = makeScript("missing-adb", body: "echo NONE; exit 0")
    do {
        let kind = try AdbClient.remotePathKind(adbPath: missingAdb, serial: "FAKE", remotePath: "/storage/emulated/0/nope")
        expect(kind == .missing, "NONE with exit 0 should return .missing, got \(kind)")
    } catch {
        expect(false, "NONE with exit 0 should not throw: \(error)")
    }
}

func testProcessTrackerCancelRace() {
    let tracker = ProcessTracker()
    tracker.cancelAll()
    expect(tracker.isCancelled, "tracker should report cancelled")
    expect(!tracker.register(Process()), "register should reject after cancelAll")
    tracker.reset()
    expect(!tracker.isCancelled, "reset should clear cancelled flag")

    // Fire cancelAll() across staggered micro-delays right as sleep launches.
    let start = Date()
    for i in 0..<12 {
        let tr = ProcessTracker()
        let delayUs = useconds_t((i % 4) * 500)
        DispatchQueue.global(qos: .userInteractive).async {
            if delayUs > 0 { usleep(delayUs) }
            tr.cancelAll()
        }
        var gotCancelled = false
        do {
            _ = try AdbClient.runProcess(executable: "/bin/sleep", arguments: ["3"], tracker: tr)
        } catch AdbError.cancelled {
            gotCancelled = true
        } catch {
            expect(false, "unexpected error in cancel race test: \(error)")
        }
        expect(gotCancelled, "iteration \(i) should throw cancelled")
    }
    let elapsed = Date().timeIntervalSince(start)
    expect(elapsed < 2.0, "cancel race test waited too long (\(elapsed)s), indicating missed terminate")
}

func testDnsGateLogic() {
    expect(DnsGateLogic.normalizeProfileId("abc123") == "abc123", "plain profile ID failed")
    expect(DnsGateLogic.normalizeProfileId("  https://apple.dns.nextdns.io/abc123/MacBook-Pro%231 ") == "abc123", "Apple URL profile extract failed")
    expect(DnsGateLogic.normalizeProfileId("https://dns.nextdns.io/deadbeef") == "deadbeef", "DoH URL profile extract failed")
    expect(DnsGateLogic.normalizeProfileId("ab") == nil, "too short ID should fail")
    expect(DnsGateLogic.normalizeProfileId("bad/id?x=1") == "bad", "slash split normalized first component")
    expect(DnsGateLogic.normalizeProfileId("bad$id") == nil, "special char ID should fail")

    let repJSON = #"{"ok":true,"status":{"dns_mode":"nextdns","dns_upstream":"https://dns.nextdns.io/abc123/Mac","dns_running":true,"listen":"127.0.0.1:53","tunnel_on":true,"tun_iface":"utun4","excludes":["1.1.1.1"]},"stats":{"uptime_sec":42,"reconnects":1,"asserts":3,"heals":0,"gw_changes":0,"last_assert_us":150,"dns_queries":12,"dns_cache_hits":4,"dns_cache_rate":0.33,"dns_fallbacks":0,"direct_pins":0,"direct_routes":1,"config_healthy":true}}"#
    let rep = DnsGateLogic.parseDaemonReply(repJSON)
    expect(rep?.ok == true && rep?.status?.tunnelOn == true && rep?.status?.tunIface == "utun4", "daemon status reply parse failed")
    expect(rep?.stats?.dnsQueries == 12 && rep?.stats?.configHealthy == true, "daemon stats reply parse failed")

    let st = DnsGateLogic.deriveWarpState(installState: .ready, status: rep?.status, trace: nil)
    expect(st == .connected, "deriveWarpState connected failed")
    let stMissing = DnsGateLogic.deriveWarpState(installState: .needsInstall, status: nil, trace: nil)
    expect(stMissing == .disconnected, "deriveWarpState needsInstall failed")

    let cfg = DnsGateLogic.buildInitialConfigYml(profileId: "abc123", dnsMode: .nextdns)
    expect(cfg.contains("profile: abc123") && cfg.contains("mode: nextdns") && !cfg.contains("device:"), "initial config.yml failed")

    let cfgEmpty = DnsGateLogic.buildInitialConfigYml(profileId: "", dnsMode: .nextdns)
    expect(cfgEmpty.contains("nextdns: {}") && cfgEmpty.contains("mode: default"), "empty profile config.yml failed: \(cfgEmpty)")

    let cfgWithDevice = DnsGateLogic.buildInitialConfigYml(profileId: "abc123", deviceName: "Mac: Lab's", dnsMode: .nextdns)
    expect(cfgWithDevice.contains("device: 'Mac: Lab''s'"), "initial config.yml device YAML quoting failed: \(cfgWithDevice)")

    expect(DnsGateLogic.normalizeDeviceName("  MacBook Pro  ") == "MacBook Pro", "device name trim failed")
    expect(DnsGateLogic.normalizeDeviceName("   \n ") == "", "blank device name should return empty string")
    expect(DnsGateLogic.normalizeDeviceName(String(repeating: "a", count: 65)) == nil, "overlong device name should fail")
    expect(DnsGateLogic.normalizeDeviceName("bad\u{0007}name") == nil, "control char device name should fail")
    expect(DnsGateLogic.effectiveDeviceName(custom: "", computerName: "macbookpro") == "macbookpro", "blank device fallback failed")
    expect(DnsGateLogic.effectiveDeviceName(custom: "Desk", computerName: "macbookpro") == "Desk", "custom device override failed")
    expect(DnsGateLogic.nextDnsUpstreamURL(profileId: "abc123", deviceName: "MacBook Pro #1") == "https://dns.nextdns.io/abc123/MacBook%20Pro%20%231", "upstream URL escaping failed")
    expect(DnsGateLogic.nextDnsDoHJsonURL(profileId: "abc123", deviceName: "MacBook Pro #1") == "https://dns.nextdns.io/abc123/MacBook%20Pro%20%231?name=doubleclick.net&type=A", "DoH JSON URL escaping failed")
    expect(DnsGateLogic.nextDnsUpstreamURL(profileId: "", deviceName: "MacBook Pro #1") == nil, "empty profile upstream URL should be nil")
    expect(DnsGateLogic.nextDnsDoHJsonURL(profileId: "", deviceName: "MacBook Pro #1") == nil, "empty profile DoH URL should be nil")

    let dp = DnsGateLogic.buildLaunchDaemonPlist(configPath: "/Users/test/.config/cfwarp/config.yml", logPath: "/Users/test/.config/cfwarp/logs/dnsgate.log", startupLogPath: "/Users/test/.config/cfwarp/logs/dnsgate.startup.log")
    expect(dp.contains("com.gefaass.pathp.dnsgate") && dp.contains("/var/run/pathp-dnsgate.sock"), "launch daemon plist failed")

    let trace = DnsGateLogic.parseCloudflareTrace("fl=40f372\nip=2a09:bac1::1\ncolo=MAD\nwarp=on\ngateway=off\n")
    expect(trace?.isWarpOn == true && trace?.colo == "MAD" && trace?.ip == "2a09:bac1::1", "CF trace parse failed")

    let nd = DnsGateLogic.parseNextDnsTestJSON(#"{"status":"ok","protocol":"DOH","profile":"fp7e0f","server":"anexia-mad-1","clientName":"apple-profile","deviceName":"MacBook-Pro#1"}"#)
    expect(nd?.isNextDnsActive == true && nd?.hasRecognizedProfile == true && nd?.server == "anexia-mad-1", "NextDNS test parse failed")

    let ndOff = DnsGateLogic.parseNextDnsTestJSON(#"{"status":"unconfigured","resolver":"188.114.106.62","server":"zepto-mad-1"}"#)
    expect(ndOff?.isNextDnsActive == false && ndOff?.hasRecognizedProfile == false, "NextDNS unconfigured parse failed")

    let dohBlocked = DnsGateLogic.parseDoHJson(#"{"Status":0,"Answer":[{"data":"45.32.235.161"}],"Additional":[{"data":"; EDE: 17 (Filtered): (Blocked by NextDNS: blacklist)"}]}"#)
    expect(dohBlocked?.filteredByNextDns == true && dohBlocked?.answers == ["45.32.235.161"], "DoH blocked parse failed")

    let spRaw = """
    Configuration Profiles:

        NextDNS (def456):

              Identifier: io.nextdns.def456.profile
              Payload Data: {
        DNSSettings = {
            DNSProtocol = HTTPS;
            ServerURL = "https://apple.dns.nextdns.io/def456/MacBook-Pro%231";
        };
        ProhibitDisablement = 1;
    }
    """
    let installed = DnsGateLogic.parseInstalledNextDnsProfile(spRaw)
    expect(installed?.profileId == "def456" && installed?.prohibitDisablement == true, "installed profile parse failed: \(String(describing: installed))")

    let curlRaw = "{\"status\":\"ok\"}\n__PATHP_TIMING__ dns=0.025 conn=0.040 ttfb=0.080 total=0.082 code=200\n"
    let parsedCurl = DnsGateLogic.parseCurlTimingOutput(curlRaw)
    expect(parsedCurl.body == "{\"status\":\"ok\"}" && parsedCurl.timing.httpCode == 200, "curl timing parse failed")
    expect(abs((parsedCurl.timing.totalMs ?? 0) - 82.0) < 0.01, "curl timing ms mismatch")

    let plist = DnsGateLogic.buildMobileConfigPlist(profileId: "abc123", deviceName: "My Mac", prohibitDisablement: false)
    expect(plist?.contains("https://apple.dns.nextdns.io/abc123/My%20Mac") == true && plist?.contains("<false/>") == true, "mobileconfig plist failed")
    expect(DnsGateLogic.buildMobileConfigPlist(profileId: "", deviceName: "My Mac", prohibitDisablement: false) == nil, "empty profile mobileconfig plist should be nil")

    // Remembered state persistence & app-termination / module-quit transitions
    let suiteName = "com.gefaass.pathp.dnsgate.test.\(UUID().uuidString)"
    if let ud = UserDefaults(suiteName: suiteName) {
        expect(!DnsGateLogic.hasPersistedRememberedTargets(defaults: ud), "fresh defaults should have no persisted remembered targets")
        let initial = DnsGateLogic.loadRememberedState(defaults: ud)
        expect(!initial.warpOn && initial.dnsMode == .systemDefault && !initial.stoppedByModuleQuit && !initial.restoreOnLaunch, "initial remembered state should be inactive")

        let active = DnsGateRememberedState(warpOn: true, dnsMode: .nextdns, stoppedByModuleQuit: false, restoreOnLaunch: false)
        DnsGateLogic.saveRememberedState(active, defaults: ud)
        expect(DnsGateLogic.hasPersistedRememberedTargets(defaults: ud), "saved targets should be detected")
        let loaded = DnsGateLogic.loadRememberedState(defaults: ud)
        expect(loaded == active, "remembered state round-trip failed")

        let termActive = loaded.preparedForAppTermination(isDaemonActive: true)
        expect(termActive.restoreOnLaunch && termActive.warpOn && termActive.dnsMode == .nextdns, "termination with active toggles must schedule launch restore")

        let quitMod = DnsGateRememberedState(warpOn: true, dnsMode: .cloudflare, stoppedByModuleQuit: true, restoreOnLaunch: false)
        let termAfterQuitMod = quitMod.preparedForAppTermination(isDaemonActive: false)
        expect(!termAfterQuitMod.restoreOnLaunch && termAfterQuitMod.warpOn && termAfterQuitMod.dnsMode == .cloudflare, "termination after Quit module should not autostart on launch while keeping module-reopen targets")

        let idle = DnsGateRememberedState(warpOn: false, dnsMode: .systemDefault, stoppedByModuleQuit: false, restoreOnLaunch: false)
        let termIdle = idle.preparedForAppTermination(isDaemonActive: false)
        expect(!termIdle.restoreOnLaunch, "termination while idle must not schedule launch restore")

        let noProfileTargets = active.effectiveRestoreTargets(profileId: "")
        expect(noProfileTargets.warpOn && noProfileTargets.dnsMode == .systemDefault, "empty profile ID must fall back DNS restore target to default")

        let withProfileTargets = active.effectiveRestoreTargets(profileId: "abc123")
        expect(withProfileTargets.warpOn && withProfileTargets.dnsMode == .nextdns, "valid profile ID should preserve NextDNS restore target")

        ud.removePersistentDomain(forName: suiteName)
    }
}

func testSquaresStore() {
    let fm = FileManager.default
    let tmpDir = NSTemporaryDirectory() + "pathp-squares-\(UUID().uuidString)"
    try? fm.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: tmpDir) }
    let fileURL = URL(fileURLWithPath: tmpDir).appendingPathComponent("squares.json")

    var fakeNow = Date(timeIntervalSince1970: 1_700_000_000)
    let store = SquaresStore(fileURL: fileURL, now: { fakeNow })

    // 1. Numbering / ordering (slot 1 is index 0, newest)
    expect(store.recordCopy("first", at: fakeNow), "first copy should record")
    fakeNow = fakeNow.addingTimeInterval(10)
    expect(store.recordCopy("second", at: fakeNow), "second copy should record")
    fakeNow = fakeNow.addingTimeInterval(10)
    expect(store.recordCopy("third", at: fakeNow), "third copy should record")
    expect(store.entries.map { $0.text } == ["third", "second", "first"], "newest item must be at slot 1")
    expect(!store.recordCopy("   \n\t "), "blank whitespace should be ignored")

    // 2. Dedup moves existing item to slot 1 and refreshes its timestamp
    fakeNow = fakeNow.addingTimeInterval(30)
    expect(store.recordCopy("first", at: fakeNow), "re-copied item should record")
    expect(store.entries.map { $0.text } == ["first", "third", "second"], "dedup should move 'first' to slot 1")
    expect(store.entries[0].copiedAt == fakeNow, "dedup should refresh timestamp")

    // 3. Persistence round-trip and 0600 permissions
    let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
    let perms = (attrs?[.posixPermissions] as? NSNumber)?.intValue
    expect(perms == 0o600, "squares.json permissions should be 0600, got \(String(describing: perms))")

    let reloaded = SquaresStore(fileURL: fileURL, now: { fakeNow })
    reloaded.load()
    expect(reloaded.entries.map { $0.text } == ["first", "third", "second"], "reloaded entries mismatch")

    // 4. Retention pruning: Always keeps everything, switching to 15m prunes older items immediately
    fakeNow = fakeNow.addingTimeInterval(20 * 60) // +20 min
    reloaded.load()
    expect(reloaded.entries.count == 3, "Always retention should keep all 3 entries")

    // Add a fresh entry right now before shrinking retention to 15 min
    expect(reloaded.recordCopy("fresh", at: fakeNow), "fresh copy should record")
    reloaded.setRetention(.fifteenMinutes, at: fakeNow)
    expect(reloaded.entries.map { $0.text } == ["fresh"], "switching to 15 min should prune expired entries immediately")

    // Pruning on load after advancing past 15m
    fakeNow = fakeNow.addingTimeInterval(16 * 60)
    let reloadedAfterExpiry = SquaresStore(fileURL: fileURL, now: { fakeNow })
    reloadedAfterExpiry.load()
    expect(reloadedAfterExpiry.entries.isEmpty, "expired entries should prune on load")

    // 5. Copy/expand setting combinations (prevent dead-end Expand OFF + Copy button only)
    reloadedAfterExpiry.setExpandOnClick(true)
    reloadedAfterExpiry.setCopyMode(.expandedButtonOnly)
    expect(reloadedAfterExpiry.settings.expandOnClick && reloadedAfterExpiry.settings.copyMode == .expandedButtonOnly, "valid expandedButtonOnly state failed")
    reloadedAfterExpiry.setExpandOnClick(false)
    expect(reloadedAfterExpiry.settings.copyMode == .onFirstClick, "disabling Expand must switch copyMode back to onFirstClick")
    reloadedAfterExpiry.setCopyMode(.expandedButtonOnly)
    expect(reloadedAfterExpiry.settings.copyMode == .onFirstClick, "setting expandedButtonOnly while Expand OFF must stay onFirstClick")

    // 6. Ignored pasteboard types & caps
    expect(SquaresStore.shouldIgnorePasteboard(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]), "should ignore ConcealedType")
    expect(SquaresStore.shouldIgnorePasteboard(types: ["org.nspasteboard.AutoGeneratedType"]), "should ignore AutoGeneratedType")
    expect(SquaresStore.shouldIgnorePasteboard(types: ["public.file-url", "public.utf8-plain-text"]), "should ignore file URLs")
    expect(!SquaresStore.shouldIgnorePasteboard(types: ["public.utf8-plain-text"]), "plain text should not be ignored")

    let oversized = String(repeating: "x", count: SquaresStore.maxEntryCharacters + 500)
    expect(reloadedAfterExpiry.recordCopy(oversized, at: fakeNow), "oversized text should cap and record")
    expect(reloadedAfterExpiry.entries[0].text.count == SquaresStore.maxEntryCharacters, "entry length should be capped")

    // 7. Legacy paper.json -> squares.json migration & UserDefaults migration
    let migDir = NSTemporaryDirectory() + "pathp-squares-mig-\(UUID().uuidString)"
    try? fm.createDirectory(atPath: migDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: migDir) }
    let oldFile = URL(fileURLWithPath: migDir).appendingPathComponent("paper.json")
    let newFile = URL(fileURLWithPath: migDir).appendingPathComponent("squares.json")

    let legacyStore = SquaresStore(fileURL: oldFile, legacyFileURL: nil, now: { fakeNow })
    expect(legacyStore.recordCopy("from-legacy", at: fakeNow), "legacy record failed")
    expect(fm.fileExists(atPath: oldFile.path), "legacy paper.json should exist before migration")

    let migratedStore = SquaresStore(fileURL: newFile, now: { fakeNow })
    migratedStore.load()
    expect(migratedStore.entries.map { $0.text } == ["from-legacy"], "migrated entries mismatch")
    expect(fm.fileExists(atPath: newFile.path) && !fm.fileExists(atPath: oldFile.path), "paper.json should move cleanly to squares.json")
    let migAttrs = try? fm.attributesOfItem(atPath: newFile.path)
    let migPerms = (migAttrs?[.posixPermissions] as? NSNumber)?.intValue
    expect(migPerms == 0o600, "migrated squares.json should keep 0600 perms")

    let suiteName = "com.gefaass.pathp.test.\(UUID().uuidString)"
    if let ud = UserDefaults(suiteName: suiteName) {
        ud.set(false, forKey: "module.paper.enabled")
        ud.set(true, forKey: "module.paper.pinned")
        SquaresStore.migrateLegacyUserDefaults(defaults: ud)
        expect(ud.object(forKey: "module.paper.enabled") == nil && ud.object(forKey: "module.paper.pinned") == nil, "legacy defaults keys should be removed")
        expect(ud.object(forKey: "module.squares.enabled") as? Bool == false, "migrated enabled key mismatch")
        expect(ud.object(forKey: "module.squares.pinned") as? Bool == true, "migrated pinned key mismatch")
        // Re-running after migration must leave new paper module defaults untouched.
        ud.set(true, forKey: "module.paper.enabled")
        SquaresStore.migrateLegacyUserDefaults(defaults: ud)
        expect(ud.object(forKey: "module.paper.enabled") as? Bool == true, "re-running migration must preserve paper module defaults")
        ud.removePersistentDomain(forName: suiteName)
    }

    // Scratchpad paper.json without entries must not be moved into squares.json.
    let guardDir = NSTemporaryDirectory() + "pathp-squares-guard-\(UUID().uuidString)"
    try? fm.createDirectory(atPath: guardDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: guardDir) }
    let scratchFile = URL(fileURLWithPath: guardDir).appendingPathComponent("paper.json")
    let squaresFile = URL(fileURLWithPath: guardDir).appendingPathComponent("squares.json")
    let scratchStore = PaperStore(fileURL: scratchFile, legacyFileURL: nil)
    scratchStore.setContent("# keep", saveImmediately: true)
    let guardedSquares = SquaresStore(fileURL: squaresFile, legacyFileURL: scratchFile, now: { fakeNow })
    guardedSquares.load()
    expect(fm.fileExists(atPath: scratchFile.path) && !fm.fileExists(atPath: squaresFile.path), "SquaresStore must ignore scratchpad paper.json")
}

func testPaperStoreAndMarkdown() {
    let fm = FileManager.default
    let tmpDir = NSTemporaryDirectory() + "pathp-paper-\(UUID().uuidString)"
    try? fm.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: tmpDir) }
    let fileURL = URL(fileURLWithPath: tmpDir).appendingPathComponent("paper.json")

    let store = PaperStore(fileURL: fileURL, legacyFileURL: nil)
    store.load()
    expect(store.content.isEmpty, "initial paper content should be empty")
    expect(!store.settings.hideFromScreenCapture, "initial hideFromScreenCapture should be false")

    let mdText = """
    # Heading 1
    Some **bold**, *italic*, ***both***, ~~strike~~, and `**code**` text.
    > quote line
    - [x] done task
    1. ordered item
    [link](https://example.com) and https://example.org/test
    ```
    **inside fence**
    ```
    ---
    """
    store.setContent(mdText, saveImmediately: true)
    store.setHideFromScreenCapture(true)

    let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
    let perms = (attrs?[.posixPermissions] as? NSNumber)?.intValue
    expect(perms == 0o600, "paper.json permissions should be 0600, got \(String(describing: perms))")

    let reloaded = PaperStore(fileURL: fileURL, legacyFileURL: nil)
    reloaded.load()
    expect(reloaded.content == mdText, "reloaded paper content mismatch")
    expect(reloaded.settings.hideFromScreenCapture, "reloaded hideFromScreenCapture should be true")

    // Legacy papers.json -> paper.json migration
    let migDir = NSTemporaryDirectory() + "pathp-paper-mig-\(UUID().uuidString)"
    try? fm.createDirectory(atPath: migDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: migDir) }
    let oldPapersFile = URL(fileURLWithPath: migDir).appendingPathComponent("papers.json")
    let newPaperFile = URL(fileURLWithPath: migDir).appendingPathComponent("paper.json")
    let legacyPapers = PaperStore(fileURL: oldPapersFile, legacyFileURL: nil)
    legacyPapers.setContent("# migrated", saveImmediately: true)
    let migratedPaper = PaperStore(fileURL: newPaperFile)
    migratedPaper.load()
    expect(migratedPaper.content == "# migrated" && fm.fileExists(atPath: newPaperFile.path) && !fm.fileExists(atPath: oldPapersFile.path), "papers.json should migrate to paper.json")

    let suiteName = "com.gefaass.pathp.paper.test.\(UUID().uuidString)"
    if let ud = UserDefaults(suiteName: suiteName) {
        ud.set(false, forKey: "module.papers.enabled")
        ud.set(true, forKey: "module.papers.pinned")
        ud.set(["adbpull", "papers"], forKey: "menu.primaryModuleOrder")
        PaperStore.migrateLegacyPapersUserDefaults(defaults: ud)
        expect(ud.object(forKey: "module.papers.enabled") == nil && ud.object(forKey: "module.paper.enabled") as? Bool == false, "module.papers.enabled should migrate to module.paper.enabled")
        expect(ud.object(forKey: "module.paper.pinned") as? Bool == true, "module.papers.pinned should migrate")
        expect(ud.stringArray(forKey: "menu.primaryModuleOrder") == ["adbpull", "paper"], "primaryModuleOrder should migrate papers to paper")
        ud.removePersistentDomain(forName: suiteName)
    }

    let tokens = PaperMarkdownParser.parse(mdText)
    expect(tokens.contains { $0.kind == .heading(level: 1) }, "missing heading 1 token")
    expect(tokens.contains { $0.kind == .bold }, "missing bold token")
    expect(tokens.contains { $0.kind == .italic }, "missing italic token")
    expect(tokens.contains { $0.kind == .boldItalic }, "missing boldItalic token")
    expect(tokens.contains { $0.kind == .strikethrough }, "missing strikethrough token")
    expect(tokens.contains { $0.kind == .inlineCode }, "missing inlineCode token")
    expect(tokens.contains { $0.kind == .blockquote }, "missing blockquote token")
    expect(tokens.contains { $0.kind == .taskList(checked: true) }, "missing taskList token")
    expect(tokens.contains { $0.kind == .orderedList }, "missing orderedList token")
    expect(tokens.contains { $0.kind == .horizontalRule }, "missing horizontalRule token")
    expect(tokens.contains { $0.kind == .link(url: "https://example.com") }, "missing markdown link token")
    expect(tokens.contains { $0.kind == .link(url: "https://example.org/test") }, "missing bare url token")
    expect(tokens.contains { $0.kind == .codeBlockLine(isFence: false) }, "missing code block body token")

    // Inline code and fenced code blocks must protect inner ** markers from bold tokens.
    let protectedText = "`*not italic*` and `**not bold**`\n```\n**also not bold**\n```"
    let protectedTokens = PaperMarkdownParser.parse(protectedText)
    expect(!protectedTokens.contains { $0.kind == .bold || $0.kind == .italic }, "code spans/blocks should protect inner emphasis")
}

func testTextExtLogicAndOCR() {
    // 1. Default shortcut formatting & validation
    let def = TextExtShortcut.defaultShortcut
    expect(def.keyCode == 19, "default keyCode should be kVK_ANSI_2 (19)")
    expect(def.displayString == "\u{21E7}\u{2318}2", "default shortcut display mismatch: \(def.displayString)")
    expect(TextExtLogic.validationError(for: def) == nil, "default shortcut should be valid")

    // Bare key or Shift+key must be rejected, while F-keys or Cmd/Opt/Ctrl combos succeed.
    let bareA = TextExtShortcut(keyCode: 0, carbonModifiers: 0)
    expect(TextExtLogic.validationError(for: bareA) != nil, "bare A should be rejected")
    let shiftA = TextExtShortcut(keyCode: 0, carbonModifiers: TextExtShortcut.shiftMask)
    expect(TextExtLogic.validationError(for: shiftA) != nil, "Shift+A should be rejected")
    let f6 = TextExtShortcut(keyCode: 97, carbonModifiers: 0)
    expect(TextExtLogic.validationError(for: f6) == nil, "F6 should be valid")
    let cmdQ = TextExtShortcut(keyCode: 12, carbonModifiers: TextExtShortcut.cmdMask)
    expect(TextExtLogic.validationError(for: cmdQ) != nil, "Cmd+Q should be rejected as reserved")
    let optCmdX = TextExtShortcut(keyCode: 7, carbonModifiers: TextExtShortcut.cmdMask | TextExtShortcut.optionMask)
    expect(optCmdX.displayString == "\u{2325}\u{2318}X", "Opt+Cmd+X display mismatch: \(optCmdX.displayString)")
    expect(TextExtLogic.validationError(for: optCmdX) == nil, "Opt+Cmd+X should be valid")

    // 2. Symbolic hotkey conflict detection
    let fakeHotkeys: [String: Any] = [
        "30": ["enabled": true, "value": ["parameters": [52, 21, 1179648]]], // Shift+Cmd+4
        "64": ["enabled": false, "value": ["parameters": [32, 49, 1048576]]] // disabled Spotlight
    ]
    let shiftCmd4 = TextExtShortcut(keyCode: 21, carbonModifiers: TextExtShortcut.cmdMask | TextExtShortcut.shiftMask)
    let cmdSpace = TextExtShortcut(keyCode: 49, carbonModifiers: TextExtShortcut.cmdMask)
    expect(TextExtLogic.checkSymbolicHotKeys(fakeHotkeys, matches: shiftCmd4), "enabled Shift+Cmd+4 should conflict")
    expect(!TextExtLogic.checkSymbolicHotKeys(fakeHotkeys, matches: cmdSpace), "disabled Cmd+Space should not conflict")
    expect(!TextExtLogic.checkSymbolicHotKeys(fakeHotkeys, matches: def), "default Shift+Cmd+2 should not conflict")

    // 3. UserDefaults persistence round-trip
    let suiteName = "com.gefaass.pathp.textext.test.\(UUID().uuidString)"
    if let ud = UserDefaults(suiteName: suiteName) {
        expect(TextExtLogic.loadShortcut(defaults: ud) == def, "fresh defaults should load Shift+Cmd+2")
        TextExtLogic.saveShortcut(optCmdX, defaults: ud)
        expect(TextExtLogic.loadShortcut(defaults: ud) == optCmdX, "saved shortcut round-trip failed")
        TextExtLogic.clearShortcut(defaults: ud)
        expect(TextExtLogic.loadShortcut(defaults: ud) == def, "cleared defaults should return Shift+Cmd+2")
        ud.removePersistentDomain(forName: suiteName)
    }

    // 4. Vision OCR warm-up and synthetic high-contrast bitmap
    TextExtOCR.warmUpIfNeeded()
    TextExtOCR.warmUpIfNeeded()
    let width = 640
    let height = 140
    let cs = CGColorSpaceCreateDeviceRGB()
    if let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) {
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 48, nil)
        let attr = NSAttributedString(
            string: "PATHP OCR 2026",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            ]
        )
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: 32, y: 50)
        CTLineDraw(line, ctx)
        if let cgImage = ctx.makeImage() {
            let recognized = (try? TextExtOCR.recognizeText(in: cgImage)) ?? ""
            expect(recognized.contains("PATHP") && recognized.contains("2026"), "Vision OCR failed on synthetic image: '\(recognized)'")
        } else {
            expect(false, "failed to create synthetic CGImage")
        }
    }
}

func testPathcopPrefsDefaults() {
    let def = PathcopPrefs()
    expect(def.enabled, "enabled should default true")
    expect(def.copyPath && def.pathQuoteSpaces && !def.pathMultiline, "Copy Path defaults mismatch")
    expect(def.copyContents && def.contentsMarkdownFences && !def.contentsIncludeHidden, "Copy Contents defaults mismatch")
    expect(!def.copyTree && !def.treeIncludeDates && !def.treeIncludeHidden, "Copy Tree defaults mismatch")
    expect(!def.copyFilename && !def.filenameKeepExtension && !def.filenameMultiline, "Copy Filename defaults mismatch")

    let emptyJSON = "{}".data(using: .utf8)!
    let decoded = try? JSONDecoder().decode(PathcopPrefs.self, from: emptyJSON)
    expect(decoded == def, "partial JSON decode should match PathcopPrefs defaults")
}

func testCoordinatorMenuLogic() {
    let allIds = ["adbpull", "adbpush", "pathcop", "byper", "dnsgate", "squares", "paper", "textext"]
    let eligibleIds = ["adbpull", "adbpush", "pathcop", "dnsgate", "squares", "paper", "textext"]
    let suiteName = "com.gefaass.pathp.menu.test.\(UUID().uuidString)"
    guard let ud = UserDefaults(suiteName: suiteName) else {
        expect(false, "failed to create test UserDefaults suite")
        return
    }
    defer { ud.removePersistentDomain(forName: suiteName) }

    // 1. Popover ordering & preserving hidden/disabled slots on partial reorder
    expect(CoordinatorMenuLogic.orderedModuleIds(allIds: allIds, defaults: ud) == allIds, "fresh order should match default module list")
    expect(!CoordinatorMenuLogic.isHiddenInMenu("paper", defaults: ud), "modules should default visible in menu")
    CoordinatorMenuLogic.setHiddenInMenu("byper", hidden: true, defaults: ud)
    expect(CoordinatorMenuLogic.isHiddenInMenu("byper", defaults: ud), "hidden flag should persist")

    let visibleSubset = ["adbpull", "adbpush", "pathcop", "dnsgate", "squares", "paper", "textext"]
    let reorderedVisible = ["paper", "textext", "adbpull", "adbpush", "pathcop", "dnsgate", "squares"]
    let fullAfter = CoordinatorMenuLogic.saveReorderedVisibleIds(reorderedVisible, allIds: allIds, defaults: ud)
    expect(fullAfter == ["paper", "textext", "adbpull", "byper", "adbpush", "pathcop", "dnsgate", "squares"], "hidden/non-menu slot (byper) should stay in its relative position")
    expect(CoordinatorMenuLogic.orderedModuleIds(allIds: allIds, defaults: ud) == fullAfter, "saved popover order should round-trip")

    // 2. Standalone #N menubar icons: sequential vs custom numbering & reordering
    var settings = CoordinatorMenuLogic.loadMenubarIconSettings(eligibleIds: eligibleIds, defaults: ud)
    expect(settings.numberingMode == .sequential, "menubar icon numbering should default to sequential")
    expect(settings.order == eligibleIds, "menubar icon order should default to eligibleIds")
    expect(settings.enabledIds.isEmpty, "menubar icons should default disabled")

    CoordinatorMenuLogic.setMenubarIconEnabled(true, for: "squares", in: &settings, eligibleIds: eligibleIds)
    CoordinatorMenuLogic.setMenubarIconEnabled(true, for: "paper", in: &settings, eligibleIds: eligibleIds)
    CoordinatorMenuLogic.setMenubarIconEnabled(true, for: "dnsgate", in: &settings, eligibleIds: eligibleIds)

    let enabledMods = Set(eligibleIds)
    let seqBadges = CoordinatorMenuLogic.resolvedMenubarIconBadges(settings: settings, eligibleIds: eligibleIds, enabledModuleIds: enabledMods)
    expect(seqBadges == [
        MenubarIconBadge(moduleId: "dnsgate", number: 1),
        MenubarIconBadge(moduleId: "squares", number: 2),
        MenubarIconBadge(moduleId: "paper", number: 3)
    ], "sequential badges should follow order and number 1..N")

    // Reorder paper above squares
    expect(CoordinatorMenuLogic.moveMenubarModule(id: "paper", direction: -1, in: &settings, eligibleIds: eligibleIds), "move up should succeed")
    let seqAfterMove = CoordinatorMenuLogic.resolvedMenubarIconBadges(settings: settings, eligibleIds: eligibleIds, enabledModuleIds: enabledMods)
    expect(seqAfterMove == [
        MenubarIconBadge(moduleId: "dnsgate", number: 1),
        MenubarIconBadge(moduleId: "paper", number: 2),
        MenubarIconBadge(moduleId: "squares", number: 3)
    ], "sequential badges should renumber after moving paper up")

    // Disabled module should drop out and sequential slots should compact
    let withoutDnsGate = enabledMods.subtracting(["dnsgate"])
    let compacted = CoordinatorMenuLogic.resolvedMenubarIconBadges(settings: settings, eligibleIds: eligibleIds, enabledModuleIds: withoutDnsGate)
    expect(compacted == [
        MenubarIconBadge(moduleId: "paper", number: 1),
        MenubarIconBadge(moduleId: "squares", number: 2)
    ], "disabling dnsgate should compact sequential #N badges")

    // Custom numbering mode preserves user-assigned numbers and list order
    settings.numberingMode = .custom
    CoordinatorMenuLogic.setCustomNumber(7, for: "paper", in: &settings, eligibleIds: eligibleIds)
    CoordinatorMenuLogic.setCustomNumber(3, for: "squares", in: &settings, eligibleIds: eligibleIds)
    CoordinatorMenuLogic.setCustomNumber(9, for: "dnsgate", in: &settings, eligibleIds: eligibleIds)
    CoordinatorMenuLogic.saveMenubarIconSettings(settings, eligibleIds: eligibleIds, defaults: ud)

    let reloaded = CoordinatorMenuLogic.loadMenubarIconSettings(eligibleIds: eligibleIds, defaults: ud)
    let customBadges = CoordinatorMenuLogic.resolvedMenubarIconBadges(settings: reloaded, eligibleIds: eligibleIds, enabledModuleIds: enabledMods)
    expect(customBadges == [
        MenubarIconBadge(moduleId: "dnsgate", number: 9),
        MenubarIconBadge(moduleId: "paper", number: 7),
        MenubarIconBadge(moduleId: "squares", number: 3)
    ], "custom badges should persist order and custom #N numbers")
    _ = visibleSubset
}

@main
enum TestRunner {
    static func main() {
        testParseAdbDevices()
        testNtfsScanner()
        testPullPlannerNoNestingAndSkipNomedia()
        testEffectiveDestinationAndStructure()
        testValidatePullPaths()
        testValidatePushPathsAndDf()
        testSha256ManifestAndNfcComparison()
        testShellQuoteAndFormatting()
        testParseRemoteEntriesAndPathKind()
        testCharacterizationEdgeCases()
        testRunProcessDoesNotLeakFileDescriptors()
        testRemotePathKindSurfacesErrors()
        testProcessTrackerCancelRace()
        testDnsGateLogic()
        testSquaresStore()
        testPaperStoreAndMarkdown()
        testTextExtLogicAndOCR()

        testPathcopPrefsDefaults()
        testCoordinatorMenuLogic()

        if failures > 0 {
            fputs("\(failures) test(s) failed.\n", stderr)
            exit(1)
        }
        print("all tests passed")
    }
}
