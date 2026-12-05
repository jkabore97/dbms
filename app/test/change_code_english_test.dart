// The device code's words in the app's language. On an English phone, Compte › Sécurité ›
// « Change the code » showed its three fields in French (« Code actuel », « Nouveau code »,
// « Nouveau code, encore »: handed to the field without context.tr), and a refused code
// too: « Code actuel incorrect. » (no English at all) and « Choisissez un code moins
// simple. », which the code screen also shows when a new account picks « 1234 » (found
// preparing the basics' tutorial on the code). The fields go through context.tr now, and
// the refusals are said in the app's language where they are made (translate(trCurrent)).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaj_app/core/accounting/accounting_repository.dart';
import 'package:kaj_app/core/admin/admin_repository.dart';
import 'package:kaj_app/core/analytics/analytics_repository.dart';
import 'package:kaj_app/core/auth/auth_repository.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/auth/pin_codec.dart';
import 'package:kaj_app/core/capture/capture_repository.dart';
import 'package:kaj_app/core/console/console_repository.dart';
import 'package:kaj_app/core/credit/credit_repository.dart';
import 'package:kaj_app/core/db/local_db.dart';
import 'package:kaj_app/core/farm/farm_repository.dart';
import 'package:kaj_app/core/invoicing/invoicing_repository.dart';
import 'package:kaj_app/core/l10n/locale_controller.dart';
import 'package:kaj_app/core/l10n/tr.dart';
import 'package:kaj_app/core/nav/app_scope.dart';
import 'package:kaj_app/core/nav/session.dart';
import 'package:kaj_app/core/notify/notifications_repository.dart';
import 'package:kaj_app/core/onboarding/onboarding_repository.dart';
import 'package:kaj_app/core/production/production_repository.dart';
import 'package:kaj_app/core/reports/reports_repository.dart';
import 'package:kaj_app/core/retail/retail_repository.dart';
import 'package:kaj_app/core/retail/staff.dart';
import 'package:kaj_app/core/security/security_repository.dart';
import 'package:kaj_app/core/security/security_settings.dart';
import 'package:kaj_app/core/tontine/tontine_repository.dart';
import 'package:kaj_app/features/account/security_screen.dart';
import 'package:kaj_app/l10n/strings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LocalDb db;
  setUp(() async => db = await LocalDb.open(path: inMemoryDatabasePath));
  tearDown(() => db.close());

  /// A phone whose code is 2580, its session booted.
  Future<SessionController> session(WidgetTester tester) async {
    final s = SessionController(
      db: db,
      auth: AuthRepository(null),
      admin: AdminRepository(null),
      accounting: AccountingRepository(null),
    );
    await tester.runAsync(() async {
      final salt = PinCodec.newSalt();
      await db.saveIdentity(LocalIdentity(
          userId: 'u1', phone: '+22600000000', pinSalt: salt, pinHash: PinCodec.hash('2580', salt)));
      await s.boot();
    });
    return s;
  }

  Widget scoped(SessionController s, Widget child, String lang) => AppScope(
        session: s,
        localeController: LocaleController(db),
        db: db,
        auth: s.auth,
        admin: s.admin,
        reports: ReportsRepository(null),
        accounting: AccountingRepository(null),
        console: ConsoleRepository(null),
        farm: FarmRepository(null),
        invoicing: InvoicingRepository(null),
        retail: RetailRepository(null),
        staff: StaffRepository(null),
        capture: CaptureRepository(null, db: db),
        onboarding: OnboardingRepository(null),
        credit: CreditRepository(null),
        tontine: TontineRepository(null),
        production: ProductionRepository(null),
        notify: NotificationsRepository(null),
        analytics: AnalyticsRepository(null),
        child: MaterialApp(
          locale: Locale(lang),
          localizationsDelegates: Strings.localizationsDelegates,
          supportedLocales: Strings.supportedLocales,
          home: child,
        ),
      );

  /// Compte › Sécurité in [lang] (the app sets trCurrent to it as it builds,
  /// main.dart), its « Changer le code » opened.
  Future<void> openDialog(WidgetTester tester, String lang, String change) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final before = trCurrent;
    trCurrent = lang;
    addTearDown(() => trCurrent = before);
    final s = await session(tester);
    final settings = SecuritySettings(db);
    await tester.runAsync(settings.load);
    await tester.pumpWidget(scoped(s, SecurityScreen(settings: settings, api: SecurityRepository(null)), lang));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text(change));
    await tester.pumpAndSettle();
  }

  Future<void> tryCodes(WidgetTester tester, String current, String next, String button) async {
    await tester.enterText(find.byType(TextField).at(0), current);
    await tester.enterText(find.byType(TextField).at(1), next);
    await tester.enterText(find.byType(TextField).at(2), next);
    await tester.tap(find.text(button));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('in English: the three fields, a wrong code, a code too simple', (tester) async {
    await openDialog(tester, 'en', 'Change the code');
    expect(find.text('Current code'), findsOneWidget);
    expect(find.text('New code'), findsOneWidget);
    expect(find.text('New code, again'), findsOneWidget);
    expect(find.text('Code actuel'), findsNothing);

    await tryCodes(tester, '1111', '7391', 'Change');
    expect(find.text('Wrong current code.'), findsOneWidget);
    expect(find.text('Code actuel incorrect.'), findsNothing);

    await tryCodes(tester, '2580', '1234', 'Change');
    expect(find.text('Choose a code that is harder to guess.'), findsOneWidget);
  });

  testWidgets('in French, as written', (tester) async {
    await openDialog(tester, 'fr', 'Changer le code');
    expect(find.text('Code actuel'), findsOneWidget);
    expect(find.text('Nouveau code'), findsOneWidget);
    expect(find.text('Nouveau code, encore'), findsOneWidget);
    await tryCodes(tester, '1111', '7391', 'Changer');
    expect(find.text('Code actuel incorrect.'), findsOneWidget);
    await tryCodes(tester, '2580', '1111', 'Changer');
    expect(find.text('Choisissez un code moins simple.'), findsOneWidget);
  });

  test('a new account\'s code, refused in the app\'s language (the code screen shows it as said)', () {
    final before = trCurrent;
    addTearDown(() => trCurrent = before);
    trCurrent = 'en';
    expect(PinCodec.validate('1234'), 'Choose a code that is harder to guess.');
    expect(PinCodec.validate('0000'), 'Choose a code that is harder to guess.');
    expect(PinCodec.validate('12'), 'The code must have 4 digits.');
    expect(PinCodec.validate('7391'), isNull);
    trCurrent = 'fr';
    expect(PinCodec.validate('9876'), 'Choisissez un code moins simple.');
    expect(PinCodec.validate('12'), 'Le code doit contenir 4 chiffres.');
  });
}
