import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../auth/models.dart';
import '../format/units.dart';

/// The device's own database. This is the source of truth while Ignace is out
/// at the farm with no signal, and while Israel is counting an offering in a
/// building with thick walls.
///
/// Two tables matter:
///   - `outbox`   : actions waiting to be sent to the server. Append-only.
///   - `entries`  : a local, readable view of what has been recorded so the
///                  UI can show totals instantly without waiting for a server.
///
/// Nothing here is ever UPDATEd in a way that loses history. An "undo" writes
/// a new reversing row, exactly as the server-side ledger does.
class LocalDb {
  LocalDb._(this._db);

  final Database _db;
  static const _uuid = Uuid();

  /// [path] overrides where the file lives. Tests pass
  /// `inMemoryDatabasePath`; the app never passes anything.
  static Future<LocalDb> open({String? path}) async {
    // On web there is no filesystem: the wasm factory treats the path as an
    // opaque IndexedDB key, and asking it for a databases directory throws.
    // Everywhere else the file belongs in the platform's databases directory.
    path ??= kIsWeb ? 'kaj.db' : p.join(await getDatabasesPath(), 'kaj.db');

    final db = await openDatabase(
      path,
      version: 14,
      onCreate: (db, version) async {
        await _createSchema(db, version);
        await _createIdentitySchema(db);
        await _createClosureSchema(db);
        await _createNamingSchema(db);
        await _createFarmSchema(db);
        await _createCaptureSchema(db);
        await _createPrefsSchema(db);
        await _createShelfSchema(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // v1 -> v2: who this device belongs to, and which businesses they can
        // open while offline. Nothing already recorded is touched.
        if (oldVersion < 2) await _createIdentitySchema(db);
        // v2 -> v3: the day-closing habit and the streak it earns.
        if (oldVersion < 3) await _createClosureSchema(db);
        // v3 -> v4: entries carry the name and the characteristics the person
        // typed, and the chart of accounts is cached so the categories are
        // still offerable with no signal.
        if (oldVersion < 4) await _upgradeToNaming(db);
        // v4 -> v5: sacks and birds, which are counted on a device that has
        // been out of range since Tuesday.
        if (oldVersion < 5) await _createFarmSchema(db);
        // v5 -> v6: photographs taken before there was any signal to send
        // them with. The bytes wait here rather than in memory, because the
        // app being closed is the normal end of a market day.
        if (oldVersion < 6) await _createCaptureSchema(db);
        // v6 -> v7: what the phone read off a photograph before it had any
        // signal to send it with. Kept beside the bytes so a picture that
        // waits three days in a pocket does not lose its reading.
        //
        // `>= 6` and not just `< 7`: a device coming from v5 or below has just
        // been given the whole capture schema by the line above, and that
        // already has the column. Adding it again is a duplicate-column error
        // that fails the open — which is every older phone in the field, on
        // the update that ships this.
        if (oldVersion >= 6 && oldVersion < 7) {
          await db
              .execute('ALTER TABLE pending_captures ADD COLUMN ocr_text TEXT');
        }
        // v7 -> v8: the palette a business chose. Cached with the rest of the
        // org row so the app opens in the right colour with no signal — a
        // theme fetched over the network would mean every home screen
        // flashing its old colour first.
        //
        // `>= 2` for the same reason `ocr_text` above needs `>= 6`, and it is
        // worth stating because the trap is not obvious and this project has
        // fallen into it once already: a device coming from v1 has just been
        // handed the whole identity schema by the first line of this method,
        // and that `CREATE TABLE cached_orgs` already includes this column.
        // Adding it again is a duplicate-column error, and a failed migration
        // here is not a missing colour — it is an app that will not open at
        // all, on the oldest phones in the field.
        if (oldVersion >= 2 && oldVersion < 8) {
          await db.execute('ALTER TABLE cached_orgs ADD COLUMN theme TEXT');
        }
        // v8 -> v9: device preferences — today only the language. A new
        // table, so no duplicate-column trap this time: CREATE TABLE on a
        // device that somehow has it already would throw, hence IF NOT
        // EXISTS, which the CREATEs above predate but this one can use.
        if (oldVersion < 9) {
          await db.execute(
              'CREATE TABLE IF NOT EXISTS device_prefs (k TEXT PRIMARY KEY, v TEXT)');
        }
        // v9 -> v10: whether a business has been frozen by the platform (049).
        // Cached with the rest of the org row so the read-only banner shows the
        // instant a business opens, with no signal.
        //
        // `>= 2` for the reason `theme` needed it: a device coming from v1 was
        // just handed the whole identity schema by the first line of this
        // method, and that `CREATE TABLE cached_orgs` already includes this
        // column — adding it again is a duplicate-column error that would keep
        // the oldest phones from opening at all.
        if (oldVersion >= 2 && oldVersion < 10) {
          await db.execute(
              'ALTER TABLE cached_orgs ADD COLUMN suspended INTEGER NOT NULL DEFAULT 0');
        }
        // v10 -> v11: which plan the platform put the business on (065).
        // Cached with the org row so the settings screen says "Kaj Pro"
        // with no signal. Same `>= 2` guard as the two columns above, for
        // the same reason: a device from v1 has just been given the whole
        // table, column included.
        if (oldVersion >= 2 && oldVersion < 11) {
          await db.execute(
              "ALTER TABLE cached_orgs ADD COLUMN plan TEXT NOT NULL DEFAULT 'free'");
        }
        // v11 -> v12: the owner's name (100), under each business in the
        // picker. Same `>= 2` guard as the columns above, for the same
        // reason.
        if (oldVersion >= 2 && oldVersion < 12) {
          await db.execute('ALTER TABLE cached_orgs ADD COLUMN owner_name TEXT');
        }
        // v12 -> v13: an action the server refused for good (101: stock
        // that is not there) is marked, kept for the owner to read, and no
        // longer retried. Asked of the table itself rather than assumed
        // from the version: adding a column twice, or to a table that is not
        // there, fails the open — and an app that will not open is the worst
        // outcome on the oldest phones.
        if (oldVersion < 13) {
          final columns = await db.rawQuery('PRAGMA table_info(outbox)');
          if (columns.isNotEmpty &&
              !columns.any((c) => c['name'] == 'refused_at')) {
            await db.execute('ALTER TABLE outbox ADD COLUMN refused_at TEXT');
          }
        }
        // v13 -> v14: the till's catalogue as the server last listed it, so
        // an offline cold start still has its articles and their stock. A
        // new table (IF NOT EXISTS): nothing already on the phone is touched.
        if (oldVersion < 14) await _createShelfSchema(db);
      },
    );
    return LocalDb._(db);
  }

  /// Releases the file. The app never calls this — the database lives as long
  /// as the process — but tests need each case to start from nothing.
  Future<void> close() => _db.close();

  /// Preferences that belong to the device, not to any account: today only
  /// the language. Kept here rather than in shared_preferences so the whole
  /// of what a device knows lives in one file with one migration story.
  static Future<void> _createPrefsSchema(Database db) async {
    await db.execute(
        'CREATE TABLE IF NOT EXISTS device_prefs (k TEXT PRIMARY KEY, v TEXT)');
  }

  /// The till's catalogue (shop and farm), as the server last listed it:
  /// only what « Vente » reads — no buying price, which an employee's
  /// phone has no need to keep. `read_at` is when that list was asked for:
  /// a sale this phone sent after it is not in its counts yet.
  static Future<void> _createShelfSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cached_products (
        org_id        TEXT NOT NULL,
        product_id    TEXT NOT NULL,
        name          TEXT NOT NULL,
        barcode       TEXT,
        sale_price    REAL NOT NULL DEFAULT 0,
        quantity      REAL NOT NULL DEFAULT 0,
        unit          TEXT,
        is_ingredient INTEGER NOT NULL DEFAULT 0,
        is_service    INTEGER NOT NULL DEFAULT 0,
        price_from    INTEGER NOT NULL DEFAULT 0,
        stock_tracked INTEGER NOT NULL DEFAULT 1,
        photo_key     TEXT,
        read_at       TEXT NOT NULL,
        PRIMARY KEY (org_id, product_id)
      )
    ''');
  }

  /// The device_prefs keys that belong to the person signed in rather than
  /// to the device — the owner's dial for them, per business — and go with
  /// them at sign-out ([clearIdentity]).
  static const personalPrefPrefix = 'mine:';

  Future<String?> readPref(String key) async {
    final rows =
        await _db.query('device_prefs', where: 'k = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return rows.first['v'] as String?;
  }

  /// Null deletes: "follow the phone" is the absence of a choice, and a row
  /// holding null would make every reader distinguish two kinds of nothing.
  Future<void> writePref(String key, String? value) async {
    if (value == null) {
      await _db.delete('device_prefs', where: 'k = ?', whereArgs: [key]);
    } else {
      await _db.insert('device_prefs', {'k': key, 'v': value},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  static Future<void> _createSchema(Database db, int version) async {
    // Actions the device has taken that the server hasn't confirmed yet.
    await db.execute('''
      CREATE TABLE outbox (
        client_uuid   TEXT PRIMARY KEY,
        org_id        TEXT NOT NULL,
        action        TEXT NOT NULL,
        payload       TEXT NOT NULL,
        created_at    TEXT NOT NULL,
        synced_at     TEXT,
        attempts      INTEGER NOT NULL DEFAULT 0,
        last_error    TEXT,
        refused_at    TEXT
      )
    ''');

    await db.execute('CREATE INDEX outbox_pending ON outbox (synced_at)');

    // A readable local mirror so the home screen can show today's total
    // without a round trip. Rebuilt from the outbox plus server pulls.
    //
    // `label` is what the person typed and is what every list shows.
    // `category` is the account it was filed under, which is usually the same
    // words the first time and stops being the same words the moment somebody
    // records "Réparation du toit — côté est" against the roof account.
    await db.execute('''
      CREATE TABLE entries (
        client_uuid   TEXT PRIMARY KEY,
        server_id     TEXT,
        org_id        TEXT NOT NULL,
        kind          TEXT NOT NULL,
        label         TEXT NOT NULL,
        category      TEXT,
        amount        REAL NOT NULL,
        direction     TEXT NOT NULL,
        method        TEXT,
        member_name   TEXT,
        memo          TEXT,
        details       TEXT,
        occurred_at   TEXT NOT NULL,
        reversed      INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute(
        'CREATE INDEX entries_by_date ON entries (org_id, occurred_at)');
  }

  /// The categories a person can be offered while offline.
  ///
  /// The chart of accounts lives on the server and is the only place that
  /// knows the real name of an account — which matters, because posting to
  /// "Loyer" when the books call it "Rent" would open a second account and
  /// split a year of history in two. So the chart is mirrored here, refreshed
  /// whenever there is signal, and the sheets read it rather than a list
  /// compiled into the app.
  ///
  /// Typing a name that is in neither place still works. That is the point,
  /// and it is why this is a cache and not a constraint.
  static Future<void> _createNamingSchema(Database db) async {
    await db.execute('''
      CREATE TABLE cached_accounts (
        account_id TEXT PRIMARY KEY,
        org_id     TEXT NOT NULL,
        code       TEXT NOT NULL,
        name       TEXT NOT NULL,
        type       TEXT NOT NULL,
        is_active  INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute(
      'CREATE INDEX cached_accounts_by_org ON cached_accounts (org_id, type)',
    );
  }

  /// v3 -> v4 on a device that already holds entries.
  ///
  /// The new columns are added rather than the table rebuilt, so nothing
  /// recorded offline is lost — which on a phone that has never had signal is
  /// the only copy that exists.
  static Future<void> _upgradeToNaming(Database db) async {
    await db.execute('ALTER TABLE entries ADD COLUMN category TEXT');
    await db.execute('ALTER TABLE entries ADD COLUMN details TEXT');
    // Everything recorded before this version was filed under a fixed
    // category and labelled with it, so the two were the same word.
    await db.execute('UPDATE entries SET category = label');
    await _createNamingSchema(db);
  }

  /// Who is signed in, and what they can open with no signal.
  ///
  /// This is the offline half of authentication. The access token expires
  /// within the hour and cannot be refreshed at the farm, so without a local
  /// record of the user and their orgs the app would lock its own user out of
  /// data that is sitting on their own phone.
  static Future<void> _createIdentitySchema(Database db) async {
    // Exactly one row, ever. Two identities on one device would mean one
    // person's outbox draining under another person's token.
    await db.execute('''
      CREATE TABLE identity (
        id                INTEGER PRIMARY KEY CHECK (id = 1),
        user_id           TEXT NOT NULL,
        display_name      TEXT,
        phone             TEXT,
        email             TEXT,
        pin_salt          TEXT,
        pin_hash          TEXT,
        orgs_refreshed_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE cached_orgs (
        org_id     TEXT PRIMARY KEY,
        name       TEXT NOT NULL,
        slug       TEXT,
        profile    TEXT NOT NULL,
        currency   TEXT,
        roles      TEXT,
        visibility TEXT,
        theme      TEXT,
        suspended  INTEGER NOT NULL DEFAULT 0,
        plan       TEXT NOT NULL DEFAULT 'free',
        owner_name TEXT
      )
    ''');
  }

  /// The day-closing habit.
  ///
  /// Closing the day is a ritual, not a transaction: it records that a human
  /// looked at the day's figures and agreed with them. That belongs on the
  /// device rather than in the ledger, because it says nothing about money —
  /// it says something about the person keeping the books, and a streak that
  /// resets because a phone was offline would be a lie about them.
  static Future<void> _createClosureSchema(Database db) async {
    await db.execute('''
      CREATE TABLE day_closures (
        org_id     TEXT NOT NULL,
        closed_on  TEXT NOT NULL,
        closed_at  TEXT NOT NULL,
        money_in   REAL NOT NULL,
        money_out  REAL NOT NULL,
        PRIMARY KEY (org_id, closed_on)
      )
    ''');
  }

  /// What Ignace counts, on a device that has been out of range since Tuesday.
  ///
  /// The farm's problem is not the church's problem. A church records money
  /// and the money is the record; a farm records sacks and birds and eggs, and
  /// those counts are what the farm is actually run on — the money follows
  /// weeks later. So the counts need the same offline guarantee the ledger
  /// has, and they need it more, because the farm is the place with no signal.
  static Future<void> _createFarmSchema(Database db) async {
    // The physical half of what happened, mirroring the outbox row that will
    // eventually carry it to the server. Money, when there is any, still goes
    // in `entries` under the same client_uuid — one delivery is one thing that
    // happened, and it should be one id whichever ledger you look at it from.
    await db.execute('''
      CREATE TABLE farm_events (
        client_uuid TEXT PRIMARY KEY,
        org_id      TEXT NOT NULL,
        kind        TEXT NOT NULL,
        subject     TEXT NOT NULL,
        quantity    REAL NOT NULL,
        unit        TEXT,
        note        TEXT,
        occurred_at TEXT NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX farm_events_by_date ON farm_events (org_id, occurred_at)',
    );

    // The names and counts the server last reported, so the recording sheets
    // can offer real items and real flocks with no signal — the same bargain
    // `cached_accounts` makes, and for the same reason. A stale count is a
    // small inaccuracy; an empty picker at the farm gate is a notebook.
    await db.execute('''
      CREATE TABLE cached_farm_items (
        item_id       TEXT PRIMARY KEY,
        org_id        TEXT NOT NULL,
        name          TEXT NOT NULL,
        unit          TEXT NOT NULL,
        on_hand       REAL NOT NULL DEFAULT 0,
        reorder_level REAL,
        below_reorder INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE cached_flocks (
        flock_id   TEXT PRIMARY KEY,
        org_id     TEXT NOT NULL,
        batch_code TEXT NOT NULL,
        alive      INTEGER NOT NULL DEFAULT 0,
        closed     INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  // ----------------------------------------------------------------
  // Captures waiting for signal
  // ----------------------------------------------------------------

  /// Photographs the phone has taken and not yet managed to upload.
  ///
  /// Kept in its own table rather than as `outbox` rows for one reason: size.
  /// An outbox row is a few hundred bytes of JSON and the sync loop drains
  /// dozens at a time; a photograph is two megabytes and has to be sent one
  /// at a time over a connection that is the reason it is queued at all.
  ///
  /// The bytes are on the device and nowhere else until this row is deleted,
  /// which is why the row is deleted only after the server has confirmed the
  /// document — not after the upload.
  static Future<void> _createCaptureSchema(Database db) async {
    await db.execute('''
      CREATE TABLE pending_captures (
        client_uuid  TEXT PRIMARY KEY,
        org_id       TEXT NOT NULL,
        bytes        BLOB NOT NULL,
        content_type TEXT NOT NULL,
        kind         TEXT,
        caption      TEXT,
        captured_at  TEXT NOT NULL,
        ocr_text     TEXT,
        attempts     INTEGER NOT NULL DEFAULT 0,
        last_error   TEXT
      )
    ''');

    await db.execute(
      'CREATE INDEX pending_captures_by_org ON pending_captures (org_id, captured_at)',
    );
  }

  /// Takes custody of a photograph. Returns the client_uuid it was filed
  /// under, which is also what makes the upload idempotent server-side.
  Future<String> queueCapture({
    required String orgId,
    required Uint8List bytes,
    required String contentType,
    String? kind,
    String? caption,
    String? ocrText,
    DateTime? capturedAt,
    String? clientUuid,
  }) async {
    final id = clientUuid ?? _uuid.v4();
    await _db.insert(
      'pending_captures',
      {
        'client_uuid': id,
        'org_id': orgId,
        'bytes': bytes,
        'content_type': contentType,
        'kind': kind,
        'caption': caption,
        'ocr_text': ocrText,
        'captured_at': (capturedAt ?? DateTime.now()).toUtc().toIso8601String(),
        'attempts': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return id;
  }

  Future<List<Map<String, Object?>>> pendingCaptures({int limit = 5}) {
    return _db.query(
      'pending_captures',
      orderBy: 'captured_at ASC',
      limit: limit,
    );
  }

  /// How many pictures this phone is still holding, and how many of those it
  /// has tried to send and been refused. Same distinction as `outboxHealth`:
  /// never-tried is a signal problem and normal, tried-and-failed is
  /// something a person has to be told about.
  Future<({int waiting, int stuck})> captureQueueHealth([String? orgId]) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        COUNT(*) AS waiting,
        SUM(CASE WHEN attempts > 0 THEN 1 ELSE 0 END) AS stuck
      FROM pending_captures
      ${orgId == null ? '' : 'WHERE org_id = ?'}
      ''',
      orgId == null ? const [] : [orgId],
    );
    final row = rows.first;
    return (
      waiting: (row['waiting'] as int?) ?? 0,
      stuck: (row['stuck'] as int?) ?? 0,
    );
  }

  /// Only ever called once the server has confirmed the document row exists.
  /// Deleting on a successful upload alone would drop the only copy of a
  /// photograph whose `record_document` call then failed.
  Future<void> captureSent(String clientUuid) async {
    await _db.delete(
      'pending_captures',
      where: 'client_uuid = ?',
      whereArgs: [clientUuid],
    );
  }

  Future<void> captureFailed(String clientUuid, String error) async {
    await _db.rawUpdate(
      'UPDATE pending_captures SET attempts = attempts + 1, last_error = ? '
      'WHERE client_uuid = ?',
      [error, clientUuid],
    );
  }

  // ----------------------------------------------------------------
  // Identity
  // ----------------------------------------------------------------

  Future<LocalIdentity?> loadIdentity() async {
    final rows = await _db.query('identity', limit: 1);
    if (rows.isEmpty) return null;
    return LocalIdentity.fromRow(rows.first);
  }

  Future<void> saveIdentity(LocalIdentity identity) async {
    await _db.insert(
      'identity',
      identity.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Signing out forgets the person and their orgs. It deliberately does not
  /// touch `entries` or `outbox`: work already recorded belongs to the org it
  /// was recorded against, and deleting it here would destroy the one copy
  /// that exists when the phone has never had signal.
  ///
  /// What was read for the person goes with them: the till's catalogue and
  /// the dial the owner set for them. The next person on this phone reads
  /// their own from the server.
  Future<void> clearIdentity() async {
    await _db.transaction((txn) async {
      await txn.delete('identity');
      await txn.delete('cached_orgs');
      await txn.delete('cached_products');
      await txn.delete('device_prefs',
          where: 'k LIKE ?', whereArgs: ['$personalPrefPrefix%']);
    });
  }

  /// Replaces the cached org list wholesale — a membership that was revoked
  /// server-side has to disappear from the picker, not linger.
  Future<void> cacheOrgs(List<OrgSummary> orgs) async {
    await _db.transaction((txn) async {
      await txn.delete('cached_orgs');
      for (final org in orgs) {
        await txn.insert('cached_orgs', org.toCache());
      }
    });
  }

  Future<List<OrgSummary>> cachedOrgs() async {
    final rows = await _db.query('cached_orgs', orderBy: 'name ASC');
    return rows.map(OrgSummary.fromCache).toList();
  }

  // ----------------------------------------------------------------
  // Recording
  // ----------------------------------------------------------------

  /// Records anything, by the name the person gave it.
  ///
  /// This is the general form and the only one: the older recordContribution
  /// and recordExpense (and their church words) are gone (batch 115). An
  /// upgrading device's outbox rows written by them still drain — the outbox
  /// sends each row under its own action name, and the server functions
  /// they name still exist.
  ///
  /// Returns immediately. There is no loading spinner and no network call —
  /// the entry is saved the moment the button is tapped, connection or not.
  ///
  /// [label] is what the entry IS, in the words of whoever recorded it.
  /// [category] is the account to file it under; null means the label is also
  /// the category, which is the right answer for a one-off and becomes the
  /// wrong one by the third time, at which point the category picker offers it
  /// back and the two diverge on their own.
  /// [details] is anything else that was typed — a supplier, an invoice
  /// number, a beneficiary. It reaches the server as jsonb.
  Future<String> recordEntry({
    required String orgId,
    required double amount,
    required String direction, // 'in' | 'out'
    required String label,
    String? category,
    String method = 'cash',
    String? memberId,
    String? memberName,
    String? memo,
    Map<String, String> details = const {},
    DateTime? occurredAt,
  }) async {
    final clientUuid = _uuid.v4();
    final when = (occurredAt ?? DateTime.now()).toUtc().toIso8601String();
    final trimmedLabel = label.trim();
    final trimmedCategory = category?.trim();
    final filed = (trimmedCategory == null || trimmedCategory.isEmpty)
        ? trimmedLabel
        : trimmedCategory;

    // Keys match record_entry() in 007_accounting.sql exactly: SyncService
    // posts this map verbatim as the RPC's arguments.
    final payload = {
      'p_org_id': orgId,
      'p_amount': amount,
      'p_direction': direction,
      'p_label': trimmedLabel,
      'p_category': filed,
      'p_method': method,
      'p_member_id': memberId,
      'p_memo': memo,
      'p_details': details,
      'p_client_uuid': clientUuid,
      'p_occurred_at': when,
    };

    await _db.transaction((txn) async {
      await txn.insert('outbox', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'action': 'record_entry',
        'payload': jsonEncode(payload),
        'created_at': when,
      });

      await txn.insert('entries', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'kind': direction == 'in' ? 'income' : 'expense',
        'label': trimmedLabel,
        'category': filed,
        'amount': amount,
        'direction': direction,
        'method': method,
        'member_name': memberName,
        'memo': memo,
        'details': details.isEmpty ? null : jsonEncode(details),
        'occurred_at': when,
      });
    });

    return clientUuid;
  }

  /// Money moved between two places it was already held: cash banked, a
  /// withdrawal for the week's purchases, a mobile money top-up.
  ///
  /// Recorded as its own direction because it is neither. Counting a bank
  /// deposit as an expense and an income — which is what happens when the only
  /// two buttons are in and out — inflates both sides of the day by the same
  /// amount and makes the books say the business earned money by moving its
  /// own money.
  Future<String> recordTransfer({
    required String orgId,
    required double amount,
    required String fromMethod,
    required String toMethod,
    String? label,
    String? memo,
    DateTime? occurredAt,
  }) async {
    final clientUuid = _uuid.v4();
    final when = (occurredAt ?? DateTime.now()).toUtc().toIso8601String();
    final trimmed = label?.trim();
    final title = (trimmed == null || trimmed.isEmpty) ? 'Transfert' : trimmed;

    final payload = {
      'p_org_id': orgId,
      'p_amount': amount,
      'p_from_method': fromMethod,
      'p_to_method': toMethod,
      'p_label': title,
      'p_memo': memo,
      'p_client_uuid': clientUuid,
      'p_occurred_at': when,
    };

    await _db.transaction((txn) async {
      await txn.insert('outbox', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'action': 'record_transfer',
        'payload': jsonEncode(payload),
        'created_at': when,
      });

      await txn.insert('entries', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'kind': 'transfer',
        'label': title,
        'category': 'Transfert',
        'amount': amount,
        'direction': 'transfer',
        'method': '$fromMethod>$toMethod',
        'memo': memo,
        'occurred_at': when,
      });
    });

    return clientUuid;
  }

  /// Undo. Marks the local row reversed and queues a reversing entry.
  /// The original is never deleted — it stays visible, marked as corrected.
  Future<void> reverse(String clientUuid, {required String reason}) async {
    final rows = await _db.query(
      'entries',
      where: 'client_uuid = ?',
      whereArgs: [clientUuid],
      limit: 1,
    );
    if (rows.isEmpty) return;

    final original = rows.first;
    final reversalUuid = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      await txn.update(
        'entries',
        {'reversed': 1},
        where: 'client_uuid = ?',
        whereArgs: [clientUuid],
      );

      await txn.insert('outbox', {
        'client_uuid': reversalUuid,
        'org_id': original['org_id'],
        'action': 'reverse_entry',
        'payload': jsonEncode({
          'p_original_client_uuid': clientUuid,
          'p_reason': reason,
        }),
        'created_at': now,
      });
    });
  }

  /// Everything recorded on a given day, newest first.
  Future<List<Map<String, Object?>>> entriesForDay(
    String orgId,
    DateTime day,
  ) async {
    final start = DateTime.utc(day.year, day.month, day.day).toIso8601String();
    final end = DateTime.utc(day.year, day.month, day.day)
        .add(const Duration(days: 1))
        .toIso8601String();

    return _db.query(
      'entries',
      where: 'org_id = ? AND occurred_at >= ? AND occurred_at < ?',
      whereArgs: [orgId, start, end],
      orderBy: 'occurred_at DESC',
    );
  }

  /// Money in and money out for a day. Reversed rows are excluded from totals
  /// but stay in the list, so a correction is visible rather than hidden.
  ///
  /// A transfer counts as neither. It is listed, because a person looking for
  /// "where did the 20,000 go" needs to see it, and it is added to nothing,
  /// because moving money between two of your own accounts is not a day's
  /// takings and not a day's spending.
  ///
  /// A farm's paid till sale counts as money in ([noteTakings]) — unless the
  /// server refused it for good: then no money changed hands, until the
  /// owner sends it again ([requeueRefused]).
  Future<({double moneyIn, double moneyOut})> dayTotals(
    String orgId,
    DateTime day,
  ) async {
    final start = DateTime.utc(day.year, day.month, day.day).toIso8601String();
    final end = DateTime.utc(day.year, day.month, day.day)
        .add(const Duration(days: 1))
        .toIso8601String();
    // The day's rows (entriesForDay's) and whether each is a refused sale, in
    // one read: a home asks this while it opens, and may be gone by a second.
    final rows = await _db.rawQuery(
      'SELECT e.amount, e.direction, e.reversed, '
      "(e.kind = 'sale' AND EXISTS (SELECT 1 FROM outbox o "
      'WHERE o.client_uuid = e.client_uuid AND o.synced_at IS NULL '
      'AND o.refused_at IS NOT NULL)) AS refused '
      'FROM entries e WHERE e.org_id = ? AND e.occurred_at >= ? AND e.occurred_at < ?',
      [orgId, start, end],
    );
    var moneyIn = 0.0;
    var moneyOut = 0.0;

    for (final row in rows) {
      if ((row['reversed'] as int? ?? 0) == 1) continue;
      if ((row['refused'] as int? ?? 0) == 1) continue;
      final amount = (row['amount'] as num).toDouble();
      switch (row['direction']) {
        case 'in':
          moneyIn += amount;
        case 'out':
          moneyOut += amount;
      }
    }

    return (moneyIn: moneyIn, moneyOut: moneyOut);
  }

  // ----------------------------------------------------------------
  // The farm
  // ----------------------------------------------------------------

  /// Feed, medicine or supplies arriving.
  ///
  /// The one recording call in the app that writes to both ledgers at once, so
  /// it writes three rows in one transaction: the outbox action, the money in
  /// `entries` (only when somebody said what it cost), and the count in
  /// `farm_events`. All three carry the same client_uuid, which is what
  /// `receive_stock()` in 009 uses to make a retried sync return the original
  /// delivery instead of doubling twenty sacks of feed.
  Future<String> receiveStock({
    required String orgId,
    required String itemName,
    required double quantity,
    double? unitCost,
    String unit = 'sac',
    String category = 'Aliment',
    String method = 'cash',
    String? memo,
    DateTime? occurredAt,
  }) async {
    final clientUuid = _uuid.v4();
    final when = (occurredAt ?? DateTime.now()).toUtc().toIso8601String();
    final name = itemName.trim();
    final total = quantity * (unitCost ?? 0);

    final payload = {
      'p_org_id': orgId,
      'p_item_name': name,
      'p_quantity': quantity,
      'p_unit_cost': unitCost,
      'p_unit': unit,
      'p_category': category,
      'p_method': method,
      'p_memo': memo,
      'p_client_uuid': clientUuid,
      'p_occurred_at': when,
    };

    await _db.transaction((txn) async {
      await txn.insert('outbox', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'action': 'receive_stock',
        'payload': jsonEncode(payload),
        'created_at': when,
      });

      await txn.insert('farm_events', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'kind': 'stock_in',
        'subject': name,
        'quantity': quantity,
        'unit': unit,
        'note': memo,
        'occurred_at': when,
      });

      // A delivery logged without a price is still a delivery — the invoice is
      // often in the truck — and 009 posts no journal entry for it, so neither
      // does the device.
      if (total > 0) {
        await txn.insert('entries', {
          'client_uuid': clientUuid,
          'org_id': orgId,
          'kind': 'expense',
          'label': '$name — ${_trim(quantity)} ${unitFor(quantity, unit)}',
          'category': category,
          'amount': total,
          'direction': 'out',
          'method': method,
          'memo': memo,
          'details': jsonEncode({
            'quantité': _trim(quantity),
            'unité': unit,
            if (unitCost != null) 'prix unitaire': '$unitCost',
          }),
          'occurred_at': when,
        });
      }
    });

    return clientUuid;
  }

  /// Feed eaten, medicine given, something spoiled, or a physical count that
  /// disagreed with the running total.
  ///
  /// No money and no `entries` row: the money left when the sacks arrived, and
  /// expensing them again as they are eaten would double the single largest
  /// cost on the farm. What this moves is the count.
  Future<String> moveStock({
    required String orgId,
    required String itemName,
    required double quantity,
    String kind = 'consumed', // consumed | wasted | adjusted
    String unit = 'sac',
    String? memo,
    DateTime? occurredAt,
  }) async {
    final clientUuid = _uuid.v4();
    final when = (occurredAt ?? DateTime.now()).toUtc().toIso8601String();
    final name = itemName.trim();

    final payload = {
      'p_org_id': orgId,
      'p_item_name': name,
      'p_quantity': quantity,
      'p_kind': kind,
      'p_unit': unit,
      'p_memo': memo,
      'p_client_uuid': clientUuid,
      'p_occurred_at': when,
    };

    await _db.transaction((txn) async {
      await txn.insert('outbox', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'action': 'move_stock',
        'payload': jsonEncode(payload),
        'created_at': when,
      });

      await txn.insert('farm_events', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'kind': kind == 'consumed' ? 'stock_out' : kind,
        'subject': name,
        'quantity': quantity,
        'unit': unit,
        'note': memo,
        'occurred_at': when,
      });
    });

    return clientUuid;
  }

  /// Birds died, were weighed, were vaccinated, or left alive.
  ///
  /// [flockId] is a server id, which means a flock has to have been seen at
  /// least once before its events can be recorded — unlike stock, where the
  /// item is found or created from the name. That asymmetry is deliberate:
  /// creating an item by typing "Aliment ponte" is harmless, and creating a
  /// flock by typing a batch code would let one mistyped code split a batch of
  /// 500 birds into two flocks that no report could add back together.
  Future<String> recordFlockEvent({
    required String orgId,
    required String flockId,
    required String batchCode,
    required String kind, // mortality | weight | vaccination | sold
    required double quantity,
    String? note,
    DateTime? occurredAt,
  }) async {
    final clientUuid = _uuid.v4();
    final when = (occurredAt ?? DateTime.now()).toUtc().toIso8601String();

    final payload = {
      'p_flock_id': flockId,
      'p_kind': kind,
      'p_quantity': quantity,
      'p_note': note,
      'p_client_uuid': clientUuid,
      'p_occurred_at': when,
    };

    await _db.transaction((txn) async {
      await txn.insert('outbox', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'action': 'record_flock_event',
        'payload': jsonEncode(payload),
        'created_at': when,
      });

      await txn.insert('farm_events', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'kind': kind,
        'subject': batchCode,
        'quantity': quantity,
        'note': note,
        'occurred_at': when,
      });
    });

    return clientUuid;
  }

  /// The morning collection. Production, not income — plenty of these are
  /// eaten, given away or broken before anyone pays for one.
  Future<String> recordEggs({
    required String orgId,
    required int eggCount,
    String? flockId,
    String? batchCode,
    String grade = 'normal',
    DateTime? producedOn,
  }) async {
    final clientUuid = _uuid.v4();
    final day = producedOn ?? DateTime.now();
    final when = day.toUtc().toIso8601String();

    final payload = {
      'p_org_id': orgId,
      'p_egg_count': eggCount,
      'p_flock_id': flockId,
      'p_grade': grade,
      'p_produced_on': _dayKey(day),
      'p_client_uuid': clientUuid,
    };

    await _db.transaction((txn) async {
      await txn.insert('outbox', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'action': 'record_eggs',
        'payload': jsonEncode(payload),
        'created_at': when,
      });

      await txn.insert('farm_events', {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'kind': 'eggs',
        'subject': batchCode ?? 'Ponte',
        'quantity': eggCount.toDouble(),
        'note': grade == 'normal' ? null : grade,
        'occurred_at': when,
      });
    });

    return clientUuid;
  }

  /// The day as this device knows it: eggs collected, birds lost, feed used.
  ///
  /// Computed from what is on the phone, which during a fortnight at the farm
  /// is everything there is. The server's `farm_daily_summary()` says the same
  /// thing once the outbox has drained.
  Future<({int eggs, double deaths, double feedUsed})> farmDay(
    String orgId,
    DateTime day,
  ) async {
    final start = DateTime.utc(day.year, day.month, day.day).toIso8601String();
    final end = DateTime.utc(day.year, day.month, day.day)
        .add(const Duration(days: 1))
        .toIso8601String();

    final rows = await _db.query(
      'farm_events',
      where: 'org_id = ? AND occurred_at >= ? AND occurred_at < ?',
      whereArgs: [orgId, start, end],
    );

    var eggs = 0;
    var deaths = 0.0;
    var feed = 0.0;
    for (final row in rows) {
      final q = (row['quantity'] as num).toDouble();
      switch (row['kind']) {
        case 'eggs':
          eggs += q.round();
        case 'mortality':
          deaths += q;
        case 'stock_out':
          feed += q;
      }
    }

    return (eggs: eggs, deaths: deaths, feedUsed: feed);
  }

  /// Everything counted on a given day, newest first.
  Future<List<Map<String, Object?>>> farmEventsForDay(
    String orgId,
    DateTime day,
  ) async {
    final start = DateTime.utc(day.year, day.month, day.day).toIso8601String();
    final end = DateTime.utc(day.year, day.month, day.day)
        .add(const Duration(days: 1))
        .toIso8601String();

    return _db.query(
      'farm_events',
      where: 'org_id = ? AND occurred_at >= ? AND occurred_at < ?',
      whereArgs: [orgId, start, end],
      orderBy: 'occurred_at DESC',
    );
  }

  /// Replaces this org's cached item list wholesale, the way [cacheOrgs] and
  /// [cacheAccounts] do: an item retired on the server has to stop being
  /// offered here, not linger.
  Future<void> cacheFarmItems(
    String orgId,
    List<Map<String, Object?>> items,
  ) async {
    await _db.transaction((txn) async {
      await txn
          .delete('cached_farm_items', where: 'org_id = ?', whereArgs: [orgId]);
      for (final item in items) {
        await txn.insert('cached_farm_items', {
          'item_id': item['item_id'],
          'org_id': orgId,
          'name': item['name'],
          'unit': item['unit'] ?? 'sac',
          'on_hand': item['on_hand'] ?? 0,
          'reorder_level': item['reorder_level'],
          'below_reorder': (item['below_reorder'] as bool? ?? false) ? 1 : 0,
        });
      }
    });
  }

  Future<List<Map<String, Object?>>> cachedFarmItems(String orgId) {
    return _db.query(
      'cached_farm_items',
      where: 'org_id = ?',
      whereArgs: [orgId],
      orderBy: 'below_reorder DESC, name ASC',
    );
  }

  Future<void> cacheFlocks(
    String orgId,
    List<Map<String, Object?>> flocks,
  ) async {
    await _db.transaction((txn) async {
      await txn
          .delete('cached_flocks', where: 'org_id = ?', whereArgs: [orgId]);
      for (final flock in flocks) {
        await txn.insert('cached_flocks', {
          'flock_id': flock['flock_id'],
          'org_id': orgId,
          'batch_code': flock['batch_code'],
          'alive': flock['alive'] ?? 0,
          'closed': (flock['closed'] as bool? ?? false) ? 1 : 0,
        });
      }
    });
  }

  Future<List<Map<String, Object?>>> cachedFlocks(String orgId) {
    return _db.query(
      'cached_flocks',
      where: 'org_id = ? AND closed = 0',
      whereArgs: [orgId],
      orderBy: 'batch_code ASC',
    );
  }

  /// The item names to offer, best first.
  ///
  /// Same three-source fallback as [categoriesFor]: what the server last said,
  /// then what this device has actually recorded against, then nothing — and
  /// nothing is survivable because the field these are chips for is a text
  /// field.
  Future<List<String>> farmItemNames(String orgId) async {
    final cached = await _db.query(
      'cached_farm_items',
      columns: ['name'],
      where: 'org_id = ?',
      whereArgs: [orgId],
      orderBy: 'below_reorder DESC, name ASC',
    );
    if (cached.isNotEmpty) {
      return cached.map((r) => r['name'] as String).toList();
    }

    final used = await _db.rawQuery(
      'SELECT subject, COUNT(*) AS n FROM farm_events '
      "WHERE org_id = ? AND kind IN ('stock_in', 'stock_out', 'wasted') "
      'GROUP BY subject ORDER BY n DESC, subject ASC LIMIT 12',
      [orgId],
    );
    return used.map((r) => r['subject'] as String).toList();
  }

  /// Trims a count for display: 20 rather than 20.0, 2.5 rather than 2.500.
  static String _trim(double value) {
    if (value == value.roundToDouble()) return value.round().toString();
    return value.toString();
  }

  // ----------------------------------------------------------------
  // The categories on offer
  // ----------------------------------------------------------------

  /// Replaces this org's cached chart wholesale. An account retired on the
  /// server has to stop being offered here, not linger.
  Future<void> cacheAccounts(
    String orgId,
    List<Map<String, Object?>> accounts,
  ) async {
    await _db.transaction((txn) async {
      await txn
          .delete('cached_accounts', where: 'org_id = ?', whereArgs: [orgId]);
      for (final account in accounts) {
        await txn.insert('cached_accounts', {
          'account_id': account['account_id'],
          'org_id': orgId,
          'code': account['code'],
          'name': account['name'],
          'type': account['type'],
          'is_active': (account['is_active'] as bool? ?? true) ? 1 : 0,
        });
      }
    });
  }

  /// The names to offer for a direction, best first.
  ///
  /// Three sources, in order of how much they are worth: the chart as the
  /// server last described it, then the categories this device has actually
  /// recorded against, then nothing. The second is what makes a phone that has
  /// never synced still useful — the categories somebody has been using all
  /// week are the categories they are about to use again — and the third is
  /// survivable because the field they are chips for is a text field.
  Future<List<String>> categoriesFor(String orgId, String direction) async {
    final type = direction == 'in' ? 'income' : 'expense';

    final cached = await _db.query(
      'cached_accounts',
      columns: ['name'],
      where: 'org_id = ? AND type = ? AND is_active = 1',
      whereArgs: [orgId, type],
      orderBy: 'code ASC',
    );
    if (cached.isNotEmpty) {
      return cached.map((r) => r['name'] as String).toList();
    }

    final used = await _db.rawQuery(
      'SELECT category, COUNT(*) AS n FROM entries '
      'WHERE org_id = ? AND direction = ? AND category IS NOT NULL '
      'GROUP BY category ORDER BY n DESC, category ASC LIMIT 12',
      [orgId, direction],
    );
    return used.map((r) => r['category'] as String).toList();
  }

  /// The asset accounts money can sit in, for the transfer sheet. Empty until
  /// the chart has been cached at least once, which is why the sheet that uses
  /// it needs signal and says so.
  Future<List<String>> cashAccounts(String orgId) async {
    final rows = await _db.query(
      'cached_accounts',
      columns: ['name'],
      where: 'org_id = ? AND type = ? AND is_active = 1',
      whereArgs: [orgId, 'asset'],
      orderBy: 'code ASC',
    );
    return rows.map((r) => r['name'] as String).toList();
  }

  // ----------------------------------------------------------------
  // Closing the day
  // ----------------------------------------------------------------

  static String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// Records that someone looked at the day and agreed with it. Idempotent:
  /// closing twice is the same as closing once, and re-closing after a late
  /// entry updates the figures rather than adding a second row.
  Future<void> closeDay(
    String orgId,
    DateTime day, {
    required double moneyIn,
    required double moneyOut,
  }) async {
    await _db.insert(
      'day_closures',
      {
        'org_id': orgId,
        'closed_on': _dayKey(day),
        'closed_at': DateTime.now().toUtc().toIso8601String(),
        'money_in': moneyIn,
        'money_out': moneyOut,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> isDayClosed(String orgId, DateTime day) async {
    final rows = await _db.query(
      'day_closures',
      where: 'org_id = ? AND closed_on = ?',
      whereArgs: [orgId, _dayKey(day)],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// How many days in a row have been closed, counting back from today.
  ///
  /// Today not being closed yet does not break the streak — it is not over
  /// until the day is. So the count starts at today when today is closed and
  /// at yesterday otherwise, and a streak is only lost by missing a whole day.
  Future<int> closureStreak(String orgId, {DateTime? asOf}) async {
    final rows = await _db.query(
      'day_closures',
      columns: ['closed_on'],
      where: 'org_id = ?',
      whereArgs: [orgId],
    );
    final closed = rows.map((r) => r['closed_on'] as String).toSet();
    if (closed.isEmpty) return 0;

    final today = asOf ?? DateTime.now();
    var cursor = closed.contains(_dayKey(today))
        ? today
        : today.subtract(const Duration(days: 1));

    var streak = 0;
    while (closed.contains(_dayKey(cursor))) {
      streak += 1;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  /// A sale the till could not send (package 7): kept as an outbox row,
  /// sent by the sync loop with its client uuid, which `record_sale()` makes
  /// idempotent — a sale that did land the first time is not sold twice.
  ///
  /// [action] 'sell_animals' (150): a farm's sale with a group of animals
  /// in it — the same parameters, sent by the sync loop's generic path
  /// (which adds p_recorded_by); idempotent by the same client uuid, so the
  /// sale and the group's count move once however often it is sent.
  Future<void> queueSale({
    required String orgId,
    required String clientUuid,
    required Map<String, dynamic> params,
    String action = 'record_sale',
  }) async {
    await _db.insert(
      'outbox',
      {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'action': action,
        'payload': jsonEncode(params),
        'created_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// The till's outbox actions: what [pendingSales] counts and what
  /// [pendingSaleQuantities] adds up.
  static const saleActions = "('record_sale', 'sell_animals')";

  /// Animals sold at the till (150), on the day's list of the farm's home
  /// beside the deaths and the eggs — « Vendus · B-2026-07 · 10 ». Shown
  /// only: the outbox row (or the server) carries the sale. Keyed by the
  /// sale's client uuid, so a sale written twice is listed once, and a
  /// refused one leaves the list with it ([markRefused]).
  Future<void> noteAnimalSale({
    required String orgId,
    required String clientUuid,
    required String subject,
    required double quantity,
    String? note,
  }) async {
    await _db.insert(
      'farm_events',
      {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'kind': 'sold',
        'subject': subject,
        'quantity': quantity,
        'note': note,
        'occurred_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// The money of a farm's paid till sale, for its home's « Reçu ». The till
  /// sends the sale itself (record_sale or sell_animals, at once or through
  /// the outbox) and none of it reached `entries`, the one place the home
  /// adds the day's money from: the home said « Reçu 0 F » after a cash sale.
  ///
  /// Shown only, never sent — the sale carries itself. Keyed by the sale's
  /// client uuid, so a sale noted twice counts once; a sale the server
  /// refused for good stops counting ([dayTotals]) and goes with the refusal
  /// once the owner has read it ([dismissRefused]). A credit is not noted:
  /// nothing was paid.
  Future<void> noteTakings({
    required String orgId,
    required String clientUuid,
    required double amount,
    required String method,
  }) async {
    if (amount <= 0) return;
    await _db.insert(
      'entries',
      {
        'client_uuid': clientUuid,
        'org_id': orgId,
        'kind': 'sale',
        'label': 'Vente',
        'amount': amount,
        'direction': 'in',
        'method': method,
        'occurred_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// The due date of a credit sale (117's set_debt_due), kept to be sent
  /// after the sale it names: the outbox goes oldest first, so the queued
  /// sale reaches the server before its date does. Sent with the generic
  /// path (p_recorded_by added by SyncService).
  Future<void> queueDebtDue({
    required String orgId,
    required String saleClientUuid,
    required String dueOn,
  }) async {
    await _db.insert('outbox', {
      'client_uuid': _uuid.v4(),
      'org_id': orgId,
      'action': 'set_debt_due',
      'payload': jsonEncode({
        'p_org_id': orgId,
        'p_due_on': dueOn,
        'p_sale_client_uuid': saleClientUuid,
      }),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  /// A recette or dépense type added with no signal (149): sent by the
  /// sync loop to save_money_type with p_adopt, so the account that exists
  /// by then (opened by an entry under it, or by another phone) is taken
  /// rather than refused. Sent with the generic path (p_recorded_by added
  /// by SyncService), oldest first — before the entries recorded under it.
  Future<void> queueMoneyType({
    required String orgId,
    required Map<String, dynamic> params,
  }) async {
    await _db.insert('outbox', {
      'client_uuid': _uuid.v4(),
      'org_id': orgId,
      'action': 'save_money_type',
      'payload': jsonEncode(params),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  /// Sales kept on this phone and not yet sent, for one business.
  Future<int> pendingSales(String orgId) async {
    final result = await _db.rawQuery(
      "SELECT COUNT(*) AS c FROM outbox WHERE synced_at IS NULL "
      "AND refused_at IS NULL AND action IN $saleActions AND org_id = ?",
      [orgId],
    );
    return (result.first['c'] as int?) ?? 0;
  }

  /// How many actions are still waiting for a connection. Shown in the UI so
  /// the user always knows whether their work has left the device.
  Future<int> pendingCount() async {
    final result = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM outbox WHERE synced_at IS NULL AND refused_at IS NULL',
    );
    return (result.first['c'] as int?) ?? 0;
  }

  Future<List<Map<String, Object?>>> pendingActions({int limit = 50}) {
    return _db.query(
      'outbox',
      where: 'synced_at IS NULL AND refused_at IS NULL',
      orderBy: 'created_at ASC',
      limit: limit,
    );
  }

  Future<void> markSynced(String clientUuid, {String? serverId}) async {
    await _db.transaction((txn) async {
      await txn.update(
        'outbox',
        {'synced_at': DateTime.now().toUtc().toIso8601String()},
        where: 'client_uuid = ?',
        whereArgs: [clientUuid],
      );
      if (serverId != null) {
        await txn.update(
          'entries',
          {'server_id': serverId},
          where: 'client_uuid = ?',
          whereArgs: [clientUuid],
        );
      }
    });
  }

  /// What the outbox looks like right now, for the console.
  ///
  /// `stuck` is the number that have been attempted and are still here. That
  /// is the one figure worth alarming on: pending-and-never-tried means no
  /// signal, which is normal and expected, while pending-and-tried-four-times
  /// means the server is refusing them and nobody has been told.
  Future<({int pending, int stuck, int sent})> outboxHealth() async {
    final rows = await _db.rawQuery('''
      SELECT
        SUM(CASE WHEN synced_at IS NULL AND refused_at IS NULL THEN 1 ELSE 0 END) AS pending,
        SUM(CASE WHEN synced_at IS NULL AND attempts > 0 THEN 1 ELSE 0 END) AS stuck,
        SUM(CASE WHEN synced_at IS NOT NULL THEN 1 ELSE 0 END) AS sent
      FROM outbox
    ''');
    final row = rows.first;
    return (
      pending: (row['pending'] as int?) ?? 0,
      stuck: (row['stuck'] as int?) ?? 0,
      sent: (row['sent'] as int?) ?? 0,
    );
  }

  /// The actions the server has refused, newest first, with the reason. An
  /// error kept only in a column nobody reads is an error nobody fixes.
  Future<List<Map<String, Object?>>> failedActions({int limit = 20}) {
    return _db.query(
      'outbox',
      where: 'synced_at IS NULL AND attempts > 0',
      orderBy: 'attempts DESC, created_at DESC',
      limit: limit,
    );
  }

  Future<void> markFailed(String clientUuid, String error) async {
    await _db.rawUpdate(
      'UPDATE outbox SET attempts = attempts + 1, last_error = ? WHERE client_uuid = ?',
      [error, clientUuid],
    );
  }

  /// The server said no for good (101: the stock is not there): the row is
  /// no longer sent, and waits for the owner to read why. What the phone
  /// showed of it (a farm's « sortie de stock » in the day's list) goes,
  /// since it never happened.
  Future<void> markRefused(String clientUuid, String reason) async {
    await _db.transaction((txn) async {
      await txn.rawUpdate(
        'UPDATE outbox SET attempts = attempts + 1, last_error = ?, refused_at = ? '
        'WHERE client_uuid = ?',
        [reason, DateTime.now().toUtc().toIso8601String(), clientUuid],
      );
      await txn.delete('farm_events',
          where: 'client_uuid = ?', whereArgs: [clientUuid]);
    });
  }

  /// What the server refused for this business and the owner has not yet
  /// read, oldest first: the action, what it carried, and why.
  Future<List<Map<String, Object?>>> refusedActions(String orgId) {
    return _db.query(
      'outbox',
      where: 'org_id = ? AND synced_at IS NULL AND refused_at IS NOT NULL',
      whereArgs: [orgId],
      orderBy: 'created_at ASC',
    );
  }

  /// The owner has read it: the refused row goes. Nothing was recorded on
  /// the server, so nothing else is undone — but a farm sale's money noted
  /// on the phone ([noteTakings]) goes with it: that sale never happened.
  Future<void> dismissRefused(String clientUuid) async {
    await _db.transaction((txn) async {
      final gone = await txn.delete('outbox',
          where: 'client_uuid = ? AND refused_at IS NOT NULL',
          whereArgs: [clientUuid]);
      if (gone > 0) {
        await txn.delete('entries',
            where: "client_uuid = ? AND kind = 'sale'", whereArgs: [clientUuid]);
      }
    });
  }

  /// The owner corrected the stock: the same sale, with its same
  /// client_uuid (so the server still records it once), goes back in line.
  Future<void> requeueRefused(String clientUuid) async {
    await _db.rawUpdate(
      'UPDATE outbox SET refused_at = NULL, last_error = NULL, attempts = 0 '
      'WHERE client_uuid = ? AND refused_at IS NOT NULL AND synced_at IS NULL',
      [clientUuid],
    );
  }

  /// What the till's sales still waiting on this phone will take from the
  /// shelf once they reach the server, for [orgId]: by product id, and by
  /// lower-cased name (`name:<name>`) for a line typed without one. The
  /// shelf the till reads is the server's, which has not seen them yet.
  Future<Map<String, double>> pendingSaleQuantities(String orgId) =>
      _saleQuantities(
          'org_id = ? AND action IN $saleActions '
          'AND synced_at IS NULL AND refused_at IS NULL',
          [orgId]);

  /// What this phone's till sales sent since [at] took, by the same keys
  /// (`flock:<id>`, `herd:<id>` for a group of animals, 150): a list kept
  /// before them is read less these, as [cachedProducts] reads its shelf.
  Future<Map<String, double>> saleQuantitiesSentSince(String orgId, DateTime at) =>
      _saleQuantities(
          'org_id = ? AND action IN $saleActions '
          'AND synced_at IS NOT NULL AND synced_at >= ?',
          [orgId, at.toUtc().toIso8601String()]);

  /// The lines of the till's outbox rows matching [where], added up by
  /// product id, or `name:<name>` for a line typed without one.
  Future<Map<String, double>> _saleQuantities(
      String where, List<Object?> args) async {
    final rows = await _db.query(
      'outbox',
      columns: ['payload'],
      where: where,
      whereArgs: args,
    );
    final taken = <String, double>{};
    for (final r in rows) {
      try {
        final payload =
            jsonDecode(r['payload'] as String) as Map<String, dynamic>;
        _addLines(taken, payload['p_lines'] as List? ?? const []);
      } catch (_) {}
    }
    return taken;
  }

  static void _addLines(Map<String, double> taken, List<dynamic> lines) {
    for (final l in lines) {
      final line = l as Map;
      final q = (line['quantity'] as num?)?.toDouble() ?? 0;
      if (q <= 0) continue;
      final id = line['product_id'] as String?;
      // A group of animals (150) by its group: its article may not exist
      // yet, and its name is the server's to give.
      final flock = line['flock_id'] as String?;
      final herd = line['herd_id'] as String?;
      final key = flock != null
          ? 'flock:$flock'
          : herd != null
              ? 'herd:$herd'
              : id != null && id.isNotEmpty
                  ? id
                  : 'name:${'${line['name'] ?? ''}'.trim().toLowerCase()}';
      taken[key] = (taken[key] ?? 0) + q;
    }
  }

  // ----------------------------------------------------------------
  // The till's catalogue
  // ----------------------------------------------------------------

  /// Replaces this org's catalogue wholesale, the way [cacheFarmItems] does:
  /// an article retired on the server has to stop being offered here.
  /// [askedAt] is when the list was asked for — before the request left,
  /// so a sale sent while it was in flight is counted off again rather than
  /// missed (the safe side: the till may say one fewer, never one more).
  /// The photo keys already kept ([keepProductPhotoKeys]) stay with their
  /// articles: they are read by another question.
  Future<void> cacheProducts(
    String orgId,
    List<Map<String, Object?>> products, {
    required DateTime askedAt,
  }) async {
    final at = askedAt.toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final photos = {
        for (final r in await txn.query('cached_products',
            columns: ['product_id', 'photo_key'],
            where: 'org_id = ? AND photo_key IS NOT NULL',
            whereArgs: [orgId]))
          r['product_id'] as String: r['photo_key'] as String,
      };
      await txn
          .delete('cached_products', where: 'org_id = ?', whereArgs: [orgId]);
      for (final p in products) {
        final id = p['id'] as String;
        await txn.insert(
          'cached_products',
          {
            'org_id': orgId,
            'product_id': id,
            'name': p['name'],
            'barcode': p['barcode'],
            'sale_price': p['sale_price'] ?? 0,
            'quantity': p['quantity'] ?? 0,
            'unit': p['unit'],
            'is_ingredient': p['is_ingredient'] == true ? 1 : 0,
            'is_service': p['is_service'] == true ? 1 : 0,
            'price_from': p['price_from'] == true ? 1 : 0,
            'stock_tracked': p['stock_tracked'] == false ? 0 : 1,
            'photo_key': photos[id],
            'read_at': at,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  /// The catalogue as last listed, by name, in the shape the server's rows
  /// have (`id`, booleans as booleans). Each count is the server's of then,
  /// less what this phone's sales sent since took — those reached the
  /// server after the list was read. The sales still waiting are left to
  /// the till, which takes them off whichever list it was given.
  Future<List<Map<String, Object?>>> cachedProducts(String orgId) async {
    final rows = await _db.query('cached_products',
        where: 'org_id = ?', whereArgs: [orgId], orderBy: 'name ASC');
    if (rows.isEmpty) return const [];
    final readAt = rows
        .map((r) => r['read_at'] as String)
        .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
    final sentSince = await _saleQuantities(
        'org_id = ? AND action IN $saleActions '
        'AND synced_at IS NOT NULL AND synced_at >= ?',
        [orgId, readAt]);
    return [
      for (final r in rows)
        {
          'id': r['product_id'],
          'name': r['name'],
          'barcode': r['barcode'],
          'sale_price': r['sale_price'],
          'quantity': r['stock_tracked'] == 1 && r['is_service'] == 0
              ? (r['quantity'] as num).toDouble() -
                  (sentSince[r['product_id']] ?? 0) -
                  (sentSince['name:${'${r['name']}'.trim().toLowerCase()}'] ??
                      0)
              : r['quantity'],
          'unit': r['unit'],
          'is_ingredient': r['is_ingredient'] == 1,
          'is_service': r['is_service'] == 1,
          'price_from': r['price_from'] == 1,
          'stock_tracked': r['stock_tracked'] == 1,
          'photo_key': r['photo_key'],
        },
    ];
  }

  /// Each article's picture key as last heard (122), kept beside it so the
  /// till offline shows the photographs the phone still holds.
  Future<void> keepProductPhotoKeys(
      String orgId, Map<String, String> keys) async {
    await _db.transaction((txn) async {
      await txn.update('cached_products', {'photo_key': null},
          where: 'org_id = ?', whereArgs: [orgId]);
      for (final e in keys.entries) {
        await txn.update('cached_products', {'photo_key': e.value},
            where: 'org_id = ? AND product_id = ?',
            whereArgs: [orgId, e.key]);
      }
    });
  }

  /// A sale the server took at once (not through the outbox): its lines
  /// come off the kept counts, which were read before it.
  Future<void> takeFromCachedProducts(
      String orgId, List<Map<String, Object?>> lines) async {
    final taken = <String, double>{};
    _addLines(taken, lines);
    if (taken.isEmpty) return;
    await _db.transaction((txn) async {
      final rows = await txn.query('cached_products',
          columns: ['product_id', 'name'],
          where: 'org_id = ? AND stock_tracked = 1 AND is_service = 0',
          whereArgs: [orgId]);
      for (final r in rows) {
        final id = r['product_id'] as String;
        final q = (taken[id] ?? 0) +
            (taken['name:${'${r['name']}'.trim().toLowerCase()}'] ?? 0);
        if (q <= 0) continue;
        await txn.rawUpdate(
          'UPDATE cached_products SET quantity = quantity - ? '
          'WHERE org_id = ? AND product_id = ?',
          [q, orgId, id],
        );
      }
    });
  }
}
