import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../errors.dart';
import '../farm/animal_sales.dart';
import '../rates/currency_rates.dart';
import '../orders/orders.dart';
import '../storefront/storefront_repository.dart' show VitrineSchedule;
import '../db/local_db.dart';
import 'duration.dart';
import 'fraud_guards.dart';
import 'models.dart';

/// The shop's reads and writes.
///
/// The split here is not the farm's split, and the reason is the counter.
///
/// A sale happens with a customer standing in front of the shopkeeper, so
/// recording one must never wait for the network — `record_sale()` is called
/// with a `client_uuid` and is idempotent, so a phone that is not sure whether
/// its sale landed simply sends it again and gets the same sale back. That is
/// what makes retrying safe, and retrying is what makes the shop usable in a
/// market with two bars of signal.
///
/// The counts and the day's total are read from the server, because a shop has
/// more than one person selling and no device can know what another one sold.
/// The screens say so rather than showing this phone's share as if it were the
/// whole shop.
class RetailRepository {
  RetailRepository(this._client, {LocalDb? outbox, void Function()? onQueued})
      // ignore: prefer_initializing_formals
      : _outbox = outbox,
        // ignore: prefer_initializing_formals
        _onQueued = onQueued;

  final SupabaseClient? _client;

  /// The fraud guards of 146 (batch 151): « Bloquer ce client » and
  /// « Clôturer la caisse », on the same server.
  FraudGuardsRepository get guards => FraudGuardsRepository(_client);

  /// Where a sale goes when the network does not answer (package 7). Null
  /// in tests and builds without a local database: the till then says
  /// "pas de connexion" as before.
  final LocalDb? _outbox;

  /// Nudges the sync loop after a sale is queued.
  final void Function()? _onQueued;

  bool get canQueueSales => _outbox != null;

  bool get isConfigured => _client != null;

  String? get currentUserId => _client?.auth.currentUser?.id;

  // ----------------------------------------------------------------
  // Orders sent from the vitrine (055). Reading needs membership,
  // answering needs write access — both said by the server.
  // ----------------------------------------------------------------

