import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaj_app/core/admin/admin_repository.dart';
import 'package:kaj_app/core/events/events_repository.dart';
import 'package:kaj_app/core/events/tickets_repository.dart';
import 'package:kaj_app/core/reports/reports_repository.dart';
import 'package:kaj_app/core/retail/retail_repository.dart';
import 'package:kaj_app/core/retail/staff.dart';
import 'package:kaj_app/core/tontine/tontine_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// postgrest-dart sorts DESCENDING unless told otherwise
/// (`order(column, {bool ascending = false})`), where SQL and every other
/// client sort ascending. Eleven lists were written `.order('name')` and came
/// out from Z to A: the members a giving statement is for, the shelf's
/// articles, the staff, the sites, the currencies, a tontine's list (newest
/// first), an event's tickets and the card designs (the gallery opened on its
/// last design, not on Côme). The codebase writes `ascending: false` where it
/// wants the newest first, and never `ascending: true`: each was meant A→Z.
///
/// Now every `.order(` says its direction, and the lists ask for `.asc`.
void main() {
  test('every .order( in the app says which way it sorts', () {
    final bare = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      // A call, from `.order(` to its closing parenthesis.
      for (final m in RegExp(r"\.order\(\s*'[^']*'[^)]*\)").allMatches(text)) {
        if (!m.group(0)!.contains('ascending:')) {
          final line = '\n'.allMatches(text.substring(0, m.start)).length + 1;
          bare.add('${f.path}:$line  ${m.group(0)}');
        }
      }
    }
    expect(bare, isEmpty,
        reason: 'postgrest-dart sorts descending by default: say ascending: true '
            '(or false) — ${bare.join('\n')}');
  });

  group('the lists ask for A→Z', () {
    final asked = <Uri>[];
    late SupabaseClient client;

    setUp(() {
      asked.clear();
      client = SupabaseClient(
        'https://db.example',
        'anon',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          asked.add(request.url);
          // A single row where one is asked (events' settings), a list otherwise.
          final single = (request.headers['Accept'] ?? '').contains('vnd.pgrst.object');
          return http.Response(single ? jsonEncode({'tickets_on': false}) : '[]', 200,
              request: request, headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
    });
    tearDown(() => client.dispose());

    /// The `order` of the request to [table].
    String order(String table) => asked
        .lastWhere((u) => u.pathSegments.last == table)
        .queryParameters['order']!;

    test('the members a giving statement is for, and the members\' list', () async {
      final reports = ReportsRepository(client);
      await reports.members('o1');
      expect(order('church_members'), 'full_name.asc.nullslast');
    });

    test('the shelf\'s articles and the currencies at the till', () async {
      final retail = RetailRepository(client);
      await retail.products('o1');
      expect(order('products'), 'name.asc.nullslast');
      await retail.currencyRates('o1');
      expect(order('org_currency_rates'), 'currency.asc.nullslast');
    });

    test('the staff, the sites, the currencies in the settings', () async {
      await StaffRepository(client).employees('o1');
      expect(order('employees'), 'full_name.asc.nullslast');
      final admin = AdminRepository(client);
      await admin.fetchStructure('o1');
      expect(order('entities'), 'name.asc.nullslast');
      await admin.currencyRates('o1');
      expect(order('org_currency_rates'), 'currency.asc.nullslast');
    });

    test('the tontines, oldest first', () async {
      await TontineRepository(client).list('o1');
      expect(order('tontines'), 'created_at.asc.nullslast');
    });

    test('the card designs from Côme on; an event\'s tickets in their order', () async {
      await EventsRepository(client).templates();
      expect(order('event_templates'), 'sort.asc.nullslast');
      final tickets = TicketsRepository(client);
      await tickets.settings('e1');
      expect(order('event_ticket_types'), 'sort.asc.nullslast,created_at.asc.nullslast');
      await tickets.activeTypes('e1');
      expect(order('event_ticket_types'), 'sort.asc.nullslast');
    });
  });
}
