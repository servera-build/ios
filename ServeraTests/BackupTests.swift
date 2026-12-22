import Foundation
import Testing
@testable import Servera

/// What a page of backups says, case by case as the dashboard's words.test.ts, reasons.test.ts and moments.test.ts.
struct BackupTests {
    private static let now = local(2026, 12, 22, 14, 20)
    private var now: Date { Self.now }

    private static func local(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ m: Int = 0, _ s: Double = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: m))!.addingTimeInterval(s)
    }

    private func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }

    private func backup(_ hours: Double, kind: String = "logical", status: String = "succeeded", detail: String = "", trigger: String = "schedule",
                        finished: Double? = nil, offsite: String = "uploaded", offsiteAt: Double? = nil, offsiteDetail: String = "") -> KeptBackup {
        KeptBackup(id: "\(kind)-\(hours)", kind: kind, status: status, statusDetail: detail, trigger: trigger, sizeBytes: 1, createdAt: ago(hours),
                   finishedAt: ago(finished ?? hours - 0.01), offsiteStatus: offsite, offsiteAt: offsiteAt.map(ago), offsiteDetail: offsiteDetail, volumeId: nil)
    }

    private func test(_ hours: Double, _ status: String, _ detail: String = "", tables: Int? = nil, rows: Int? = nil) -> RestoreTest {
        RestoreTest(id: "\(status)-\(hours)", status: status, detail: detail, tables: tables, rows: rows, durationMs: nil, startedAt: ago(hours), finishedAt: status == "running" ? nil : ago(hours))
    }

    /// A schedule whose last run was 5 hours ago.
    private var daily: ServiceConfig.Backup {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let at = utc.dateComponents([.hour, .minute], from: ago(5))
        var rules = ServiceConfig.Backup()
        rules.schedule = "\(at.minute!) \(at.hour!) * * *"
        return rules
    }

    private func page(_ list: [KeptBackup] = [], _ recovery: RecoveryState = RecoveryState(), tests: [RestoreTest]? = [], unscheduled: Bool = false,
                      running: Bool = true, away: ServerAway? = nil, asked: Bool = false) -> BackupHeadline {
        Protection(list: list, recovery: recovery, tests: tests, rules: unscheduled ? .init() : daily, running: running, away: away, asked: asked).headline(now: now)
    }

    private func plain(_ text: String?) -> String? { text?.replacing("\u{00a0}", with: " ") }
    private func facts(_ page: BackupHeadline) -> [String] { page.facts.map { plain($0.text)! } }
    private func day(_ hours: Double) -> String { plain(BackupTime.inSentence(ago(hours), now: now))! }
    private func since(_ hours: Double) -> String { plain(BackupTime.sinceThen(ago(hours), now: now))! }

    private var pitr: RecoveryState { RecoveryState(pitr: true, earliest: Self.local(2026, 12, 12, 14, 2, 11)) }

    @Test func knowsAFileByItsChecksum() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("abc".utf8).write(to: file)
        #expect(try await BackupFile.checksum(file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // Longer than the piece that is read at a time.
        try Data(repeating: 0x61, count: 3_000_000).write(to: file)
        #expect(try await BackupFile.checksum(file) == "2a152c894398719c0570f83fac34ac03a0f6e8e474b995c2403aa5434f7b9dd4")
    }

    @Test func saysFromWhenTheDataCanBeBroughtBack() {
        let whole = page([backup(5)], pitr, tests: [test(48, "succeeded")])
        #expect(whole.tone == .success)
        #expect(plain(whole.title) == "Can go back to any second since 12 December, 14:03")
        #expect(facts(whole) == ["Test restore passed 2 days ago"])
        #expect(plain(page([backup(1)], RecoveryState(pitr: true, earliest: ago(2.5))).title) == "Can go back to any second since 11:50")

        var stopped = pitr
        stopped.binlog = .init(enabled: true, latest: ago(3), shippedAt: ago(2), error: nil)
        let until = page([backup(5)], stopped, running: false)
        #expect(until.tone == .neutral)
        #expect(plain(until.title) == "Can go back to any second from 12 December, 14:03 to \(day(3))")

        #expect(page([backup(5)]).title == "Backed up 5 hr ago")
        #expect(facts(page([backup(5)], RecoveryState(offsite: false))) == ["No test restore yet"])
        // The row under it says that nothing is copied elsewhere; that a copy is still missing no row says.
        #expect(!facts(page([backup(5, offsite: "none")], RecoveryState(offsite: false))).joined().contains(/elsewhere|only/))
        #expect(facts(page([backup(5, offsite: "none")])).contains("Not copied elsewhere yet"))
        #expect(facts(page([backup(5)], RecoveryState(pitr: true, archiving: true))).contains("Point-in-time recovery is starting"))
    }

    @Test func isNotGreenWhenTheScheduleFellBehind() {
        #expect(page([backup(80)]).tone == .warning)
        #expect(facts(page([backup(80)], unscheduled: true)) == ["No backups are scheduled"])
        #expect(facts(page([backup(80)], running: false)) == ["The next one is made when it runs again", "No test restore yet"])
    }

    @Test func saysAScheduleOfOnesOwnAsTheDashboardDoes() {
        #expect(BackupSchedule.words("0 3 * * 1") == "Mondays at 03:00 UTC")
        #expect(BackupSchedule.words(" 30 1,13 * * 1-5 ") == "30 1,13 * * 1-5 UTC")
        #expect(BackupSchedule.words(nil) == "Never")
    }

    @Test func saysWhenThereIsNothingYet() {
        #expect(page().title == "No backup yet")
        #expect(page(unscheduled: true).title == "Not backed up")
        #expect(page([backup(0, status: "running")]).title == "Making the first backup…")
        #expect(page(asked: true).busy)
        #expect(page([backup(1, kind: "base")]).title == "No backup yet")
    }

    @Test func saysThatAPartOfTheLogIsMissing() {
        var gap = pitr
        (gap.archiving, gap.wholeSince) = (true, ago(200))
        #expect(facts(page([backup(5)], gap, tests: [test(48, "succeeded")])) == ["Before that, a part of the log is missing", "Test restore passed 2 days ago"])
        gap.earliest = nil
        #expect(facts(page([backup(5)], gap)).first == "Point-in-time recovery is starting again")
    }

    @Test func troubleLeadsWithItsReasonAndWhatStillHolds() {
        let failed = backup(5, status: "failed", detail: "no space left on device")
        let one = page([failed, backup(29)])
        #expect(one.tone == .danger)
        #expect(one.title == "The last backup failed")
        #expect(one.aside == "5 hr ago")
        #expect(one.trouble?.reason == "The server’s disk is full. Make room on it, then try again.")
        #expect(facts(one) == ["The newest good backup is from \(day(29))."])
        #expect(facts(page([failed])) == ["There is no good backup yet."])
        #expect(facts(page([failed], pitr)) == ["You can still go back to any second since 12 December, 14:03."])
        #expect(facts(page([backup(5)], tests: [test(3, "failed"), test(192, "succeeded")])) == ["One passed 8 days ago."])
        #expect(facts(page([backup(5)], tests: [test(0, "running"), test(3, "failed")])) == ["Testing again…"])
    }

    @Test func whatGoesOnFailingSaysSinceWhen() {
        let list = [backup(5, offsite: "failed", offsiteDetail: "refused"), backup(29, offsiteAt: 28)]
        let copies = page(list)
        #expect(copies.title == "Copies elsewhere are failing")
        #expect(copies.aside == nil)
        #expect(facts(copies) == ["No backup has reached it since \(since(28))."])
        #expect(facts(page([list[0]])) == ["No backup has reached it yet."])
        #expect(page(list, tests: [test(3, "failed")]).more.map { plain($0.time(now: now)) } == ["since \(since(28))"])
        let wal = RecoveryState(walShipping: .init(archiveBytes: nil, lastShippedAt: ago(4), lastError: "connect box:22: i/o timeout"))
        #expect(facts(page([backup(5, offsiteAt: 5)], wal)) == ["No changes have reached it since \(since(4))."])
    }

    @Test func aFailedRestoreIsNewsForADayAndForAnHourWhereNothingChanged() {
        func after(_ kind: String, _ error: String, _ hours: Double = 0.5) -> BackupHeadline {
            page([backup(5)], RecoveryState(restore: .init(kind: kind, startedAt: ago(hours), finishedAt: ago(hours), error: error)))
        }
        #expect(facts(after("moment", "node is offline")) == ["The database itself was not changed."])
        #expect(after("moment", "node is offline").trouble?.reason == "Its server is offline.")
        #expect(after("import", "FATAL:  password authentication failed for user \"a\"").title == "The last import failed")
        #expect(after("import", "FATAL:  password authentication failed for user \"a\"", 2).title == "Backed up 5 hr ago")
        #expect(after("backup", "out of disk", 2).title == "The last restore failed")
        #expect(after("backup", "out of disk", 25).title == "Backed up 5 hr ago")
    }

    @Test func saysWhereARestoreEndedThatCouldNotGoUpToItsMoment() {
        var short = RecoveryState(pitr: true, earliest: ago(60), restore: .init(kind: "moment", to: ago(2), startedAt: ago(1), finishedAt: ago(1), short: true, reached: Self.local(2026, 12, 22, 6, 54, 50)))
        let early = page([backup(5), backup(29, kind: "base")], short)
        #expect(early.title == "The last restore ended early")
        #expect(plain(early.trouble?.reason) == "The new database goes only up to today, 06:54:50: a part of the log is missing.")
        #expect(facts(early) == ["From the next full copy on, any second can be reached again."])
        #expect(facts(page([backup(0.5, kind: "base", finished: 0.5), backup(5)], short)) == ["Any second since \(since(0.5)) can be reached."])
        short.restore?.reached = nil
        #expect(page([], short).trouble?.reason == "The new database ends before the moment you chose: a part of the log is missing.")
    }

    @Test func aRestoreLeadsWhileItRuns() {
        let doing = page([backup(5)], RecoveryState(restore: .init(kind: "moment", to: Self.local(2026, 12, 22, 14, 2, 11), startedAt: ago(0.05))))
        #expect(doing.busy)
        #expect(doing.title == "Restoring…")
        #expect(facts(doing) == ["A new database, as it was today, 14:02:11", "Started 3 min ago"])
    }

    @Test func aServerThatDoesNotAnswerIsNeverGreen() {
        let on = RecoveryState(pitr: true, earliest: ago(100))
        let heard = page([backup(3)], on, running: false, away: ServerAway(server: "node2", since: ago(1)))
        #expect(heard.tone == .neutral)
        #expect(plain(heard.title) == "Can go back to any second from \(since(100)) to \(day(1))")
        #expect(facts(heard) == ["node2 does not answer", "No test restore yet"])
        #expect(page([backup(3)], on, running: false, away: ServerAway(server: "node2")).title == "Backed up 3 hr ago")
        #expect(facts(page([backup(3, status: "failed", detail: "x")], on, running: false, away: ServerAway(server: "node2", since: ago(1)))) == ["node2 does not answer: nothing can be restored until it does."])
    }

    @Test func givesAReasonOnce() {
        let gone = "the database was not running on its server"
        let said = page([backup(1, status: "failed", detail: gone), backup(2, kind: "base", status: "failed", detail: gone)], RecoveryState(pitr: true), tests: [test(3, "failed", "the checksum is wrong")])
        #expect(said.trouble?.reason == "The database was not running on its server")
        #expect(said.more.map(\.reason) == ["", "The checksum is wrong"])
    }

    @Test func theFirstStepMendsWhatIsWrong() {
        let good = BackupReach(good: backup(5)), none = BackupReach()
        func step(_ t: BackupTrouble.Kind?, _ can: BackupReach, scheduled: Bool = true, storage: Bool = true, restore: Bool = true) -> BackupStep? {
            Protection.firstStep(t, can, scheduled: scheduled, storage: storage, restore: restore)
        }
        #expect(step(.base, none) == .base)
        #expect(step(.test, good) == .test)
        #expect(step(.copy, good) == .copy)
        #expect(step(.log, good, storage: false) == .restore)
        #expect(step(nil, none) == .backup)
        #expect(step(.backup, none, scheduled: false) == .daily)
        #expect(step(.restore, BackupReach(from: ago(50))) == .restore)
        #expect(step(nil, good, restore: false) == nil)
    }

    @Test func countsWhatTheEngineKeeps() {
        #expect(test(1, "succeeded", tables: 28, rows: 1330).counted(engine: "postgres") == "28 tables, 1,330 rows")
        #expect(test(1, "succeeded", tables: 2, rows: 301).counted(engine: "mongo") == "2 collections, 301 documents")
        #expect(test(1, "succeeded", tables: 0, rows: 5).counted(engine: "redis") == "5 keys")
        #expect(test(1, "succeeded", tables: 0, rows: 0).counted(engine: "redis") == nil)
    }

    // MARK: Reasons

    @Test(arguments: [
        ("dump exited with code 1: pg_dump: error: could not write to file: No space left on device", "The server’s disk is full. Make room on it, then try again."),
        ("restore failed: exit 1: pg_restore: error: could not execute query: ERROR:  extension \"vector\" is not available", "The extension vector is missing in the database’s image."),
        ("dump exited with code 137: ", "It was stopped from outside, most likely for lack of memory."),
        ("dump exited with code 1: pg_dump: error: could not receive data from WAL stream", "Could not receive data from WAL stream"),
        ("dump exited with code 1: ", "The server gave no reason."),
        ("node1 keeps this backup and is offline", "node1 keeps this backup and is offline"),
        ("the backup's file on this server is damaged, and its copy elsewhere could not be read: s3 get backups/e/s/20261222T054508Z.dump.age: 507 Insufficient Storage",
         "The backup’s file on this server is damaged, and its copy elsewhere could not be read: 507 Insufficient Storage"),
        ("replay the binary log: binlog.000006: the backup's file is not on this server, and its copy elsewhere could not be read: decrypt b/e/s/binlog.000006.age: Please reduce your request rate.",
         "A file of the log is not on this server, and its copy elsewhere could not be read: the storage is too busy right now."),
    ])
    func saysWhySomethingFailed(_ error: String, _ words: String) { #expect(BackupReason.of(error) == words) }

    @Test(arguments: [
        ("pg_dump: error: connection to server at \"db.example.com\" (203.0.113.7), port 5432 failed: Connection refused", "The other database refuses the connection. Check its address and its port.", true),
        ("ERROR 2005 (HY000): Unknown MySQL server host 'no-such.test' (-2)", "There is no server named no-such.test.", true),
        ("Could not connect to Valkey at no-such.test:6379: Name does not resolve", "There is no server named no-such.test.", true),
        ("ERROR 2003 (HY000): Can't connect to MySQL server on 'h:1' (110)", "The other database does not answer. Check its address, and that it lets this server in.", true),
        ("nothing was changed: ERROR 1045 (28000): Access denied for user 'a'@'10.0.0.1' (using password: YES)", "The other database refuses this user or password.", true),
        ("pg_dump: error: aborting because of server version mismatch pg_dump: detail: server version: 18.1 (Debian 18.1-1.pgdg13+1); pg_dump version: 17.6",
         "The other database is PostgreSQL 18, this one 17. It can only be copied into one that is as new.", true),
        ("psql: error: connection to server at \"127.0.0.1\", port 5432 failed: Connection refused", "The database did not answer.", false),
        ("safety backup failed, nothing was copied: write x: no space left on device", "What it holds now could not be backed up first. The server’s disk is full. Make room on it, then try again.", true),
    ])
    func saysWhyAnImportFailed(_ error: String, _ words: String, _ unchanged: Bool) {
        let failure = BackupReason.restore("import", error)
        #expect(failure.reason == words)
        #expect(failure.unchanged == unchanged)
    }

    @Test func checksAnAddressForWhatCanBeSeenInIt() {
        #expect(BackupReason.address("postgres://u:p%40@db.example.com:5432/shop?sslmode=require", engine: "postgres") == nil)
        #expect(BackupReason.address("mongodb+srv://u:p@cluster0.example.net", engine: "mongo") == nil)
        #expect(BackupReason.address("redis://:p@[2001:db8::1]:6379", engine: "redis") == nil)
        #expect(BackupReason.address("mysql://u:p@h/x", engine: "postgres") == "It begins with postgresql://")
        #expect(BackupReason.address("postgresql://u:p@:5432/x", engine: "postgres") == "It names no server")
        #expect(BackupReason.address("postgresql://u:p@localhost:5432/x", engine: "postgres") == "localhost is this database itself: enter an address its server can reach")
        #expect(BackupReason.address("postgresql://u:p@postgres.railway.internal:5432/railway", engine: "postgres", railway: "DATABASE_PUBLIC_URL") == "postgres.railway.internal only works inside Railway: use DATABASE_PUBLIC_URL")
    }

    // MARK: Moments

    @Test func theBackupOfAMomentIsTheOneMadeInThatSecond() {
        let at = Self.local(2026, 12, 22, 3)
        func made(_ date: Date, kind: String = "logical", status: String = "succeeded") -> KeptBackup {
            KeptBackup(id: "\(date)", kind: kind, status: status, statusDetail: nil, trigger: nil, sizeBytes: 1, createdAt: date, finishedAt: date, offsiteStatus: nil, offsiteAt: nil, offsiteDetail: nil, volumeId: nil)
        }
        let list = [made(at.addingTimeInterval(0.4)), made(at.addingTimeInterval(3600), status: "failed"), made(at.addingTimeInterval(7200), kind: "base")]
        #expect(list.at(at.addingTimeInterval(1)) == list[0])
        for other in [0, 3600, 7200.0] { #expect(list.at(at.addingTimeInterval(other)) == nil) }
    }

    @Test func aRestoredDatabaseIsNamedByItsMoment() {
        func name(_ of: String, _ at: Date) -> String { Clocks.restoredName(of, at: at, now: now) }
        let noon = Self.local(2026, 12, 22, 12)
        #expect(name("PostgreSQL", Self.local(2026, 12, 22, 11, 56, 40)) == "11:56 PostgreSQL")
        #expect(name("PostgreSQL", Self.local(2026, 12, 21, 23, 5)) == "21 Dec 23:05 PostgreSQL")
        // Restored again, it is still of the same one.
        #expect(name("21 Dec 23:05 PostgreSQL", noon) == "12:00 PostgreSQL")
        #expect(name("20 Dec 05:20 UTC PostgreSQL", noon) == "12:00 PostgreSQL")
        #expect(name("\(name("PostgreSQL", Self.local(2026, 9, 3, 4, 5)))", noon) == "12:00 PostgreSQL")
    }

    /// A restore goes on when only its answer was lost, and never began when the request did not arrive.
    @Test @MainActor func theAnswerWasCutOff() {
        #expect(BackupKeeper.isCut(URLError(.networkConnectionLost)))
        #expect(BackupKeeper.isCut(URLError(.timedOut)))
        #expect(BackupKeeper.isCut(APIError(status: 502, message: nil)))
        #expect(!BackupKeeper.isCut(URLError(.cannotConnectToHost)))
        #expect(!BackupKeeper.isCut(URLError(.notConnectedToInternet)))
        #expect(!BackupKeeper.isCut(APIError(status: 409, message: "already restoring")))
        #expect(!BackupKeeper.isCut(APIError(status: 500, message: nil)))
    }
}