  /// The shop's orders, open first, newest first.
  Future<List<ShopOrder>> shopOrders(String orgId) async {
    final rows = await _requireClient()
        .rpc('shop_orders', params: {'p_org_id': orgId}) as List<dynamic>;
    return rows
        .map((r) => ShopOrder.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// How many are still waiting for an answer — the badge on the till.
  Future<int> pendingOrders(String orgId) async {
    final n = await _requireClient()
        .rpc('shop_pending_orders', params: {'p_org_id': orgId});
    return (n as num?)?.toInt() ?? 0;
  }

  /// Moves an order along: accepted, refused, ready, picked_up, delivered,
  /// cancelled. The server refuses any move not drawn in 055.
  Future<void> decideOrder(String orderId, String status) async {
    await _requireClient().rpc('decide_order', params: {
      'p_order_id': orderId,
      'p_status': status,
    });
  }

  /// A refusal with its reason, which the customer reads (115's
  /// refuse_order). On a database before 115 the refusal still goes
  /// through decide_order, without the reason.
  Future<void> refuseOrder(String orderId, String reason) async {
    final client = _requireClient();
    try {
      await client.rpc('refuse_order',
          params: {'p_order_id': orderId, 'p_reason': reason.trim()});
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      await decideOrder(orderId, 'refused');
    }
  }

  /// « Proposer une autre heure » for a booking (125): the same slot rules
  /// as asking; the customer accepts it or cancels.
  Future<void> proposeBookingTime(String orderId, DateTime at) async {
    await _requireClient().rpc('propose_booking_time', params: {
      'p_order_id': orderId,
      'p_at': at.toUtc().toIso8601String(),
    });
  }

  /// The hours « Proposer une autre heure » may move a booking to (125's
  /// booking_hours): the very ones the server holds the proposal to — the
  /// business's own, even while its vitrine is closed to the street (when
  /// storefront() says nothing), 08:00–20:00 every day when none are set.
  /// Null only when they cannot be read (no network): the sheet then offers
  /// 125's default, and a time outside the real hours is refused by the
  /// server in its own words, shown on the step.
  Future<VitrineSchedule?> bookingHours(String orgId) async {
    final client = _client;
    if (client == null) return null;
    try {
      final hours = await client.rpc('booking_hours', params: {'p_org_id': orgId});
      return VitrineSchedule.fromJson(hours);
    } catch (_) {
      return null;
    }
  }

  /// How long each open order has sat in its state, and which are stuck
  /// (073). Keyed by order id; empty on a database before 073.
  Future<Map<String, OrderClock>> orderClocks(String orgId) async {
    final client = _client;
    if (client == null) return const {};
    try {
      final rows = await client
          .rpc('shop_order_clocks', params: {'p_org_id': orgId}) as List<dynamic>;
      return {
        for (final r in rows)
          '${(r as Map)['order_id']}':
              OrderClock.fromRow(Map<String, dynamic>.from(r)),
      };
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return const {};
      rethrow;
    }
  }

  /// Calls [onChange] whenever one of the shop's orders is placed or moves
  /// (074, Supabase Realtime under the orders' own row security). Returns
  /// the way to stop listening; a no-op without a client.
  void Function() watchOrders(String orgId, void Function() onChange) {
    final client = _client;
    if (client == null) return () {};
    final channel = client
        .channel('orders-$orgId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'orders',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'org_id',
            value: orgId,
          ),
          callback: (_) => onChange(),
        )
        .subscribe();
    return () => client.removeChannel(channel);
  }

  /// "Je livre moi-même" (073): a delivery nobody took, carried by the shop.
  Future<void> deliverSelf(String orderId) async {
    await _requireClient()
        .rpc('shop_deliver_self', params: {'p_order_id': orderId});
  }

  /// Cash orders couriers delivered and have not handed over yet (073).
  Future<List<CashOwed>> cashOwed(String orgId) async {
    final client = _client;
    if (client == null) return const [];
    try {
      final rows = await client
          .rpc('shop_cash_owed', params: {'p_org_id': orgId}) as List<dynamic>;
      return rows
          .map((r) => CashOwed.fromRow(Map<String, dynamic>.from(r as Map)))
          .toList();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return const [];
      rethrow;
    }
  }

  /// The shop's word that a courier handed over an order's cash (073).
  Future<void> confirmCashReceived(String orderId) async {
    await _requireClient()
        .rpc('confirm_cash_received', params: {'p_order_id': orderId});
  }

  /// The shop's own couriers (073).
  Future<List<OrgCourier>> orgCouriers(String orgId) async {
    final client = _client;
    if (client == null) return const [];
    try {
      final rows = await client
          .rpc('org_courier_list', params: {'p_org_id': orgId}) as List<dynamic>;
      return rows
          .map((r) => OrgCourier.fromRow(Map<String, dynamic>.from(r as Map)))
          .toList();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return const [];
      rethrow;
    }
  }

  /// Names an approved courier, found by phone, as the shop's own; returns
  /// their name.
  Future<String> addOrgCourier(String orgId, String phone) async {
    final v = await _requireClient().rpc('add_org_courier', params: {
      'p_org_id': orgId,
      'p_phone': phone,
    });
    return '$v';
  }

  Future<void> removeOrgCourier(String orgId, String userId) async {
    await _requireClient().rpc('remove_org_courier', params: {
      'p_org_id': orgId,
      'p_user_id': userId,
    });
  }

  /// The shop's word that the money arrived (057) — or that a tap was a
  /// mistake. Only the shop's writers may say either.
  Future<void> setOrderPaid(String orderId, bool paid) async {
    await _requireClient().rpc('set_order_paid', params: {
      'p_order_id': orderId,
      'p_paid': paid,
    });
  }

  // ----------------------------------------------------------------
  // What is on the shelves
  // ----------------------------------------------------------------

  /// True once [products] found a database before 098, with no
  /// `is_service` column: « Mes services » then says so rather than
  /// saving a service that would land as an article.
  bool servicesMissing = false;

  /// True once [products] found a database before 131, with no
  /// `stock_tracked` column: the article form then offers no « Suivre le
  /// stock » (writing it would fail), and every article is followed.
  bool stockTrackingMissing = false;

  /// True once [products] (or a save) found a database before 136, with no
  /// `duration_minutes` column: no photo after the first is offered, a
  /// service's duration goes into its description as before (« Durée :
  /// 1 h »), and a description keeps 064's 300 characters.
  bool get itemPhotosMissing => _itemPhotosMissing;
  set itemPhotosMissing(bool missing) {
    _itemPhotosMissing = missing;
    _itemPhotosKnown = true;
  }

  bool _itemPhotosMissing = false;
  bool _itemPhotosKnown = false;

  /// 136 is known to be there: a read or a door answered with it. Until
  /// then nothing is promised that an older database would refuse.
  bool get itemPhotosLive => _itemPhotosKnown && !_itemPhotosMissing;

  /// How long a description may be, in characters as Postgres counts them
  /// (code points, char_length): 1,000 once 136 is known to be there, 300
  /// (064's) before — or while nothing has been read yet.
  int get descriptionMax => itemPhotosLive ? 1000 : 300;

  /// The catalogue, from the server. The active list — the one the till
  /// sells from — is kept on the phone each time it is read, for
  /// [tillProducts] to fall back on when the server cannot answer.
  Future<List<Product>> products(String orgId, {bool activeOnly = true}) async {
    final askedAt = DateTime.now();
    final rows = await _readProducts(orgId, activeOnly: activeOnly);
    final outbox = _outbox;
    if (activeOnly && outbox != null) {
      try {
        await outbox.cacheProducts(
            orgId, [for (final p in rows) p.toShelfRow()],
            askedAt: askedAt);
      } catch (_) {
        // Best-effort: the next read keeps it.
      }
    }
    return rows;
  }

  /// What « Vente » sells from (shop and farm): the server's catalogue,
  /// asked for at most [timeout] — else, offline or stalled, the one this
  /// phone last read, with [fromDevice] set for the till to say so. Its
  /// counts are the server's of then less this phone's sales sent since;
  /// the sales still waiting the till takes off itself, as it does online.
  /// Nothing kept: the server's failure, as before.
  Future<({List<Product> products, bool fromDevice})> tillProducts(
    String orgId, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    try {
      return (
        products: await products(orgId).timeout(timeout),
        fromDevice: false
      );
    } catch (_) {
      final kept = await keptProducts(orgId);
      if (kept.isEmpty) rethrow;
      return (products: kept, fromDevice: true);
    }
  }

  /// The catalogue this phone last read, for [orgId]; empty when none.
  Future<List<Product>> keptProducts(String orgId) async {
    try {
      final rows = await _outbox?.cachedProducts(orgId) ?? const [];
      return [for (final r in rows) Product.fromRow(r)];
    } catch (_) {
      return const [];
    }
  }

  Future<List<Product>> _readProducts(String orgId,
      {required bool activeOnly}) async {
    // is_published was missing from this list for a while: the edit sheet
    // then read every article as "not on the vitrine", showed the switch
    // off, and saving the sheet — any edit, a price — quietly unpublished
    // an article that was in the window. The row must carry everything the
    // sheet can write back.
    const columns = 'id, name, barcode, serial, cost_price, sale_price, '
        'quantity, expires_on, low_stock_at, is_ingredient, is_published';
    // The service's duration (136) first; a database before it answers
    // 42703 and the duration stays in the description, as before.
    try {
      final rows = await _products(orgId,
          '$columns, description, unit, available_from, is_service, price_from, stock_tracked, duration_minutes',
          activeOnly: activeOnly);
      servicesMissing = false;
      stockTrackingMissing = false;
      itemPhotosMissing = false;
      return rows;
    } on PostgrestException catch (error) {
      if (error.code != '42703') rethrow;
      itemPhotosMissing = true;
    }
    // « Suivre le stock » (131) next; a database before it answers 42703
    // and the article is read as followed, as every article was.
    try {
      final rows = await _products(orgId,
          '$columns, description, unit, available_from, is_service, price_from, stock_tracked',
          activeOnly: activeOnly);
      servicesMissing = false;
      stockTrackingMissing = false;
      return rows;
    } on PostgrestException catch (error) {
      if (error.code != '42703') rethrow;
      stockTrackingMissing = true;
    }
    try {
      final rows = await _products(orgId,
          '$columns, description, unit, available_from, is_service, price_from',
          activeOnly: activeOnly);
      servicesMissing = false;
      return rows;
    } on PostgrestException catch (error) {
      // Before 098: no services yet, every row is goods.
      if (error.code != '42703') rethrow;
      servicesMissing = true;
    }
    try {
      return await _products(
          orgId, '$columns, description, unit, available_from',
          activeOnly: activeOnly);
    } on PostgrestException catch (error) {
      if (error.code == '42703') {
        // Before 083: no unit or date yet, the description is there.
        try {
          return await _products(orgId, '$columns, description',
              activeOnly: activeOnly);
        } on PostgrestException catch (e) {
          if (e.code != '42703') rethrow;
        }
      }
      // The app deploys before the owner pastes the bundle; between the two
      // the column of 064 is not there yet. A shelf with no descriptions
      // beats no shelf at all.
      if (error.code != '42703') rethrow;
      return _products(orgId, columns, activeOnly: activeOnly);
    }
  }

  Future<List<Product>> _products(String orgId, String columns,
      {required bool activeOnly}) async {
    final client = _requireClient();
    var query = client.from('products').select(columns).eq('org_id', orgId);
    if (activeOnly) query = query.eq('is_active', true);

    final rows = await query.order('name', ascending: true);
    return (rows as List)
        .map((r) => Product.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Stock that dies soon, most urgent first.
  Future<List<ExpiringProduct>> expiring(String orgId,
      {int within = 14}) async {
    final client = _requireClient();
    final rows = await client.rpc('expiring_products', params: {
      'p_org_id': orgId,
      'p_within': within,
    }) as List<dynamic>;

    return rows
        .map(
            (r) => ExpiringProduct.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// The cost of stock that was sold inside its last [within] days rather than
  /// thrown away. A definition, not a measurement — see the comment on
  /// `losses_avoided()` in 011.
  Future<double> lossesAvoided(String orgId, {int within = 14}) async {
    final client = _requireClient();
    final value = await client.rpc('losses_avoided', params: {
      'p_org_id': orgId,
      'p_within': within,
    });
    if (value == null) return 0;
    return value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  }

  Future<StoreDay> day(String orgId, {DateTime? on}) async {
    final client = _requireClient();
    final date = on ?? DateTime.now();
    final params = {'p_org_id': orgId, 'p_on': _date(date)};
    List<dynamic> rows;
    try {
      // The phone's own day (145): its date from local midnight to local
      // midnight, the offset telling the server where midnight is. Before
      // 145 the server counted the UTC day of that date — a shop at UTC+1
      // saw its 00:30 sale on yesterday's figures.
      rows = await client.rpc('store_day', params: {
        ...params,
        'p_utc_offset_minutes': date.timeZoneOffset.inMinutes,
      }) as List<dynamic>;
    } catch (error) {
      // A database without 145 yet: the UTC day, as before.
      if (!isSchemaOutOfDate(error)) rethrow;
      rows = await client.rpc('store_day', params: params) as List<dynamic>;
    }

    if (rows.isEmpty) return const StoreDay();
    return StoreDay.fromRow(Map<String, dynamic>.from(rows.first as Map));
  }

  // ----------------------------------------------------------------
  // Selling
  // ----------------------------------------------------------------

  /// Records a sale and returns its id.
  ///
  /// [clientUuid] is what makes a retry safe: the server returns the original
  /// sale rather than selling the same goods twice. Callers should generate it
  /// once per basket and reuse it across retries, never per attempt.
  /// [customerName] turns the sale into a credit sale when [method] is
  /// 'credit': same lines, same stock movement, same day totals — the money
  /// lands in créances and the carnet gains a debt naming what was taken.
  Future<String> recordSale({
    required String orgId,
    required List<SaleLineDraft> lines,
    String method = 'cash',
    String? note,
    String? clientUuid,
    String? deviceId,
    String? customerName,
    String? customerPhone,
  }) async {
    final client = _requireClient();
    if (lines.isEmpty) {
      throw StateError('Ajoutez au moins un article avant d\'enregistrer.');
    }

    final id = await client.rpc('record_sale', params: {
      'p_org_id': orgId,
      'p_lines': lines.map((l) => l.toJson()).toList(),
      'p_method': method,
      if (note != null && note.isNotEmpty) 'p_note': note,
      'p_client_uuid': ?clientUuid,
      'p_device_id': ?deviceId,
      if (customerName != null && customerName.isNotEmpty)
        'p_customer_name': customerName,
      if (customerPhone != null && customerPhone.isNotEmpty)
        'p_customer_phone': customerPhone,
    });
    // Taken off the till's copy on the phone too, which was read before it:
    // should the next read fail, the till does not offer it again.
    try {
      await _outbox?.takeFromCachedProducts(
          orgId, [for (final l in lines) l.toJson()]);
    } catch (_) {}
    return id as String;
  }

  /// Keeps a sale on the phone to be sent when the network returns, with
  /// the same parameters [recordSale] would have sent and the same client
  /// uuid, so a sale that did land is not sold twice.
  Future<void> queueSale({
    required String orgId,
    required List<SaleLineDraft> lines,
    required String clientUuid,
    String method = 'cash',
    String? note,
    String? customerName,
  }) async {
    final outbox = _outbox;
    if (outbox == null) {
      throw StateError('Pas de connexion. Réessayez quand le réseau revient.');
    }
    await outbox.queueSale(orgId: orgId, clientUuid: clientUuid, params: {
      'p_org_id': orgId,
      'p_lines': lines.map((l) => l.toJson()).toList(),
      'p_method': method,
      if (note != null && note.isNotEmpty) 'p_note': note,
      'p_client_uuid': clientUuid,
      if (customerName != null && customerName.isNotEmpty)
        'p_customer_name': customerName,
    });
    _onQueued?.call();
  }

  /// A farm's paid sale, sent or kept: its money on the phone, for the
  /// home's « Reçu » ([LocalDb.noteTakings]). Nothing without a phone.
  Future<void> noteTakings({
    required String orgId,
    required String clientUuid,
    required double amount,
    required String method,
  }) async {
    await _outbox?.noteTakings(
        orgId: orgId, clientUuid: clientUuid, amount: amount, method: method);
  }

  // ----------------------------------------------------------------
  // A farm's animals at the till (150). One sale, one count: the sale and
  // the group's « sold » go together, on the server, in one transaction.
  // ----------------------------------------------------------------

  /// What « Vente » may sell of the farm's animals: its open groups, how
  /// many each has alive, the article that follows each. Null while the
  /// database has not had 150 (the till sells articles only, as before) —
  /// or offline with nothing kept. Each answer is kept on the phone, for
  /// the till with no signal ([AnimalShelf.fromDevice]).
  ///
  /// Kept with when it was asked: read back, each group's count is less
  /// what this phone's sales sent since took (the server had not counted
  /// them when it answered) — the till takes the ones still waiting off
  /// itself, as for the shelf.
  Future<AnimalShelf?> animalsForSale(String orgId,
      {Duration timeout = const Duration(seconds: 12)}) async {
    final key = _keptAnimalsKey(orgId);
    final askedAt = DateTime.now();
    try {
      final rows = await _requireClient()
          .rpc('farm_animals_for_sale', params: {'p_org_id': orgId})
          .timeout(timeout) as List<dynamic>;
      final animals = [
        for (final r in rows) AnimalForSale.fromRow(Map<String, dynamic>.from(r as Map)),
      ];
      try {
        await _outbox?.writePref(key, jsonEncode({
          'at': askedAt.toUtc().toIso8601String(),
          'rows': [for (final a in animals) a.toRow()],
        }));
      } catch (_) {}
      return AnimalShelf(animals);
    } catch (error) {
      if (isSchemaOutOfDate(error)) {
        try {
          await _outbox?.writePref(key, null);
        } catch (_) {}
        return null;
      }
      return _keptAnimals(orgId);
    }
  }

  String _keptAnimalsKey(String orgId) =>
      '${LocalDb.personalPrefPrefix}animals_for_sale:$orgId';

  /// The list this phone last heard, less its sales sent since; null when
  /// none is kept.
  Future<AnimalShelf?> _keptAnimals(String orgId) async {
    final outbox = _outbox;
    if (outbox == null) return null;
    try {
      final kept = await outbox.readPref(_keptAnimalsKey(orgId));
      if (kept == null) return null;
      final map = jsonDecode(kept) as Map;
      final at = DateTime.parse('${map['at']}');
      final sent = await outbox.saleQuantitiesSentSince(orgId, at);
      return AnimalShelf([
        for (final r in map['rows'] as List)
          () {
            final a = AnimalForSale.fromRow(Map<String, dynamic>.from(r as Map));
            final left = a.alive - (sent[a.waitingKey] ?? 0);
            return AnimalForSale(
              kind: a.kind,
              groupId: a.groupId,
              label: a.label,
              detail: a.detail,
              alive: left < 0 ? 0 : left.round(),
              productId: a.productId,
              productName: a.productName,
              salePrice: a.salePrice,
              unit: a.unit,
            );
          }(),
      ], fromDevice: true);
    } catch (_) {
      return null;
    }
  }

  /// A sale the server took at once: its heads come off the kept list too,
  /// should the next read find no signal.
  Future<void> _takeFromKeptAnimals(String orgId, List<SaleLineDraft> lines) async {
    final outbox = _outbox;
    if (outbox == null) return;
    final key = _keptAnimalsKey(orgId);
    final kept = await outbox.readPref(key);
    if (kept == null) return;
    final map = Map<String, dynamic>.from(jsonDecode(kept) as Map);
    final taken = <String, double>{};
    for (final l in lines) {
      final k = l.flockId != null ? 'flock:${l.flockId}' : l.herdId != null ? 'herd:${l.herdId}' : null;
      if (k != null) taken[k] = (taken[k] ?? 0) + l.quantity;
    }
    map['rows'] = [
      for (final r in map['rows'] as List)
        () {
          final row = Map<String, dynamic>.from(r as Map);
          final t = taken['${row['kind']}:${row['group_id']}'] ?? 0;
          final alive = ((row['alive'] as num?) ?? 0) - t;
          row['alive'] = alive < 0 ? 0 : alive;
          return row;
        }(),
    ];
    await outbox.writePref(key, jsonEncode(map));
  }

  /// A sale with a group of animals in it (150's sell_animals): the same
  /// parameters as [recordSale]; the server makes the group's article when
  /// it has none, records the sale once and lowers the group's count in the
  /// same transaction. Idempotent by [clientUuid]. [groups] names each
  /// group's line for the farm's day list ([LocalDb.noteAnimalSale]).
  Future<String> recordAnimalSale({
    required String orgId,
    required List<SaleLineDraft> lines,
    required String clientUuid,
    String method = 'cash',
    String? note,
    String? customerName,
    String? customerPhone,
    Map<String, String> groups = const {},
  }) async {
    final client = _requireClient();
    final id = await client.rpc('sell_animals', params: {
      'p_org_id': orgId,
      'p_lines': lines.map((l) => l.toJson()).toList(),
      'p_method': method,
      if (note != null && note.isNotEmpty) 'p_note': note,
      'p_client_uuid': clientUuid,
      if (customerName != null && customerName.isNotEmpty)
        'p_customer_name': customerName,
      if (customerPhone != null && customerPhone.isNotEmpty)
        'p_customer_phone': customerPhone,
    });
    try {
      await _outbox?.takeFromCachedProducts(
          orgId, [for (final l in lines) l.toJson()]);
      await _takeFromKeptAnimals(orgId, lines);
      await _noteAnimals(orgId, clientUuid, lines, groups);
    } catch (_) {}
    return id as String;
  }

  /// Keeps an animal sale on the phone (no signal): the same parameters
  /// [recordAnimalSale] would have sent, its client uuid, action
  /// 'sell_animals'. On the server once, however often it is sent.
  Future<void> queueAnimalSale({
    required String orgId,
    required List<SaleLineDraft> lines,
    required String clientUuid,
    String method = 'cash',
    String? note,
    String? customerName,
    Map<String, String> groups = const {},
  }) async {
    final outbox = _outbox;
    if (outbox == null) {
      throw StateError('Pas de connexion. Réessayez quand le réseau revient.');
    }
    await outbox.queueSale(
      orgId: orgId,
      clientUuid: clientUuid,
      action: 'sell_animals',
      params: {
        'p_org_id': orgId,
        'p_lines': lines.map((l) => l.toJson()).toList(),
        'p_method': method,
        if (note != null && note.isNotEmpty) 'p_note': note,
        'p_client_uuid': clientUuid,
        if (customerName != null && customerName.isNotEmpty)
          'p_customer_name': customerName,
      },
    );
    try {
      await _noteAnimals(orgId, clientUuid, lines, groups);
    } catch (_) {}
    _onQueued?.call();
  }

  /// One line on the farm's day list per sale with animals in it: the
  /// group (or groups) and how many heads.
  Future<void> _noteAnimals(String orgId, String clientUuid,
      List<SaleLineDraft> lines, Map<String, String> groups) async {
    final outbox = _outbox;
    if (outbox == null) return;
    final heads = <String, double>{};
    for (final l in lines) {
      final id = l.flockId ?? l.herdId;
      if (id == null) continue;
      heads[id] = (heads[id] ?? 0) + l.quantity;
    }
    if (heads.isEmpty) return;
    await outbox.noteAnimalSale(
      orgId: orgId,
      clientUuid: clientUuid,
      subject: [for (final id in heads.keys) groups[id] ?? ''].where((s) => s.isNotEmpty).join(', '),
      quantity: heads.values.fold(0, (a, b) => a + b),
    );
  }

  /// « Suit des animaux » (150): the article follows [flockId] or [herdId]
  /// — its count becomes the group's — or neither (both null): it stops,
  /// and counts nothing of its own. Returns the article's new count.
  Future<double> linkProductAnimals(String productId,
      {String? flockId, String? herdId}) async {
    final v = await _requireClient().rpc('link_product_animals', params: {
      'p_product_id': productId,
      'p_flock_id': flockId,
      'p_herd_id': herdId,
    });
    return v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
  }

  /// Sales on this phone waiting for the network, for [orgId].
  Future<int> pendingSales(String orgId) async =>
      await _outbox?.pendingSales(orgId) ?? 0;

  /// Sales this phone kept offline that the server then refused for good
  /// (101: the stock was not there), for the owner to read.
  Future<List<Map<String, Object?>>> refusedSales(String orgId) async =>
      await _outbox?.refusedActions(orgId) ?? const [];

  /// The owner has read it; nothing was recorded, so nothing else moves.
  Future<void> dismissRefused(String clientUuid) async =>
      _outbox?.dismissRefused(clientUuid);

  /// The stock is corrected: the refused sale is sent again as it was, with
  /// its own client_uuid, and the outbox is woken.
  Future<void> requeueRefused(String clientUuid) async {
    await _outbox?.requeueRefused(clientUuid);
    _onQueued?.call();
  }

  /// What the sales waiting on this phone will still take from the shelf
  /// (by product id, or `name:<name>` for a typed line).
  Future<Map<String, double>> pendingSaleQuantities(String orgId) async =>
      await _outbox?.pendingSaleQuantities(orgId) ?? const {};

  /// The shelf as the server holds it now, for [productIds]: the Wave till
  /// asks before it shows its QR, so a customer never pays for what the
  /// server will refuse.
  Future<Map<String, double>> freshStock(
      String orgId, List<String> productIds) async {
    if (productIds.isEmpty) return const {};
    final rows = await _requireClient()
        .from('products')
        .select('id, quantity')
        .eq('org_id', orgId)
        .inFilter('id', productIds);
    return {
      for (final r in rows as List)
        '${(r as Map)['id']}': (r['quantity'] as num?)?.toDouble() ?? 0,
    };
  }

  /// "Tout publier" (070): every active, priced, non-ingredient article on
  /// the vitrine at once. Returns how many were published. Refused unless
  /// the articles dial lets this person edit.
  Future<int> publishAll(String orgId) async {
    final v = await _requireClient()
        .rpc('publish_all_products', params: {'p_org_id': orgId});
    return (v as num?)?.toInt() ?? 0;
  }

  /// The vitrine's shelf against its minimum (070, 092): on it, priced and
  /// ready but not on it, and how many open it. Null when it can't be read
  /// (no network, no member, an older database).
  Future<({int published, int ready, int min})?> vitrineShelf(
      String orgId) async {
    final client = _client;
    if (client == null) return null;
    try {
      final v = await client
          .rpc('vitrine_checklist', params: {'p_org_id': orgId});
      if (v is! Map) return null;
      int n(Object? x) => x is num ? x.toInt() : int.tryParse('$x') ?? 0;
      final min = n(v['min_items']);
      return (
        published: n(v['published']),
        ready: n(v['unpublished']),
        min: min < 1 ? 1 : min,
      );
    } catch (_) {
      return null;
    }
  }

  // ----------------------------------------------------------------
  // Corrections (042). Undoing a transaction the honest way: a reversal that
  // cancels it in both the stock count and the ledger, so accounting and
  // analysis correct themselves. Reads for the corrections screen, and the
  // one write it needs that did not exist before (a delivery's reversal).
  // ----------------------------------------------------------------

  /// Recent sales, newest first — for the corrections screen. Each carries
  /// whether it has already been returned.
  Future<List<SaleSummary>> recentSales(String orgId, {int limit = 50}) async {
    final client = _requireClient();
    final rows = await client.rpc('recent_sales', params: {
      'p_org_id': orgId,
      'p_limit': limit,
    }) as List<dynamic>;
    return rows
        .map((r) => SaleSummary.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Recent deliveries (purchases/stock entries), newest first — for the
  /// corrections screen. Each carries whether it has already been reversed.
  Future<List<Delivery>> recentDeliveries(String orgId, {int limit = 50}) async {
    final client = _requireClient();
    final rows = await client.rpc('recent_deliveries', params: {
      'p_org_id': orgId,
      'p_limit': limit,
    }) as List<dynamic>;
    return rows
        .map((r) => Delivery.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Reverses a delivery: the goods leave the count they were added to, and the
  /// purchase is reversed in the books. Owner/admin only, enforced server-side.
  Future<void> reverseReceipt(String receiptId, {String? reason}) async {
    final client = _requireClient();
    await client.rpc('reverse_receipt', params: {
      'p_receipt_id': receiptId,
      if (reason != null && reason.trim().isNotEmpty) 'p_reason': reason.trim(),
    });
  }

  /// Undoes a sale by writing a return against it. The original stays.
  Future<String> recordReturn(String saleId, {String? note}) async {
    final client = _requireClient();
    final id = await client.rpc('record_return', params: {
      'p_sale_id': saleId,
      if (note != null && note.isNotEmpty) 'p_note': note,
    });
    return id as String;
  }

  // ----------------------------------------------------------------
  // Wave mobile payment (037). Prep: the QR handle and the receipt facts.
  // ----------------------------------------------------------------

  /// The business's Wave handle — what its payment QR encodes — or null when
  /// the owner has not set one, in which case the sale sheet never offers Wave.
  Future<String?> waveMerchant(String orgId) async {
    final client = _requireClient();
    final row = await client
        .from('orgs')
        .select('wave_merchant')
        .eq('id', orgId)
        .maybeSingle();
    final value = row?['wave_merchant'] as String?;
    return (value != null && value.trim().isNotEmpty) ? value : null;
  }

  /// Sets (or clears, with null) the business's Wave handle. Admin-only,
  /// enforced by set_org_wave() server-side.
  Future<void> setWaveMerchant(String orgId, String? merchant) async {
    final client = _requireClient();
    await client.rpc('set_org_wave', params: {
      'p_org_id': orgId,
      'p_merchant': merchant,
    });
  }

  /// Stamps the Wave sender's name (and reference) onto a recorded sale and
  /// marks the payment confirmed — the step the webhook will one day take.
  Future<void> confirmWavePayment({
    required String saleId,
    required String sender,
    String? reference,
  }) async {
    final client = _requireClient();
    await client.rpc('attach_wave_payment', params: {
      'p_sale_id': saleId,
      'p_sender': sender,
      if (reference != null && reference.isNotEmpty) 'p_ref': reference,
      'p_status': 'confirmed',
    });
  }

  // ----------------------------------------------------------------
  // Multi-currency (039). The owner's rates, read at the till; the tender
  // stamped after a foreign-currency sale.
  // ----------------------------------------------------------------

  /// The business's exchange rates. Empty when the owner has set none — the
  /// sale sheet then shows no currency chips at all.
  Future<List<CurrencyRate>> currencyRates(String orgId) async {
    final client = _requireClient();
    final rows = await client
        .from('org_currency_rates')
        .select('currency, rate')
        .eq('org_id', orgId)
        .order('currency', ascending: true);
    return (rows as List)
        .map((r) => CurrencyRate.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Describes how a recorded sale was physically paid when the cash was a
  /// foreign currency. Receipt facts only — the ledger already holds the sale
  /// in the home currency and cannot be steered by this.
  Future<void> attachSaleTender({
    required String saleId,
    required String currency,
    required double amount,
    required double rate,
  }) async {
    final client = _requireClient();
    await client.rpc('attach_sale_tender', params: {
      'p_sale_id': saleId,
      'p_currency': currency,
      'p_amount': amount,
      'p_rate': rate,
    });
  }

  // ----------------------------------------------------------------
  // Stocking
  // ----------------------------------------------------------------

  Future<String> ensureProduct({
    required String orgId,
    required String name,
    double? salePrice,
    double? costPrice,
    String? barcode,
    DateTime? expiresOn,
    bool isService = false,
  }) async {
    final client = _requireClient();
    final params = {
      'p_org_id': orgId,
      'p_name': name,
      'p_sale_price': ?salePrice,
      'p_cost_price': ?costPrice,
      if (barcode != null && barcode.isNotEmpty) 'p_barcode': barcode,
      if (expiresOn != null) 'p_expires_on': _date(expiresOn),
      if (currentUserId != null) 'p_actor': currentUserId,
    };
    // The kind being created (098): a service never revives or converts an
    // article of that name, an article never takes back a service — the
    // server refuses either in French.
    try {
      final id = await client.rpc('ensure_product',
          params: {...params, 'p_is_service': isService});
      return id as String;
    } on PostgrestException catch (error) {
      // Before 098 there is no p_is_service, and no service either: an
      // article is created the way it always was. A service is not.
      if (isService || !isSchemaOutOfDate(error)) rethrow;
    }
    final id = await client.rpc('ensure_product', params: params);
    return id as String;
  }

  /// A delivery arriving: raises the count and books the purchase.
  Future<void> receive({
    required String orgId,
    required String productId,
    required double quantity,
    double? unitCost,
    DateTime? expiresOn,
    String method = 'cash',
    String? clientUuid,
  }) async {
    final client = _requireClient();
    await client.rpc('receive_products', params: {
      'p_org_id': orgId,
      'p_product_id': productId,
      'p_quantity': quantity,
      'p_unit_cost': ?unitCost,
      if (expiresOn != null) 'p_expires_on': _date(expiresOn),
      'p_method': method,
      'p_client_uuid': ?clientUuid,
    });
  }

  /// The serial number of one physical unit — a phone, a radio, a panel.
  /// Deliberately not unique server-side: a mistyped duplicate must not stop
  /// a sale at the counter.
  Future<void> setSerial(String productId, String serial) async {
    final client = _requireClient();
    await client.rpc('set_product_serial', params: {
      'p_product_id': productId,
      'p_serial': serial,
    });
  }

  /// Every article's picture for a shop, product id → photo key (079): its
  /// most recent photograph, PDFs left out. One call for the whole Articles
  /// page instead of one per row. Empty on a database before 079, or with
  /// no signal — the page then shows initials, as for an article with none.
  Future<Map<String, String>> photoKeys(String orgId) async {
    final client = _client;
    if (client == null) return const {};
    try {
      final rows = await client.rpc('product_photo_keys', params: {
        'p_org_id': orgId,
      }) as List<dynamic>;
      final keys = _photoKeysHeard[orgId] = {
        for (final r in rows)
          if (r is Map && r['product_id'] != null && r['photo_key'] != null)
            '${r['product_id']}': '${r['photo_key']}',
      };
      try {
        await _outbox?.keepProductPhotoKeys(orgId, keys);
      } catch (_) {}
      return keys;
    } catch (_) {
      // No signal (122): the keys last heard while the app is open, so the
      // till and the list still find the pictures the phone holds — and on
      // a cold start, the ones kept beside the till's catalogue.
      final heard = _photoKeysHeard[orgId];
      if (heard != null) return heard;
      try {
        return {
          for (final r in await _outbox?.cachedProducts(orgId) ?? const [])
            if (r['photo_key'] != null) '${r['id']}': '${r['photo_key']}',
        };
      } catch (_) {
        return const {};
      }
    }
  }

  /// [photoKeys]' last answer per business, for every repository of the app.
  static final _photoKeysHeard = <String, Map<String, String>>{};

  /// The photographs of a product — the delivery note it arrived on, the
  /// picture of the thing itself. `documents.product_id` has existed since
  /// 013; this is what reads it back the other way round.
  Future<List<Map<String, dynamic>>> photos(String productId) async {
    final client = _requireClient();
    final rows = await client.rpc('product_photos', params: {
      'p_product_id': productId,
    }) as List<dynamic>;
    return rows.map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  /// Name, shelf price, cost, expiry and reorder point. Everything a
  /// shopkeeper is allowed to change about a product after it exists. A
  /// rename cannot rewrite history: sale lines, production inputs and
  /// receipts all snapshot the name they saw.
  Future<void> updateProduct(
    String productId, {
    String? name,
    double? salePrice,
    double? costPrice,
    DateTime? expiresOn,
    double? lowStockAt,
    bool? isActive,
    bool? isIngredient,
    bool? isPublished,
    String? description,
    String? unit,
    DateTime? availableFrom,
    bool clearAvailableFrom = false,
    double? quantity,
    bool? isService,
    bool? priceFrom,
    bool? stockTracked,
  }) async {
    final client = _requireClient();
    final List<dynamic> rows;
    try {
      rows = await _updateProductRow(client, productId, {
          if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
          'sale_price': ?salePrice,
          'cost_price': ?costPrice,
          if (expiresOn != null) 'expires_on': _date(expiresOn),
          'low_stock_at': ?lowStockAt,
          'is_active': ?isActive,
          'is_ingredient': ?isIngredient,
          'is_published': ?isPublished,
          // An emptied field clears the description rather than keeping the
          // old words on the vitrine: null, not the empty string.
          if (description != null)
            'description':
                description.trim().isEmpty ? null : description.trim(),
          // 083's farm fields: sent only when given, so a shop's edit on a
          // database before 083 still saves.
          if (unit != null) 'unit': unit.trim().isEmpty ? null : unit.trim(),
          if (availableFrom != null) 'available_from': _date(availableFrom),
          if (clearAvailableFrom) 'available_from': null,
          // A farm counts what it has to sell by hand: it grew it, it did
          // not buy it, so no purchase is booked (receive() would).
          'quantity': ?quantity,
          // 098's service fields: sent only by the services sheet, so an
          // article's edit on a database before 098 still saves.
          'is_service': ?isService,
          'price_from': ?priceFrom,
          // « Suivre le stock » (131): sent only when the form changed it,
          // so an edit on a database before 131 still saves.
          'stock_tracked': ?stockTracked,
        });
    } on PostgrestException catch (e) {
      // 23514 on the description's length: 064's 300 characters still hold
      // — a database before 136. Said once, every field keeps 300 after.
      if (e.code == '23514' && '${e.message} ${e.details}'.contains('products_description_length')) {
        itemPhotosMissing = true;
      }
      rethrow;
    }
    if (rows.isEmpty) {
      throw StateError(
        "La modification n'a pas été enregistrée. Vérifiez que vous avez le "
        'droit de modifier les articles de cette boutique.',
      );
    }
  }

  Future<List<dynamic>> _updateProductRow(
      SupabaseClient client, String productId, Map<String, Object?> values) async {
    // `.select()` turns a silent no-op into a fact we can check. A PostgREST
    // update that matches no row — because RLS refused it, or the id is not in
    // this org — returns success with an empty list, and that is exactly how
    // "editing an article did nothing, with no error" reached the shop floor
    // once. If nothing came back, the edit did not land: say so, loudly,
    // rather than popping the sheet as if it had.
    final rows = await client
        .from('products')
        .update(values)
        .eq('id', productId)
        .select('id');
    return rows as List;
  }

  /// A service's duration (136), [minutes] null to clear it. Before 136
  /// there is no column: the duration opens the description as the service
  /// flow always wrote it (« Durée : 1 h »), [description] after it — the
  /// words the screen holds now.
  Future<void> setServiceDuration(String productId, int? minutes,
      {String? description}) async {
    if (!itemPhotosMissing) {
      try {
        final client = _requireClient();
        await client
            .from('products')
            .update({'duration_minutes': minutes})
            .eq('id', productId)
            .select('id');
        itemPhotosMissing = false;
        return;
      } on PostgrestException catch (e) {
        // PGRST204 / 42703: no such column — a database before 136.
        if (e.code != 'PGRST204' && e.code != '42703') rethrow;
        itemPhotosMissing = true;
      }
    }
    if (minutes == null) return;
    await updateProduct(productId,
        description: legacyDurationDescription(minutes, description));
  }

  /// « Durée : 1 h » and the words after it — the description a database
  /// before 136 carries a service's duration in.
  /// How many characters « Durée : 1 h » and its line break take before
  /// the words, on a database before 136 (0 without a duration).
  static int legacyDurationPrefix(int? minutes) =>
      minutes == null ? 0 : legacyDurationDescription(minutes, null).runes.length + 1;

  static String legacyDurationDescription(int minutes, String? description) {
    final rest = description?.trim() ?? '';
    final line = 'Durée : ${formatDuration(minutes, plain: true)}';
    return rest.isEmpty ? line : '$line\n$rest';
  }

  // ----------------------------------------------------------------
  // An item's photos (136): the gallery, in order, the first its cover
  // ----------------------------------------------------------------

  /// The item's photos in order and how many it may hold (1 on Basic).
  /// Null on a database before 136 (and [itemPhotosMissing] set).
  Future<ItemGallery?> gallery(String productId) =>
      _gallery('product_gallery', {'p_product_id': productId});

  /// One more photo, last: [documentId] is a photo the business already
  /// has (sent through the uploads Worker first). Refused by the server on
  /// Basic and past max_item_photos_pro.
  Future<ItemGallery?> addPhoto(String productId, String documentId) =>
      _gallery('product_photo_add', {'p_product_id': productId, 'p_document_id': documentId});

  /// The photos in a new order, every one once; the first is the cover.
  Future<ItemGallery?> orderPhotos(String productId, List<String> documentIds) =>
      _gallery('product_photos_order', {'p_product_id': productId, 'p_document_ids': documentIds});

  /// One photo off the item; it stays in Photos.
  Future<ItemGallery?> removePhoto(String productId, String documentId) =>
      _gallery('product_photo_remove', {'p_product_id': productId, 'p_document_id': documentId});

  Future<ItemGallery?> _gallery(String fn, Map<String, Object?> params) async {
    final client = _requireClient();
    try {
      final v = await client.rpc(fn, params: params);
      itemPhotosMissing = false;
      _photoKeysHeard.clear();
      return v is Map ? ItemGallery.fromJson(Map<String, dynamic>.from(v)) : null;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') {
        itemPhotosMissing = true;
        return null;
      }
      rethrow;
    }
  }

  /// Takes a product off the shelves (or puts it back) without touching its
  /// history. Owner/admin only — the server makes that check, not this app.
  Future<void> archiveProduct(String productId, {bool archived = true}) async {
    final client = _requireClient();
    await client.rpc('archive_product', params: {
      'p_product_id': productId,
      'p_archived': archived,
    });
  }

  static String _date(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  SupabaseClient _requireClient() {
    final client = _client;
    if (client == null) {
      throw StateError(
        "Cette version de l'application a été compilée sans serveur. "
        'Reconstruisez-la avec SUPABASE_URL et SUPABASE_PUBLISHABLE_KEY.',
      );
    }
    return client;
  }
}
