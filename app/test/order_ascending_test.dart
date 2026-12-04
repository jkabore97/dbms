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
///
/// Every `.order(` in lib/ is postgrest's (no other class of the app has an
/// `order` method): the scan reads each call to its closing parenthesis —
/// over several lines, past nested calls and quotes — whatever names the
/// column (a single- or double-quoted name, a variable), and asks for
/// `ascending:` among its arguments.
List<String> bareOrders(String text) {
  final bare = <String>[];
  for (final m in RegExp(r'\.order\s*\(').allMatches(text)) {
    final lineStart = text.lastIndexOf('\n', m.start) + 1;
    // A comment that names the call (« see .order('x') ») is not one.
    if (text.substring(lineStart, m.start).contains('//')) continue;
    final args = _arguments(text, m.end);
    if (!RegExp(r'\bascending\s*:').hasMatch(args)) {
      final line = '\n'.allMatches(text.substring(0, m.start)).length + 1;
      bare.add('$line  .order(${args.replaceAll(RegExp(r'\s+'), ' ').trim()})');
    }
  }
  return bare;
}

/// A call's arguments: the text from just after its `(` to the `)` that
/// closes it, skipping what is inside quotes (a parenthesis in a string),
/// nested parentheses and comments.
String _arguments(String text, int from) {
  var depth = 0;
  var i = from;
  while (i < text.length) {
    final c = text[i];
    if (text.startsWith('//', i)) {
      final end = text.indexOf('\n', i);
      i = end < 0 ? text.length : end;
      continue;
    }
    if (text.startsWith('/*', i)) {
      final end = text.indexOf('*/', i + 2);
      i = end < 0 ? text.length : end + 2;
      continue;
    }
    if (c == "'" || c == '"') {
      final raw = i > 0 && text[i - 1] == 'r';
      final close = text.startsWith(c * 3, i) ? c * 3 : c;
      i += close.length;
      while (i < text.length && !text.startsWith(close, i)) {
        if (!raw && text[i] == r'\') i++;
        i++;
      }
      i += close.length;
      continue;
    }
    if (c == '(') depth++;
    if (c == ')') {
      if (depth == 0) return text.substring(from, i);
      depth--;
    }
    i++;
  }
  return text.substring(from);
}

void main() {
  test('every .order( in the app says which way it sorts', () {
    final bare = <String>[];
    var calls = 0;
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      calls += RegExp(r'\.order\s*\(').allMatches(text).length;
      bare.addAll([for (final b in bareOrders(text)) '${f.path}:$b']);
    }
    expect(calls, greaterThan(20), reason: 'the scan reads the app\'s calls');
    expect(bare, isEmpty,
        reason: 'postgrest-dart sorts descending by default: say ascending: true '
            '(or false) — ${bare.join('\n')}');
  });

  test('the scan: any column, any line, a direction said or not', () {
    const code = '''
      q.order('a');
      q.order("b");
      q.order(col);
      q.order(col, nullsFirst: true);
      q.order(
        'd',
      );
      q.order(pick(x), referencedTable: 'y');
      q.order('e', ascending: true);
      q.order("f", ascending: false);
      q.order(col, ascending: false).limit(5);
      q.order(
        'g',
        ascending: true,
      );
      q.order('h(i)', ascending: true).order('j');
      q.order(pick(')'), ascending: true);
      /// The lists say .order('k') with their direction.
      q.order('l', /* ) */ ascending: true);
    ''';
    expect(bareOrders(code), [
      "1  .order('a')",
      '2  .order("b")',
      '3  .order(col)',
      '4  .order(col, nullsFirst: true)',
      "5  .order('d',)",
      "8  .order(pick(x), referencedTable: 'y')",
      "16  .order('j')",
    ]);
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
