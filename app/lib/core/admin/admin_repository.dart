import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../access/plan_terms.dart';
import '../cauris/feature_states.dart';
import '../errors.dart';
import '../net/timeout_client.dart';
import '../rates/currency_rates.dart';
import '../storefront/storefront_repository.dart' show StorefrontStyle;
import 'models.dart';
import 'platform_writes.dart';
import 'spots.dart';
import 'team.dart';

export 'spots.dart';

/// Everything the admin screens do with the server, behind one door.
///
/// Unlike the ledger, none of this is offline-first and none of it is cached.
/// That is deliberate: administering an org means changing who can see a
/// business's books, and the only thing entitled to decide whether a change is
/// allowed is the server, through the policies in 004 and 005. A queued,
/// optimistic membership grant that the server later refuses would be a
/// security hole wearing the costume of a nice UX.
///
/// So every method here talks to Supabase directly, and every one of them is
/// expected to fail when there is no signal. The screens say so.
class AdminRepository {
  AdminRepository(
    this._client, {
    String accountAdminUrl = '',
    http.Client? httpClient,
  })  : _accountUrl = _trimSlash(accountAdminUrl),
        _http = httpClient ?? TimeoutClient.bounded();

  final SupabaseClient? _client;

  /// The account Worker's origin, from `--dart-define=ACCOUNT_ADMIN_URL`. Empty
  /// until the Worker is deployed and the app rebuilt to know its address, in
  /// which case the password-reset and delete-account actions stay hidden — the
  /// same "deployed dormant" posture the camera and the handwriting reader take.
  final String _accountUrl;
  final http.Client _http;

  bool get isConfigured => _client != null;

  /// Whether admin-set passwords and account deletion are available at all —
  /// i.e. whether the account Worker's address was compiled in.
  bool get canManageAccounts => _client != null && _accountUrl.isNotEmpty;

  String? get currentUserId => _client?.auth.currentUser?.id;

  static String _trimSlash(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  // ----------------------------------------------------------------
  // The business itself
  // ----------------------------------------------------------------

  static const _orgColumns =
      'id, name, slug, profile, default_currency, custom_domain';

  /// The shop's logo (080): the r2 key of one of its own photos, or null.
  /// Null too on a database before 080 — the row then offers to add one,
  /// and saving says why it cannot yet.
  Future<String?> orgLogoKey(String orgId) async {
    final client = _client;
    if (client == null) return null;
    try {
      final row = await client
          .from('orgs')
          .select('logo_key')
          .eq('id', orgId)
          .maybeSingle();
      return row?['logo_key'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Hangs one of the business's photographs as its logo, or clears it
  /// with null. Administrators only; the server checks (set_org_logo).
  Future<void> setOrgLogo(String orgId, String? key) async {
    await _requireClient().rpc('set_org_logo', params: {
      'p_org_id': orgId,
      'p_key': key,
    });
  }

  Future<Map<String, dynamic>> fetchOrg(String orgId) async {
    final client = _requireClient();
    try {
      final row = await client
          .from('orgs')
          .select('$_orgColumns, theme')
          .eq('id', orgId)
          .single();
      return Map<String, dynamic>.from(row);
    } on PostgrestException catch (error) {
      // 42703 is "column does not exist": this database has not run 022 yet.
      // The app deploys on a push to main and the migrations are applied by
      // hand afterwards, so being one migration ahead is a normal state, not
      // an exceptional one — and asking for a colour that does not exist yet
      // must not take the whole settings screen down with it.
      if (error.code != '42703') rethrow;
      final row = await client
          .from('orgs')
          .select(_orgColumns)
          .eq('id', orgId)
          .single();
      return Map<String, dynamic>.from(row);
    }
  }

  /// The business's Wave handle (037), or null when unset — or when the column
  /// does not exist yet, since the app can run one migration ahead of the
  /// database, the same reason fetchOrg tolerates a missing `theme`.
  Future<String?> waveMerchant(String orgId) async {
    final client = _requireClient();
    try {
      final row = await client
          .from('orgs')
          .select('wave_merchant')
          .eq('id', orgId)
          .maybeSingle();
      final value = row?['wave_merchant'] as String?;
      return (value != null && value.trim().isNotEmpty) ? value : null;
    } on PostgrestException catch (error) {
      if (error.code == '42703') return null; // database not on 037 yet
      rethrow;
    }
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

  // ----------------------------------------------------------------
  // À la une (054): the paid spots on the welcome page. Platform only, and
  // the server is the one that says so.
  // ----------------------------------------------------------------

  /// Every article currently in a window, with its shop and its spot's end
  /// date if it has one — what the platform chooses from.
  Future<List<FeaturedCandidate>> featuredCandidates() async {
    final rows = await _requireClient().rpc('platform_featured_candidates')
        as List<dynamic>;
    return rows
        .map((r) =>
            FeaturedCandidate.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Puts an article à la une until [until], or takes it down with null.
  Future<void> setProductFeatured(String productId, DateTime? until) async {
    await _requireClient().rpc('set_product_featured', params: {
      'p_product_id': productId,
      'p_until': until?.toUtc().toIso8601String(),
    });
  }

  // ----------------------------------------------------------------
  // Couriers (056): the platform decides who carries.
  // ----------------------------------------------------------------

  Future<List<PlatformCourier>> platformCouriers() async {
    final rows =
        await _requireClient().rpc('platform_couriers') as List<dynamic>;
    return rows
        .map((r) =>
            PlatformCourier.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// What each courier owes the platform for one month (067): the courses
  /// they delivered in it, the fees, the platform's share and what they
  /// kept. Platform only; the server refuses anyone else.
  ///
  /// One row per courier and per money since 140: a courier who carried
  /// for a Paris shop owes its part in euros, never added to francs. A
  /// database before 140 answers 067's rows, in francs CFA.
  Future<List<CourierSettlement>> deliverySettlement(DateTime month) async {
    final params = {
      'p_month': '${month.year.toString().padLeft(4, '0')}-'
          '${month.month.toString().padLeft(2, '0')}-01',
    };
    List<dynamic> rows;
    try {
      rows = await _requireClient()
          .rpc('platform_delivery_settlement_by_currency', params: params) as List<dynamic>;
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      rows = await _requireClient()
          .rpc('platform_delivery_settlement', params: params) as List<dynamic>;
    }
    return rows
        .map((r) =>
            CourierSettlement.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// 'approved', 'suspended' or back to 'pending'. Platform only,
  /// said by the server.
  Future<void> decideCourier(String userId, String status) async {
    await _requireClient().rpc('decide_courier', params: {
      'p_user_id': userId,
      'p_status': status,
    });
  }

  // ----------------------------------------------------------------
  // Exchange rates (039). Direct table ops: RLS lets members read and only
  // admins write, so there is nothing to wrap. Missing table (a database not
  // yet on 039) reads as "no rates", same posture as the Wave column.
  // ----------------------------------------------------------------

  Future<List<CurrencyRate>> currencyRates(String orgId) async {
    final client = _requireClient();
    try {
      final rows = await client
          .from('org_currency_rates')
          .select('currency, rate')
          .eq('org_id', orgId)
          .order('currency', ascending: true);
      return (rows as List)
          .map((r) => CurrencyRate.fromRow(Map<String, dynamic>.from(r as Map)))
          .toList();
    } on PostgrestException catch (error) {
      if (error.code == '42P01') return const []; // database not on 039 yet
      rethrow;
    }
  }

  /// Sets 1 [currency] = [rate] in the business's home currency. Upsert, so
  /// editing a rate is the same call as adding one.
  Future<void> setCurrencyRate(String orgId, String currency, double rate) async {
    final client = _requireClient();
    await client.from('org_currency_rates').upsert({
      'org_id': orgId,
      'currency': currency.toUpperCase(),
      'rate': rate,
      'updated_by': currentUserId,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<void> removeCurrencyRate(String orgId, String currency) async {
    final client = _requireClient();
    await client
        .from('org_currency_rates')
        .delete()
        .eq('org_id', orgId)
        .eq('currency', currency.toUpperCase());
  }

  // ----------------------------------------------------------------
  // Sites and departments
  // ----------------------------------------------------------------

  /// Entities with their departments nested, in one round trip.
  Future<List<Entity>> fetchStructure(String orgId) async {
    final client = _requireClient();
    final rows = await client
        .from('entities')
        .select('id, org_id, name, kind, departments(id, entity_id, name)')
        .eq('org_id', orgId)
        .order('name', ascending: true);
    return (rows as List)
        .map((r) => Entity.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  Future<void> createEntity(String orgId, String name, {String? kind}) async {
    final client = _requireClient();
    await client.from('entities').insert({
      'org_id': orgId,
      'name': name,
      if (kind != null && kind.isNotEmpty) 'kind': kind,
    });
  }

  Future<void> renameEntity(String entityId, String name) async {
    final client = _requireClient();
    await client.from('entities').update({'name': name}).eq('id', entityId);
  }

  Future<void> createDepartment(String entityId, String name) async {
    final client = _requireClient();
    await client
        .from('departments')
        .insert({'entity_id': entityId, 'name': name});
  }

  Future<void> renameDepartment(String departmentId, String name) async {
    final client = _requireClient();
    await client
        .from('departments')
        .update({'name': name}).eq('id', departmentId);
  }

  // ----------------------------------------------------------------
  // People
  // ----------------------------------------------------------------

  /// Every grant in the org, joined to who holds it. The join is only visible
  /// because 004 lets an admin read their org's memberships and the profiles
  /// of people they share an org with.
  Future<List<Member>> fetchMembers(String orgId) async {
    final client = _requireClient();
    // Trainers (038) hold an observer membership so they can read to advise,
    // but they are the platform's people, not the business's — so they are
    // kept out of the roster. The filter degrades gracefully on a database that
    // has not run 038 yet (42703), where there are no trainers to exclude.
    try {
      final rows = await client
          .from('memberships')
          .select(
            'id, user_id, role, scope_kind, scope_id, visibility, '
            'profiles(full_name, phone, first_name, middle_name, last_name, date_of_birth, title)',
          )
          .eq('org_id', orgId)
          .eq('is_trainer', false);
      return _members(rows as List);
    } on PostgrestException catch (error) {
      if (error.code != '42703') rethrow;
      final rows = await client
          .from('memberships')
          .select(
            'id, user_id, role, scope_kind, scope_id, visibility, '
            'profiles(full_name, phone, first_name, middle_name, last_name, date_of_birth, title)',
          )
          .eq('org_id', orgId);
      return _members(rows as List);
    }
  }

  List<Member> _members(List rows) => rows
      .map((r) => Member.fromRow(Map<String, dynamic>.from(r as Map)))
      .toList()
    ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));

  /// Revoking a grant, not deleting a person. Someone who holds two roles
  /// keeps the other one. The server (103) follows the ladder: never the
  /// owner, never a trainer, only someone below the caller — or one's own.
  Future<void> revokeMembership(String membershipId) async {
    await _requireClient()
        .rpc('revoke_membership', params: {'p_membership_id': membershipId});
  }

  /// Changes a member's responsibility. Owner-of-the-org only, and never the
  /// owner's own role — the server (044) enforces both.
  Future<void> setMembershipRole(String membershipId, String role) async {
    final client = _requireClient();
    await client.rpc('set_membership_role', params: {
      'p_membership_id': membershipId,
      'p_role': role,
    });
  }

  /// Edits another member's own information — names, phone, date of birth,
  /// title. Runs through admin_save_member_profile (046), which lets an admin
  /// edit only someone they outrank; the server is the enforcement.
  Future<void> saveMemberProfile(
    String userId, {
    required String firstName,
    required String lastName,
    String? middleName,
    DateTime? dateOfBirth,
    String? title,
    String? phone,
  }) async {
    final client = _requireClient();
    await client.rpc('admin_save_member_profile', params: {
      'p_user_id': userId,
      'p_first_name': firstName,
      'p_last_name': lastName,
      if (middleName != null && middleName.isNotEmpty) 'p_middle_name': middleName,
      if (dateOfBirth != null) 'p_date_of_birth': _dateOnly(dateOfBirth),
      if (title != null && title.isNotEmpty) 'p_title': title,
      if (phone != null && phone.isNotEmpty) 'p_phone': phone,
    });
  }

  static String _dateOnly(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Sets a new password for another user — an admin resetting an employee's.
  /// Goes through the account Worker, the one holder of the service-role key;
  /// the Worker re-checks with the server that the caller may manage this user
  /// before it acts. [canManageAccounts] gates whether this is even offered.
  Future<void> setUserPassword(String userId, String password) async {
    await _accountPost('/v1/users/$userId/password', {'password': password});
  }

  /// Deletes a user's account outright: they are removed from the database and
  /// signed out, and their next sign-in lands on the waiting page. Same Worker,
  /// same server-side re-check (can_delete_user), which refuses an owner, the
  /// caller themselves, and any cross-tenant deletion.
  Future<void> deleteUserAccount(String userId) async {
    await _accountPost('/v1/users/$userId/delete', const {});
  }

  /// « Supprimer mon compte » (113, every account since 130): the
  /// signed-in person deletes their own account. Same Worker; the server
  /// reads whose from the token and refuses in French when it cannot
  /// (128's delete_my_account). An owner sends [confirmedOrgs], the
  /// businesses the confirmation listed ([deletionPlan]) — a list that is
  /// not the server's is refused, so nothing goes that was not shown. The
  /// iPhone app sends Apple's fresh [appleAuthorizationCode] for an Apple
  /// account, to revoke Apple's token; the website (139) the code of
  /// Apple's popup, and [appleClient] says whose it is ('app' or 'web':
  /// AuthRepository.appleCodeClient).
  Future<void> deleteMyAccount({
    List<String>? confirmedOrgs,
    String? appleAuthorizationCode,
    String? appleClient,
  }) async {
    await _accountPost('/v1/me/delete', {
      'confirmed_orgs': ?confirmedOrgs,
      'apple_authorization_code': ?appleAuthorizationCode,
      if (appleAuthorizationCode != null) 'apple_client': ?appleClient,
    });
  }

  /// What deleting the signed-in person's account would do (128's
  /// delete_my_account_preview): the businesses that disappear, the ones
  /// only left, what refuses it. Null on a database before 128 or offline.
  Future<AccountDeletionPlan?> deletionPlan() async {
    final client = _client;
    if (client == null) return null;
    try {
      final v = await client.rpc('delete_my_account_preview');
      if (v is! Map) return null;
      return AccountDeletionPlan.fromJson(Map<String, dynamic>.from(v));
    } catch (_) {
      return null;
    }
  }

  Future<void> _accountPost(String path, Map<String, dynamic> body) async {
    if (_accountUrl.isEmpty) {
      throw StateError(
        "La gestion des comptes n'est pas configurée sur cette installation.",
      );
    }
    final token = _client?.auth.currentSession?.accessToken;
    if (token == null) {
      throw StateError('Connectez-vous d\'abord.');
    }
    final response = await _http.post(
      Uri.parse('$_accountUrl$path'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );
    if (response.statusCode >= 400) {
      String? code;
      String? name;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          if (decoded['code'] is String) code = decoded['code'] as String;
          if (decoded['name'] is String) name = decoded['name'] as String;
        }
      } catch (_) {}
      throw AccountRefused(_accountError(response), code: code, name: name);
    }
  }

  static String _accountError(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } catch (_) {}
    return "L'opération a échoué. Réessayez.";
  }

  // ----------------------------------------------------------------
  // Invitations
  // ----------------------------------------------------------------

  Future<List<Invitation>> fetchInvitations(String orgId) async {
    final client = _requireClient();
    final rows = await client
        .from('pending_invitations')
        .select(
          'id, org_id, code, role, scope_kind, scope_id, phone, email, '
          'expires_at, claimed_at',
        )
        .eq('org_id', orgId)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((r) => Invitation.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Withdraws an unclaimed invitation. A claimed one is the record of how
  /// somebody got in, and 005 will not delete it.
  Future<void> revokeInvitation(String invitationId) async {
    final client = _requireClient();
    await client.from('pending_invitations').delete().eq('id', invitationId);
  }

  // ----------------------------------------------------------------
  // The other side: joining
  // ----------------------------------------------------------------

  /// The business a code belongs to, or null if the code is unknown, spent or
  /// expired. Runs for anyone — this is the one thing 005 grants to `anon`,
  /// and it returns the name and nothing else.
  Future<String?> previewInvitation(String code) async {
    final client = _requireClient();
    final name =
        await client.rpc('invitation_preview', params: {'p_code': code});
    return name as String?;
  }

  /// Turns a code into a membership. Idempotent server-side, so a double tap
  /// or a retry after a dropped connection is harmless.
  ///
  /// Returns the org id that was joined.
  Future<String> claimInvitation(String code) async {
    final client = _requireClient();
    final orgId =
        await client.rpc('claim_invitation', params: {'p_code': code});
    return orgId as String;
  }

  /// The sign-in sweep: claims anything addressed to this person's phone or
  /// email with nothing to type. Returns how many orgs were newly joined.
  ///
  /// Never throws — this runs on a path where a failure must not stop someone
  /// signing in. A missed invitation is picked up on the next launch, or by
  /// typing the code.
  Future<int> claimMyInvitations() async {
    final client = _client;
    if (client == null) return 0;
    try {
      final n = await client.rpc('claim_my_invitations');
      return (n as int?) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  // ----------------------------------------------------------------
  // Running the platform
  // ----------------------------------------------------------------

  /// Whether the signed-in person carries `is_platform_admin` on their profile.
  ///
  /// Asked of the server rather than read from `my_orgs()`: a platform admin
  /// whose bypass lists every business still lists nothing at all when no
  /// business exists yet, and that is exactly the moment the Create Business
  /// screen has to be reachable.
  ///
  /// Never cached — see this class's doc comment — and false on any failure,
  /// including a server that has not run 010 yet, where the column does not
  /// exist. Being wrong here costs a hidden menu entry; `create_org` refuses
  /// on its own authority regardless of what the client believes.
  Future<bool> isPlatformAdmin() async {
    final client = _client;
    final userId = currentUserId;
    platformSections = null;
    if (client == null || userId == null) return false;
    Map<String, dynamic>? row;
    try {
      row = await client
          .from('profiles')
          .select('is_platform_admin, platform_access')
          .eq('id', userId)
          .maybeSingle();
    } catch (_) {
      // A database before 186 has no platform_access: the flag alone.
      try {
        row = await client
            .from('profiles')
            .select('is_platform_admin')
            .eq('id', userId)
            .maybeSingle();
      } catch (_) {
        return false;
      }
    }
    final access = row?['platform_access'];
    platformSections = access is List ? {for (final s in access) s as String} : null;
    return row?['is_platform_admin'] == true;
  }

  /// The console sections the last [isPlatformAdmin] read (186): null for
  /// all of them — an admin of everything, or a database before 186. The
  /// server holds them; this only hides what would be refused.
  Set<String>? platformSections;

  /// Whether Événementiel is open to every business (152's switch,
  /// events_options): false when it cannot be asked, and against a
  /// database before 152. A platform admin has the module regardless.
  Future<bool> eventsPublic() async {
    final client = _client;
    if (client == null) return false;
    try {
      final v = await client.rpc('events_options');
      return v is Map && v['public'] == true;
    } catch (_) {
      return false;
    }
  }

  /// The caller's Événementiels a platform admin let in one by one (167,
  /// my_events_allowed): none when it cannot be asked, or before 167.
  Future<Set<String>> eventsAllowed() async {
    final client = _client;
    if (client == null) return const {};
    try {
      final v = await client.rpc('my_events_allowed');
      return v is List ? {for (final id in v) id.toString()} : const {};
    } catch (_) {
      return const {};
    }
  }

  /// The console's list of the Événementiels let in (167): a platform
  /// admin's. Throws when it cannot be asked: the console says so.
  Future<Set<String>> eventsAllowedOrgs() async {
    final client = _client;
    if (client == null) return const {};
    final v = await client.rpc('events_allowed_orgs');
    return v is List ? {for (final id in v) id.toString()} : const {};
  }

  /// Lets one Événementiel in while the switch is off, or takes it back
  /// (167). The server checks the platform-admin flag and the kind.
  Future<void> setEventsAllowed(String orgId, bool on) async {
    final client = _client;
    if (client == null) throw StateError('Pas de connexion au serveur');
    await client.rpc('set_events_allowed', params: {'p_org': orgId, 'p_on': on});
  }

  /// Creates a business and returns its id.
  ///
  /// `create_org` is SECURITY DEFINER and checks the platform-admin flag
  /// itself, so this call is refused server-side for everyone else however it
  /// is reached. It also makes the caller the new org's owner and seeds a
  /// starter chart of accounts.
  Future<String> createOrg({
    required String name,
    required String slug,
    required String profile,
    required String currency,
  }) async {
    final client = _requireClient();
    final id = await client.rpc('create_org', params: {
      'p_name': name,
      'p_slug': slug,
      'p_profile': profile,
      'p_currency': currency,
    });
    return id as String;
  }

  // ----------------------------------------------------------------
  // The lifecycle of a business (014)
  // ----------------------------------------------------------------

  /// Every business on the platform, archived ones included.
  ///
  /// Refused server-side for anyone who is not a platform admin — `all_orgs()`
  /// raises rather than returning an empty list, so a caller who is not
  /// entitled gets an error and not the false impression of an empty
  /// platform.
  Future<List<PlatformOrg>> allOrgs({bool includeArchived = true}) async {
    final client = _requireClient();
    final rows = await client.rpc('all_orgs', params: {
      'p_include_archived': includeArchived,
    }) as List<dynamic>;

    return rows
        .map((r) => PlatformOrg.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Changes a business. Null leaves a field alone rather than blanking it.
  ///
  /// Allowed for an org's own admins as well as a platform admin — renaming
  /// your own shop is not an escalation, and 004's policy already said so.
  ///
  /// This replaced a direct `orgs` UPDATE that took only a name and a
  /// currency. `slug` and `profile` were left out of that one so they could
  /// not be fat-fingered in a phone settings form, and the org settings screen
  /// still passes neither — but the rule now lives in `update_org()`, which
  /// validates the slug, refuses an unknown profile, and answers a refusal
  /// with a sentence instead of the silent zero-rows an RLS-blocked UPDATE
  /// returns.
  Future<void> updateOrg({
    required String orgId,
    String? name,
    String? slug,
    String? profile,
    String? currency,
  }) async {
    final client = _requireClient();
    await client.rpc('update_org', params: {
      'p_org_id': orgId,
      if (name != null && name.isNotEmpty) 'p_name': name,
      if (slug != null && slug.isNotEmpty) 'p_slug': slug,
      if (profile != null && profile.isNotEmpty) 'p_profile': profile,
      if (currency != null && currency.isNotEmpty) 'p_currency': currency,
    });
  }

  /// The palette this business shows everybody who opens it.
  ///
  /// Its own call rather than another argument on [updateOrg] because the two
  /// are used at different moments: the settings form is filled in once, and
  /// this fires while somebody is trying colours out. Passing null clears it,
  /// which puts the business back on its profile's colour.
  Future<void> setOrgTheme({required String orgId, String? theme}) async {
    final client = _requireClient();
    await client.rpc('set_org_theme', params: {
      'p_org_id': orgId,
      // Sent explicitly rather than omitted: omitting it would take the
      // function's default, which is also null, but only by luck. Clearing a
      // colour is a thing the caller asked for, not an absence.
      'p_theme': (theme == null || theme.isEmpty) ? null : theme,
    });
  }

  /// Puts a business away. Reversible, keeps every entry, and takes it off
  /// every member's home screen at once — which is why it is platform-admin
  /// only even though renaming is not.
  /// Through the journal (105), so « Annuler » restores it.
  Future<void> archiveOrg(String orgId) async {
    final client = _requireClient();
    await platformActOn(client, 'archive', orgId, const {},
        fallback: () => client.rpc('archive_org', params: {'p_org_id': orgId}));
  }

  Future<void> restoreOrg(String orgId) async {
    final client = _requireClient();
    await platformActOn(client, 'restore', orgId, const {},
        fallback: () => client.rpc('restore_org', params: {'p_org_id': orgId}));
  }

  /// Freeze a business, or thaw it (049). Platform admin only — the server
  /// refuses anyone else. A frozen business goes read-only for its members;
  /// its data is untouched, and thawing restores writes exactly.
  /// The first setup is done (091): the home opens from now on.
  Future<void> finishSetup(String orgId) async {
    await _requireClient().rpc('finish_setup', params: {'p_org_id': orgId});
  }

  /// What an association is, and its line (102): written by an admin, for an
  /// association only. [about] null leaves the line alone.
  Future<void> setAssociationKind(String orgId, {required String kind, String? about}) async {
    await _requireClient().rpc('set_association_kind',
        params: {'p_org_id': orgId, 'p_kind': kind, 'p_about': about});
  }

  /// One member of an association (102): a record with a name and a phone,
  /// not an account — no seat, no Pro. The same phone twice is one member.
  Future<void> addAssociationMember(String orgId, {required String name, String? phone}) async {
    await _requireClient().rpc('add_association_member', params: {
      'p_org_id': orgId,
      'p_full_name': name,
      'p_phone': (phone == null || phone.isEmpty) ? null : phone,
    });
  }

  /// Mara's tick for Wave on one business (090); platform admins only.
  Future<void> setOrgWaveAllowed(String orgId, bool allowed) async {
    final client = _requireClient();
    await client.rpc('set_org_wave_allowed',
        params: {'p_org_id': orgId, 'p_allowed': allowed});
  }

  // ----------------------------------------------------------------
  // Vitrines d'exemple (094)
  // ----------------------------------------------------------------

  Future<List<Showcase>> showcases() async {
    final rows =
        await _requireClient().rpc('showcase_list') as List<dynamic>;
    return rows
        .map((r) => Showcase.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// The platform admin becomes its owner, so every business screen opens.
  Future<void> joinShowcase(String orgId) async {
    await _requireClient().rpc('showcase_join', params: {'p_org_id': orgId});
  }

  Future<void> setShowcaseVisible(String orgId, bool visible) async {
    await _requireClient().rpc('set_showcase_visible',
        params: {'p_org_id': orgId, 'p_visible': visible});
  }

  /// Makes the ones that are missing; returns how many.
  Future<int> seedShowcases() async {
    final made = await _requireClient().rpc('showcase_seed');
    return (made as num?)?.toInt() ?? 0;
  }

  Future<void> setOrgSuspended(String orgId, bool suspend) async {
    final client = _requireClient();
    await client.rpc('set_org_suspended',
        params: {'p_org_id': orgId, 'p_suspend': suspend});
  }

  /// Which plan a business is on (065), as the platform set it: the raw plan,
  /// its paid-until date and the platform's note. The *effective* plan — a
  /// lapsed Pro reads free — comes from `my_orgs()` on the org summary; this
  /// is the form's view, which needs the date to show and edit it.
  Future<({String plan, DateTime? until, String? note})> orgPlan(
      String orgId) async {
    // Through org_private_details (103): the note is the platform's alone.
    final raw = await _requireClient()
        .rpc('org_private_details', params: {'p_org_id': orgId});
    final row = raw is Map ? raw : null;
    final until = row?['plan_until'] as String?;
    return (
      plan: (row?['plan'] as String?) ?? 'free',
      until: until == null ? null : DateTime.tryParse(until),
      note: row?['plan_note'] as String?,
    );
  }

  /// Puts a business on a plan (065). Platform admin only — the server
  /// refuses anyone else. [until] is the paid-until date for Pro and is
  /// dropped by the server on Free; [note] is for the platform's own memory
  /// ("Wave 25 000 F le 12/09").
  Future<void> setOrgPlan(
    String orgId, {
    required String plan,
    DateTime? until,
    String? note,
  }) async {
    final client = _requireClient();
    await client.rpc('set_org_plan', params: {
      'p_org_id': orgId,
      'p_plan': plan,
      'p_until': until == null
          ? null
          : '${until.year.toString().padLeft(4, '0')}-'
              '${until.month.toString().padLeft(2, '0')}-'
              '${until.day.toString().padLeft(2, '0')}',
      'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
    });
  }

  /// The line between Kaj and Kaj Pro (066): which tools carry the badge,
  /// the caps, the price and the Wave number. One round trip per session.
  /// No client, no signal, or a database before 066: the seeded defaults.
  /// What each tool costs in cauris, which are open, and the Basic path
  /// (085). Null for a non-member, offline, or before 085.
  Future<FeatureStates?> featureStates(String orgId) async {
    final client = _client;
    if (client == null) return null;
    try {
      final v = await client.rpc('feature_states', params: {'p_org_id': orgId});
      if (v is! Map) return null;
      return FeatureStates.fromJson(Map<String, dynamic>.from(v));
    } catch (_) {
      return null;
    }
  }

  /// Spends cauris on a tool for 30 days (085). Returns until when.
  Future<DateTime?> spendCauris(String orgId, String feature) async {
    final v = await _client!.rpc('spend_cauris',
        params: {'p_org_id': orgId, 'p_feature': feature});
    return v is Map ? DateTime.tryParse('${v['until']}') : null;
  }

  /// A photo slot bought with cauris (100): one more article photographed
  /// on Basic, for good. Refused in French when the wallet is short.
  Future<void> buyPhotoSlot(String orgId) async {
    await _requireClient().rpc('buy_photo_slot', params: {'p_org_id': orgId});
  }

  /// The Équipe screen (100): the seats, the people and their salary, the
  /// invitations out. Null for a non-admin, or on a database before 100.
  Future<TeamOverview?> teamOverview(String orgId) async {
    final client = _client;
    if (client == null) return null;
    try {
      final v = await client.rpc('team_overview', params: {'p_org_id': orgId});
      if (v is! Map) return null;
      return TeamOverview.fromJson(Map<String, dynamic>.from(v));
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return null;
      rethrow;
    }
  }

  /// A member's salary (100): [amount] null clears it; [period] is
  /// 'month', 'week' or 'day'. Free — paying it is the payroll's (Pro).
  Future<void> setMemberSalary(String orgId, String userId,
      {double? amount, String period = 'month'}) async {
    await _requireClient().rpc('set_member_salary', params: {
      'p_org_id': orgId,
      'p_user_id': userId,
      'p_amount': amount,
      'p_period': period,
    });
  }

  /// The platform gives a business cauris (100); with [expiresOn], they
  /// are promotional and must be spent before that day. Through the
  /// journal (105), so « Annuler » takes back what is left.
  Future<void> platformGiveCauris(String orgId, int points,
      {String? note, DateTime? expiresOn}) async {
    final client = _requireClient();
    final words = note != null && note.trim().isNotEmpty ? note.trim() : null;
    await platformActOn(client, 'cauris', orgId, {
      'points': points,
      'note': ?words,
      if (expiresOn != null) 'expires_on': _dateOnly(expiresOn),
    }, fallback: () => client.rpc('platform_give_cauris', params: {
          'p_org_id': orgId,
          'p_points': points,
          'p_note': ?words,
          if (expiresOn != null) 'p_expires_on': _dateOnly(expiresOn),
        }));
  }

  /// The platform opens a Pro tool for a business until [until], that day
  /// included (100). No cauris move. Through the journal (105).
  Future<void> platformGiveUnlock(String orgId, String feature, DateTime until,
      {String? note}) async {
    final client = _requireClient();
    final words = note != null && note.trim().isNotEmpty ? note.trim() : null;
    await platformActOn(client, 'unlock', orgId, {
      'feature': feature,
      'until': _dateOnly(until),
      'note': ?words,
    }, fallback: () => client.rpc('platform_give_unlock', params: {
          'p_org_id': orgId,
          'p_feature': feature,
          'p_until': _dateOnly(until),
          'p_note': ?words,
        }));
  }

  Future<PlanTerms> planTerms() async {
    final client = _client;
    if (client == null) return PlanTerms.defaults;
    try {
      final json = await client.rpc('plan_terms');
      if (json is Map) return PlanTerms.fromJson(Map<String, dynamic>.from(json));
      return PlanTerms.defaults;
    } on PostgrestException catch (error) {
      if (isSchemaOutOfDate(error)) return PlanTerms.defaults;
      rethrow;
    }
  }

  /// An Événementiel's free numbers (182): the tickets a card sells free,
  /// the assistant's free texts a day. Before 182, or offline: 50 and 5.
  Future<EventsPlanNumbers> eventsPlanNumbers() async {
    final client = _client;
    if (client == null) return EventsPlanNumbers.defaults;
    try {
      final json = await client.rpc('events_plan_numbers');
      return json is Map ? EventsPlanNumbers.fromJson(Map<String, dynamic>.from(json)) : EventsPlanNumbers.defaults;
    } on PostgrestException catch (error) {
      if (isSchemaOutOfDate(error)) return EventsPlanNumbers.defaults;
      rethrow;
    }
  }

  /// Marakaj's console, the Événementiel (182): its numbers and its designs.
  Future<EventsConsole> eventsConsole() async {
    final json = await _requireClient().rpc('admin_events_settings');
    return EventsConsole.fromJson(Map<String, dynamic>.from(json as Map));
  }

  Future<EventsConsole> setEventsNumbers({required int freeTickets, required int assistFreeDay}) async {
    final json = await _requireClient().rpc('admin_events_set', params: {
      'p_free_tickets': freeTickets,
      'p_assist_free_day': assistFreeDay,
    });
    return EventsConsole.fromJson(Map<String, dynamic>.from(json as Map));
  }

  Future<EventsConsole> setEventTemplatePremium(String key, bool premium) async {
    final json = await _requireClient().rpc('admin_event_template_premium', params: {'p_key': key, 'p_premium': premium});
    return EventsConsole.fromJson(Map<String, dynamic>.from(json as Map));
  }

  /// "J'ai payé" (066): an admin of the business says the money was sent.
  /// One open request per business; saying it twice updates the first.
  Future<void> requestPro(String orgId, {double? amount, String? note}) async {
    final client = _requireClient();
    await client.rpc('request_pro', params: {
      'p_org_id': orgId,
      'p_amount': amount,
      'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
    });
  }

  /// The platform's open requests, oldest first. Platform admin only; the
  /// server answers nothing to anyone else.
  Future<List<PlanRequest>> planRequestsOpen() async {
    final client = _requireClient();
    final rows = await client.rpc('plan_requests_open') as List<dynamic>;
    return rows
        .map((r) => PlanRequest.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  Future<void> handlePlanRequest(String id) async {
    final client = _requireClient();
    await client.rpc('handle_plan_request', params: {'p_id': id});
  }

  /// One platform setting (061): the Wave number, a price, a cap. Platform
  /// admin only. [value] is sent as JSON — a string stays a string, a number
  /// a number — which is how the settings are read back. Through the
  /// journal (105), where « Annuler » puts it back.
  Future<void> setPlatformSetting(String key, Object? value) async {
    await writePlatformSetting(_requireClient(), key, value);
  }

  /// The vitrine switch and its blurb (052). A database that has not run 052
  /// yet reads as "closed" — the same posture as the Wave column, because the
  /// app runs one migration ahead of the database by design.
  Future<({bool enabled, String? blurb, double? lat, double? lng,
      double? deliveryBase, double? deliveryPerKm})> storefront(
      String orgId) async {
    final client = _requireClient();
    double? num_(Object? v) =>
        v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
    try {
      final row = await client
          .from('orgs')
          .select('storefront_enabled, storefront_blurb, lat, lng, '
              'delivery_base, delivery_per_km')
          .eq('id', orgId)
          .maybeSingle();
      return (
        enabled: row?['storefront_enabled'] == true,
        blurb: row?['storefront_blurb'] as String?,
        lat: num_(row?['lat']),
        lng: num_(row?['lng']),
        deliveryBase: num_(row?['delivery_base']),
        deliveryPerKm: num_(row?['delivery_per_km']),
      );
    } on PostgrestException catch (error) {
      // 052, 053 or 061 not run yet: closed, unplaced, platform rates.
      if (error.code == '42703') {
        return (
          enabled: false,
          blurb: null,
          lat: null,
          lng: null,
          deliveryBase: null,
          deliveryPerKm: null,
        );
      }
      rethrow;
    }
  }

  /// Opens or closes the vitrine and sets its blurb. Admin-only, enforced by
  /// set_storefront(). The blurb is always sent — an empty string clears it —
  /// so the field on screen is exactly what the street reads.
  Future<void> setStorefront(String orgId,
      {required bool enabled, String? blurb}) async {
    final client = _requireClient();
    await client.rpc('set_storefront', params: {
      'p_org_id': orgId,
      'p_enabled': enabled,
      'p_blurb': blurb ?? '',
    });
  }

  /// The Pro dressing of the vitrine as the shop wrote it (068), whatever
  /// its plan today — the form shows what is kept even while lapsed. A
  /// database before 068 has none.
  Future<StorefrontStyle> storefrontStyle(String orgId) async {
    final client = _requireClient();
    try {
      final row = await client
          .from('orgs')
          .select('storefront_style')
          .eq('id', orgId)
          .maybeSingle();
      final raw = row?['storefront_style'];
      return raw is Map
          ? StorefrontStyle.fromJson(Map<String, dynamic>.from(raw))
          : StorefrontStyle.none;
    } on PostgrestException catch (error) {
      if (error.code == '42703') return StorefrontStyle.none;
      rethrow;
    }
  }

  /// Dresses the window (068). Admin-only and Pro-only, both said by the
  /// server: a Free business gets the "Kaj Pro :" refusal the screens turn
  /// into the door to pay.
  Future<void> setStorefrontStyle(String orgId, StorefrontStyle style) async {
    final client = _requireClient();
    await client.rpc('set_storefront_style', params: {
      'p_org_id': orgId,
      // The three Pro keys always said (146): 141 keeps them on Basic.
      'p_style': style.toSaveJson(),
    });
  }

  /// Whether the server keeps a Basic business's Pro choices for its
  /// vitrine (141's storefront_style_keeps_pro): false before 141, with no
  /// server, or when it cannot be asked — the app then never says « Vos
  /// choix sont gardés ». The save itself is read back to be sure.
  Future<bool> storefrontKeepsProChoices() async {
    final client = _client;
    if (client == null) return false;
    try {
      final v = await client.rpc('storefront_style_keeps_pro');
      return v == true;
    } catch (_) {
      return false;
    }
  }

  /// Places the shop on the vitrine map, or lifts it off with both nulls.
  /// Admin-only, both-or-neither and inside the world — all enforced by
  /// set_storefront_location() (053).
  /// The shop's own delivery rates (061): a base and a per-km amount, or
  /// both null to go back to the platform's defaults.
  Future<void> setDeliveryRates(String orgId,
      {double? base, double? perKm}) async {
    final client = _requireClient();
    await client.rpc('set_delivery_rates', params: {
      'p_org_id': orgId,
      'p_base': base,
      'p_per_km': perKm,
    });
  }

  /// The spot price list (071); the defaults on a database before 071.
  Future<SpotTerms> spotTerms() async {
    final client = _client;
    if (client == null) return const SpotTerms();
    try {
      final v = await client.rpc('spot_terms');
      if (v is! Map) return const SpotTerms();
      return SpotTerms.fromJson(Map<String, dynamic>.from(v));
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return const SpotTerms();
      rethrow;
    }
  }

  /// Asks for a spot: [productId] for an article in À la une, null for the
  /// whole shop at the top of the directory. Admin only (071).
  Future<String> requestPromotion(String orgId,
      {String? productId, required int days}) async {
    final v = await _requireClient().rpc('request_promotion', params: {
      'p_org_id': orgId,
      'p_product_id': productId,
      'p_days': days,
    });
    return '$v';
  }

  /// The places around the business for a spot of [kind] ('article' or
  /// 'shop') this week (144): null on a database before 144, or when it
  /// cannot be read — the sheet then says what it said before.
  Future<SpotArea?> spotArea(String orgId, String kind) async {
    final client = _client;
    if (client == null) return null;
    try {
      final v = await client.rpc('spot_area_status', params: {'p_org_id': orgId, 'p_kind': kind});
      if (v is! Map) return null;
      return SpotArea.fromJson(Map<String, dynamic>.from(v));
    } catch (_) {
      return null;
    }
  }

  /// What may be done with a spot now and the items it may change to
  /// (144). The business's admins' and the platform's.
  Future<PromotionOptions> promotionOptions(String promotionId) async {
    final v = await _requireClient()
        .rpc('promotion_options', params: {'p_promotion_id': promotionId});
    return PromotionOptions.fromJson(Map<String, dynamic>.from(v as Map));
  }

  /// Withdraws a spot asked and not paid (144).
  Future<void> cancelPromotion(String promotionId) async {
    await _requireClient().rpc('cancel_promotion', params: {'p_promotion_id': promotionId});
  }

  /// Puts another article or service in the spot, once (144).
  Future<void> changePromotionProduct(String promotionId, String productId) async {
    await _requireClient().rpc('change_promotion_product',
        params: {'p_promotion_id': promotionId, 'p_product_id': productId});
  }

  /// Ends a running spot now, with no refund (144).
  Future<void> stopPromotion(String promotionId) async {
    await _requireClient().rpc('stop_promotion', params: {'p_promotion_id': promotionId});
  }

  /// The platform's change of a spot's item (144), journaled.
  Future<void> platformChangePromotionProduct(String promotionId, String productId) async {
    await _requireClient().rpc('platform_change_promotion_product',
        params: {'p_promotion_id': promotionId, 'p_product_id': productId});
  }

  /// The platform stops any spot (144), journaled.
  Future<void> platformStopPromotion(String promotionId) async {
    await _requireClient().rpc('platform_stop_promotion', params: {'p_promotion_id': promotionId});
  }

  /// "J'ai payé" for a spot.
  Future<void> claimPromotionPaid(String promotionId, {String? note}) async {
    await _requireClient().rpc('claim_promotion_paid', params: {
      'p_promotion_id': promotionId,
      'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
    });
  }

  /// The shop's spots, newest first, with what each earned; empty on a
  /// database before 071.
  Future<List<Promotion>> myPromotions(String orgId) async {
    final client = _client;
    if (client == null) return const [];
    try {
      final rows = await client
          .rpc('my_promotions', params: {'p_org_id': orgId}) as List<dynamic>;
      return rows
          .map((r) => Promotion.fromRow(Map<String, dynamic>.from(r as Map)))
          .toList();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return const [];
      rethrow;
    }
  }

  /// The console's queue: spots waiting on the platform, then running ones.
  Future<List<PlatformPromotion>> platformPromotions() async {
    final client = _client;
    if (client == null) return const [];
    try {
      final rows = await client.rpc('platform_promotions') as List<dynamic>;
      return rows
          .map((r) =>
              PlatformPromotion.fromRow(Map<String, dynamic>.from(r as Map)))
          .toList();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return const [];
      rethrow;
    }
  }

  /// The console's day (072); null for anyone but the platform, or on a
  /// database before 072.
  Future<PlatformToday?> platformToday() async {
    final client = _client;
    if (client == null) return null;
    try {
      final v = await client.rpc('platform_today');
      if (v is! Map) return null;
      return PlatformToday.fromJson(Map<String, dynamic>.from(v));
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return null;
      rethrow;
    }
  }

  /// Writes to the admins of one business, or of every live one with a null
  /// [orgId], through their bell. Returns how many people it reached.
  ///
  /// [audience] (115, 187): 'admins' (the owners and admins, 072's), 'team'
  /// (every member) or 'everyone' (every account, shoppers included, in
  /// their own bell — pushed to each phone and browser).
  Future<int> sendPlatformMessage(String? orgId, String message, {String audience = 'admins'}) async {
    final v = audience == 'admins'
        ? await _requireClient().rpc('send_platform_message', params: {
            'p_org_id': orgId,
            'p_message': message.trim(),
          })
        : await _requireClient().rpc('platform_message_send', params: {
            'p_org_id': orgId,
            'p_message': message.trim(),
            'p_audience': audience,
          });
    return v is num ? v.toInt() : int.tryParse('$v') ?? 0;
  }

  /// How far each audience goes (187): accounts per audience, and how many
  /// of everyone have a phone or browser that takes pushes. Null before 187.
  Future<Map<String, int>?> messageReach() async {
    try {
      final v = await _requireClient().rpc('platform_message_reach');
      if (v is! Map) return null;
      return {for (final e in v.entries) '${e.key}': (e.value as num?)?.toInt() ?? 0};
    } catch (_) {
      return null;
    }
  }

  /// The platform's yes or no on a spot.
  Future<void> decidePromotion(String promotionId, {required bool approve}) async {
    await _requireClient().rpc('decide_promotion', params: {
      'p_promotion_id': promotionId,
      'p_approve': approve,
    });
  }

  /// What the vitrine has and lacks (070), for its own members; null on a
  /// database before 070 or for a non-member.
  Future<VitrineChecklist?> vitrineChecklist(String orgId) async {
    final client = _client;
    if (client == null) return null;
    try {
      final v = await client
          .rpc('vitrine_checklist', params: {'p_org_id': orgId});
      if (v is! Map) return null;
      return VitrineChecklist.fromJson(Map<String, dynamic>.from(v));
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return null;
      rethrow;
    }
  }

  /// The phone and address a shopper reads on the vitrine (and the invoice
  /// header carries): nulls with no server.
  Future<({String? phone, String? address})> orgContact(String orgId) async {
    final client = _client;
    if (client == null) return (phone: null, address: null);
    final row = await client
        .from('orgs')
        .select('phone, address')
        .eq('id', orgId)
        .maybeSingle();
    return (
      phone: row?['phone'] as String?,
      address: row?['address'] as String?,
    );
  }

  /// Sets those two lines and nothing else on the header (set_org_billing,
  /// 020: what is not sent is kept). An empty string clears a line.
  Future<void> setOrgContact(String orgId,
      {required String phone, required String address}) async {
    await _requireClient().rpc('set_org_billing', params: {
      'p_org_id': orgId,
      'p_phone': phone,
      'p_address': address,
    });
  }

  /// The path's steps (089) opened since an admin last looked (096):
  /// 'invoices', 'production', 'credits'. Empty on a database before 096,
  /// offline, or for a member who is not an admin.
  Future<List<String>> unseenUnlocks(String orgId) async {
    final client = _client;
    if (client == null) return const [];
    try {
      final rows = await client
          .rpc('unseen_unlocks', params: {'p_org_id': orgId});
      if (rows is! List) return const [];
      return [for (final r in rows) r is Map ? '${r.values.first}' : '$r'];
    } catch (_) {
      return const [];
    }
  }

  /// The celebration was shown: not again.
  Future<void> markUnlocksSeen(String orgId) async {
    final client = _client;
    if (client == null) return;
    try {
      await client.rpc('mark_unlocks_seen', params: {'p_org_id': orgId});
    } catch (_) {}
  }

  /// The kilometres the delivery base covers (081): null is the platform's
  /// (0 to start, the plain per-km price). Read alone, like the reach.
  Future<double?> deliveryIncludedKm(String orgId) async {
    final client = _client;
    if (client == null) return null;
    try {
      final row = await client
          .from('orgs')
          .select('delivery_included_km')
          .eq('id', orgId)
          .maybeSingle();
      final v = row?['delivery_included_km'];
      return v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
    } catch (_) {
      return null;
    }
  }

  /// 0 for « prix au km » from the door; 1 to 50 for a minimum covering
  /// that many kilometres; null for the platform's. Admins (081).
  Future<void> setDeliveryIncludedKm(String orgId, double? km) async {
    await _requireClient().rpc('set_delivery_included_km', params: {
      'p_org_id': orgId,
      'p_km': km,
    });
  }

  /// How far the shop delivers, in km (069); null means the platform's
  /// default. Read on its own so a database before 069 costs only this
  /// field, never the rest of the vitrine settings.
  Future<double?> deliveryReach(String orgId) async {
    try {
      final row = await _requireClient()
          .from('orgs')
          .select('delivery_max_km')
          .eq('id', orgId)
          .maybeSingle();
      final v = row?['delivery_max_km'];
      return v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
    } on PostgrestException catch (error) {
      if (error.code == '42703') return null;
      rethrow;
    }
  }

  /// Sets how far the shop delivers (1–200 km), or null for the platform's
  /// default. Admin-only, enforced by set_delivery_reach() (069).
  Future<void> setDeliveryReach(String orgId, double? km) async {
    await _requireClient().rpc('set_delivery_reach', params: {
      'p_org_id': orgId,
      'p_km': km,
    });
  }

  Future<void> setStorefrontLocation(String orgId,
      {double? lat, double? lng}) async {
    final client = _requireClient();
    await client.rpc('set_storefront_location', params: {
      'p_org_id': orgId,
      'p_lat': lat,
      'p_lng': lng,
    });
  }

  /// Destroys a business and everything in it. Permanent.
  ///
  /// [confirmName] must equal the business's own name; the server checks it
  /// rather than trusting the dialog, and refuses unless the business has
  /// already been archived. [force] is the second, deliberate act required
  /// when the books are not empty — without it the server refuses and says
  /// how many entries would be destroyed.
  Future<void> deleteOrg({
    required String orgId,
    required String confirmName,
    bool force = false,
  }) async {
    final client = _requireClient();
    await client.rpc('delete_org', params: {
      'p_org_id': orgId,
      'p_confirm_name': confirmName,
      'p_force': force,
    });
  }

  // ----------------------------------------------------------------
  // The owner's dial (031): who sees what, who edits what
  // ----------------------------------------------------------------

  /// The rules as stored: `{tier: {feature: access}}`. Absent entries mean
  /// the preserving default ('edit', reports 'view').
  Future<Map<String, Map<String, String>>> featureRules(String orgId) async {
    final client = _requireClient();
    final rows = await client
        .from('org_feature_rules')
        .select('tier, feature, access')
        .eq('org_id', orgId);
    final out = <String, Map<String, String>>{};
    for (final r in rows as List) {
      final row = Map<String, dynamic>.from(r as Map);
      out.putIfAbsent(row['tier'] as String, () => {})[
          row['feature'] as String] = row['access'] as String;
    }
    return out;
  }

  /// The dial as it applies to one tier — what a non-admin member's own screens
  /// read on open. Empty when there is no client (a build with no server):
  /// the "business that never touched the dial" answer. Unreachable, it
  /// throws — an employee's phone then keeps the dial it last heard
  /// (SessionController), not the defaults, which would show every tool the
  /// owner hid. The dangerous actions are refused at the database
  /// regardless; this decides which menu entries are drawn.
  Future<Map<String, String>> featureRulesForTier(
      String orgId, String tier) async {
    final client = _client;
    if (client == null) return const {};
    // A failure is said, not answered as an untouched dial: the session
    // then keeps the dial it last heard rather than opening every tool the
    // owner hid (and the invite flow keeps its defaults).
    final rows = await client
        .from('org_feature_rules')
        .select('feature, access')
        .eq('org_id', orgId)
        .eq('tier', tier);
    return {
      for (final r in rows as List)
        (r as Map)['feature'] as String: r['access'] as String,
    };
  }

  /// Writes the whole dial in one save. Explicit rows for every feature and
  /// tier, so what the owner saw on screen is exactly what is stored.
  Future<void> saveFeatureRules(
    String orgId,
    Map<String, Map<String, String>> rules,
  ) async {
    final client = _requireClient();
    await client.from('org_feature_rules').upsert([
      for (final tier in rules.entries)
        for (final feature in tier.value.entries)
          {
            'org_id': orgId,
            'tier': tier.key,
            'feature': feature.key,
            'access': feature.value,
            'updated_by': currentUserId,
          },
    ]);
  }

  SupabaseClient _requireClient() {
    final client = _client;
    if (client == null) {
      throw StateError(
        "Cette version de l'application a été compilée sans serveur. Reconstruisez-la avec SUPABASE_URL et SUPABASE_PUBLISHABLE_KEY.",
      );
    }
    return client;
  }
}

/// A business as the platform sees it, rather than as one of its members
/// does: with its size, and with whether it has been put away.
class PlatformOrg {
  const PlatformOrg({
    required this.id,
    required this.name,
    required this.slug,
    required this.profile,
    this.currency = 'XOF',
    this.archivedAt,
    this.memberCount = 0,
    this.entryCount = 0,
    this.createdAt,
  });

  final String id;
  final String name;
  final String slug;
  final String profile;
  final String currency;

  /// Null for a live business. Set means archived: still complete, still
  /// restorable, and off every member's home screen.
  final DateTime? archivedAt;

  final int memberCount;
  final int entryCount;
  final DateTime? createdAt;

  bool get isArchived => archivedAt != null;

  /// Whether deleting it would destroy anybody's history. Drives whether the
  /// delete dialog asks once or twice; the server makes the same test and is
  /// the one that decides.
  bool get hasBooks => entryCount > 0;

  factory PlatformOrg.fromRow(Map<String, dynamic> row) {
    DateTime? when(Object? v) =>
        v == null ? null : DateTime.tryParse('$v')?.toLocal();

    return PlatformOrg(
      id: row['org_id'] as String,
      name: row['name'] as String,
      slug: (row['slug'] as String?) ?? '',
      profile: (row['profile'] as String?) ?? 'generic',
      currency: (row['currency'] as String?) ?? 'XOF',
      archivedAt: when(row['archived_at']),
      memberCount: (row['member_count'] as num?)?.toInt() ?? 0,
      entryCount: (row['entry_count'] as num?)?.toInt() ?? 0,
      createdAt: when(row['created_at']),
    );
  }
}

/// One article the platform may put à la une (054): what it is, whose it is,
/// and until when it is on the welcome page, if it is.
class FeaturedCandidate {
  const FeaturedCandidate({
    required this.productId,
    required this.name,
    required this.price,
    required this.shopName,
    required this.shopSlug,
    this.currency = 'XOF',
    this.featuredUntil,
  });

  final String productId;
  final String name;
  final double price;
  final String shopName;
  final String shopSlug;
  final String currency;
  final DateTime? featuredUntil;

  /// On the welcome page right now: a date, and one still ahead.
  bool get live =>
      featuredUntil != null && featuredUntil!.isAfter(DateTime.now());

  factory FeaturedCandidate.fromRow(Map<String, dynamic> row) {
    final raw = row['sale_price'];
    final until = row['featured_until'] as String?;
    return FeaturedCandidate(
      productId: row['product_id'] as String,
      name: row['name'] as String,
      price: raw == null
          ? 0.0
          : (raw is num ? raw.toDouble() : double.tryParse('$raw') ?? 0.0),
      shopName: (row['shop_name'] as String?) ?? '',
      shopSlug: (row['shop_slug'] as String?) ?? '',
      currency: (row['currency'] as String?) ?? 'XOF',
      featuredUntil: until == null ? null : DateTime.tryParse(until)?.toLocal(),
    );
  }
}

/// One courier as the platform sees them (056).
/// One courier's month, for the settlement (067).
class CourierSettlement {
  const CourierSettlement({
    required this.courierId,
    required this.name,
    required this.courses,
    required this.fees,
    required this.share,
    required this.net,
    this.phone,
    this.currency = 'XOF',
  });

  final String courierId;
  final String name;
  final String? phone;
  final int courses;
  final double fees;

  /// The money of these courses (140); francs CFA before 140.
  final String currency;

  /// What this courier owes the platform for the month.
  final double share;
  final double net;

  factory CourierSettlement.fromRow(Map<String, dynamic> row) {
    double num_(Object? v) =>
        v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);
    return CourierSettlement(
      courierId: row['courier_id'] as String,
      name: (row['name'] as String?) ?? 'Sans nom',
      phone: row['phone'] as String?,
      courses: num_(row['courses']).toInt(),
      fees: num_(row['fees']),
      share: num_(row['share']),
      net: num_(row['net']),
      currency: (row['currency'] as String?) ?? 'XOF',
    );
  }
}

class PlatformCourier {
  const PlatformCourier({
    required this.userId,
    required this.name,
    required this.status,
    required this.createdAt,
    this.phone,
  });

  final String userId;
  final String name;
  final String? phone;
  final String status;
  final DateTime createdAt;

  factory PlatformCourier.fromRow(Map<String, dynamic> row) => PlatformCourier(
        userId: row['user_id'] as String,
        name: (row['name'] as String?) ?? 'Sans nom',
        phone: row['phone'] as String?,
        status: (row['status'] as String?) ?? 'pending',
        createdAt: DateTime.tryParse('${row['created_at']}')?.toLocal() ??
            DateTime.now(),
      );
}

/// What a vitrine has and lacks (070) — read by the settings, whose
/// « Vos articles » rubrique says done or to do with its counts.
class VitrineChecklist {
  const VitrineChecklist({
    this.published = 0,
    this.unpublished = 0,
    this.withPhoto = 0,
    this.minItems = 1,
    this.open = true,
  });

  factory VitrineChecklist.fromJson(Map<String, dynamic> j) {
    int n(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    return VitrineChecklist(
      open: j['open'] != false,
      published: n(j['published']),
      unpublished: n(j['unpublished']),
      withPhoto: n(j['with_photo']),
      minItems: j['min_items'] == null ? 1 : n(j['min_items']),
    );
  }

  /// Items on sale before the public sees the vitrine (092).
  final int minItems;

  /// « Ouvrir la vitrine » is on (052's storefront_enabled).
  final bool open;

  /// What the street sees (092's storefront_open): open, and enough on
  /// sale. Its own people see it before then (140's banner says so).
  bool get visible => open && published >= minItems;

  final int published;
  final int unpublished;
  final int withPhoto;

  /// Three photographed articles is "photos done": enough for the card and
  /// the shelf to look like a shop.
  bool get photosDone => withPhoto >= 3 || (published > 0 && withPhoto >= published);
}


/// A vitrine d'exemple (094), as the console lists it.
class Showcase {
  const Showcase({
    required this.orgId,
    required this.name,
    required this.slug,
    this.blurb,
    this.items = 0,
    this.photos = 0,
    this.visible = true,
    this.managing = false,
  });

  final String orgId;
  final String name;
  final String slug;
  final String? blurb;

  /// Articles on sale, and how many of them carry a photo.
  final int items;
  final int photos;

  /// On the street.
  final bool visible;

  /// The caller is already one of its owners.
  final bool managing;

  factory Showcase.fromRow(Map<String, dynamic> r) => Showcase(
        orgId: r['org_id'] as String,
        name: r['name'] as String,
        slug: r['slug'] as String,
        blurb: r['blurb'] as String?,
        items: (r['items'] as num?)?.toInt() ?? 0,
        photos: (r['photos'] as num?)?.toInt() ?? 0,
        visible: r['visible'] == true,
        managing: r['managing'] == true,
      );
}

/// The account Worker said no (130): its French sentence, and the code
/// and business the app says it with in the reader's language
/// (not_stopped, reauth, payout, business_order, own_order…).
class AccountRefused extends StateError {
  AccountRefused(super.message, {this.code, this.name});

  final String? code;
  final String? name;
}

/// What « Supprimer mon compte » would do (128): read before the person
/// confirms, so the confirmation names every business that disappears.
class AccountDeletionPlan {
  const AccountDeletionPlan({
    this.blocked,
    this.blockedCode,
    this.blockedShop,
    this.businesses = const [],
    this.leaves = const [],
    this.courier = false,
    this.appleStore = 0,
  });

  /// Why it cannot be done now, in the server's French; null when it can.
  final String? blocked;

  /// The refusal's code (platform, own_order, delivering, business_order,
  /// payout, event_tickets — 192) and the business it names, for the
  /// reader's language.
  final String? blockedCode;
  final String? blockedShop;

  /// The businesses the person alone owns: they disappear with the account.
  final List<DoomedBusiness> businesses;

  /// The businesses the person only leaves (another owner keeps them, or
  /// the person is a member).
  final List<String> leaves;
  final bool courier;

  /// App Store subscriptions still renewing on those businesses: Mara
  /// cannot cancel them, the owner must.
  final int appleStore;

  List<String> get businessIds => [for (final b in businesses) b.id];

  factory AccountDeletionPlan.fromJson(Map<String, dynamic> json) {
    final b = json['businesses'];
    final l = json['leaves'];
    return AccountDeletionPlan(
      blocked: json['blocked'] as String?,
      blockedCode: json['blocked_code'] as String?,
      blockedShop: json['blocked_shop'] as String?,
      businesses: [
        if (b is List)
          for (final x in b)
            if (x is Map) DoomedBusiness.fromJson(Map<String, dynamic>.from(x)),
      ],
      leaves: [
        if (l is List)
          for (final x in l)
            if (x is Map) '${x['name'] ?? ''}',
      ],
      courier: json['courier'] == true,
      appleStore: json['apple_store'] is num ? (json['apple_store'] as num).toInt() : 0,
    );
  }
}

class DoomedBusiness {
  const DoomedBusiness({
    required this.id,
    required this.name,
    this.profile = 'retail',
    this.members = 0,
    this.orders = 0,
    this.storePlatforms = const [],
    this.stripe = false,
  });

  final String id;
  final String name;
  final String profile;

  /// The other people in it, who become plain shoppers.
  final int members;

  /// Its open orders, cancelled with a word to each customer.
  final int orders;

  /// 'apple' / 'google' for each store subscription still running.
  final List<String> storePlatforms;

  /// A card subscription (Stripe), stopped with it.
  final bool stripe;

  factory DoomedBusiness.fromJson(Map<String, dynamic> json) {
    final store = json['store'];
    return DoomedBusiness(
      id: '${json['id']}',
      name: '${json['name'] ?? ''}',
      profile: '${json['profile'] ?? 'retail'}',
      members: json['members'] is num ? (json['members'] as num).toInt() : 0,
      orders: json['orders'] is num ? (json['orders'] as num).toInt() : 0,
      storePlatforms: [
        if (store is List)
          for (final s in store)
            if (s is Map) '${s['platform'] ?? ''}',
      ],
      stripe: json['stripe'] == true,
    );
  }
}


/// An Événementiel's free numbers (182).
class EventsPlanNumbers {
  const EventsPlanNumbers({required this.freeTickets, required this.assistFreeDay});

  static const defaults = EventsPlanNumbers(freeTickets: 50, assistFreeDay: 5);

  final int freeTickets;
  final int assistFreeDay;

  factory EventsPlanNumbers.fromJson(Map<String, dynamic> j) => EventsPlanNumbers(
        freeTickets: (j['free_tickets'] as num?)?.toInt() ?? 50,
        assistFreeDay: (j['assist_free_day'] as num?)?.toInt() ?? 5,
      );
}

/// One design in the console's list (182).
class EventsConsoleTemplate {
  const EventsConsoleTemplate({required this.key, required this.name, required this.family, required this.premium});

  final String key;
  final String name;
  final String family;
  final bool premium;
}

/// Marakaj's console, the Événementiel (182).
class EventsConsole {
  const EventsConsole({required this.numbers, required this.ticketsOn, required this.templates});

  final EventsPlanNumbers numbers;

  /// The platform's ticket switch (161): the free allowance applies once it is on.
  final bool ticketsOn;
  final List<EventsConsoleTemplate> templates;

  factory EventsConsole.fromJson(Map<String, dynamic> j) => EventsConsole(
        numbers: EventsPlanNumbers.fromJson(j),
        ticketsOn: j['tickets_on'] == true,
        templates: [
          for (final t in (j['templates'] as List? ?? const []))
            if (t is Map)
              EventsConsoleTemplate(
                key: '${t['key']}',
                name: '${t['name'] ?? t['key']}',
                family: '${t['family'] ?? ''}',
                premium: t['premium'] == true,
              ),
        ],
      );
}
