-- ============================================================
-- test_batch192.sql — 192: a card that sold tickets can be deleted,
-- once nothing is owed.
--
-- The claims:
--   1. before 192's trigger, the bug: a card with one sold ticket is not
--      deleted (161's restrict link, 23503);
--   2. a cancelled card with a paid ticket not refunded: refused, said why;
--      the card and its sales untouched;
--   3. refunded: the card goes, with its types, sales, lines and tickets;
--      the books untouched;
--   4. an event that took place, its tickets paid and honoured: its card
--      goes; an event still to come with a paid ticket: refused;
--   5. a card that never sold anything goes, as before; a sold ticket type
--      alone is still refused (161's protection kept);
--   6. someone who is not the business's admin deletes nothing, and the
--      trigger touches nothing for them; the function is closed to anon;
--   7. a payment a buyer gave (a transaction number) that the organiser
--      has neither validated nor refused keeps the card, whatever the
--      event's date — pending, or expired after its hold (172 still
--      validates it « paid late »); said why, the request kept; answered,
--      the card goes; a free request's number holds nothing;
--   8. an event under way — started an hour ago, not cancelled — with a
--      paid ticket not scanned: refused (163's two days); over for three
--      days: its card goes;
--   9. a cancelled card whose only validated request is free (0 F): goes;
--  10. the account: an owner whose business has such a card is refused by
--      delete_my_account_plan, so by delete_my_account_stops before the
--      account Worker stops any subscription ('event_tickets', the
--      business named); refunded, the plan, the stops and the deletion
--      agree; the plan keeps its security, search path and grants; the
--      rule (event_delete_refusal) is closed to anon and authenticated.
-- Claims 7 to 10 each build their own cards: each stands alone.
-- Installed twice, the same. Wrapped in one transaction rolled back.
-- ============================================================
\set ON_ERROR_STOP on

do $$ begin
    if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
    if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
end $$;
grant usage on schema public to anon, authenticated;
grant usage on schema auth to anon, authenticated;

begin;
update platform_settings set value = 'true' where key = 'events_public';

insert into auth.users (id, phone, email, raw_user_meta_data, created_at) values
    ('19219219-0000-0000-0000-000000000001', '22619210001', 'awa192@example.com', '{"full_name": "Awa Organisatrice"}', now()),
    ('19219219-0000-0000-0000-000000000002', '22619210002', 'bob192@example.com', '{"full_name": "Bob Acheteur"}', now()),
    ('19219219-0000-0000-0000-000000000003', '22619210003', 'zoe192@example.com', '{"full_name": "Zoé Ailleurs"}', now()),
    ('19219219-0000-0000-0000-000000000004', '22619210004', 'dina192@example.com', '{"full_name": "Dina Organisatrice"}', now());
insert into profiles (id, full_name) values
    ('19219219-0000-0000-0000-000000000001', 'Awa'), ('19219219-0000-0000-0000-000000000002', 'Bob'),
    ('19219219-0000-0000-0000-000000000003', 'Zoé'), ('19219219-0000-0000-0000-000000000004', 'Dina')
on conflict (id) do update set full_name = excluded.full_name;
insert into orgs (id, name, slug, profile, default_currency, plan, events_allowed) values
    ('19219219-1111-0000-0000-000000000001', 'Awa Fêtes 192', 'awa-fetes-192', 'events', 'XOF', 'pro', true),
    ('19219219-1111-0000-0000-000000000002', 'Dina Fêtes 192', 'dina-fetes-192', 'events', 'XOF', 'pro', true);
insert into memberships (user_id, org_id, role, scope_kind, scope_id, visibility) values
    ('19219219-0000-0000-0000-000000000001', '19219219-1111-0000-0000-000000000001', 'owner', 'org', '19219219-1111-0000-0000-000000000001', 'full'),
    ('19219219-0000-0000-0000-000000000004', '19219219-1111-0000-0000-000000000002', 'owner', 'org', '19219219-1111-0000-0000-000000000002', 'full');

-- Claims 7 to 10's cards, one request each (n from 11): its type, its
-- line, and its ticket once paid; the business's owner made it.
create function pg_temp.t192_card(p_n int, p_org uuid, p_starts timestamptz, p_cancelled boolean,
                                  p_status text, p_total numeric, p_txn text,
                                  p_hold timestamptz default now() + interval '1 day')
returns uuid
language plpgsql
as $$
declare
    v_event uuid := ('19219219-2222-0000-0000-0000000000' || p_n)::uuid;
    v_type  uuid := ('19219219-3333-0000-0000-0000000000' || p_n)::uuid;
    v_req   uuid := ('19219219-4444-0000-0000-0000000000' || p_n)::uuid;
begin
    insert into events (id, org_id, created_by, kind, card, slug, preview_token, edit_token, title, starts_at, place, content, tz, published, cancelled_at)
    values (v_event, p_org, (select m.user_id from memberships m where m.org_id = p_org and m.role = 'owner' limit 1),
            'gala', 'gala', 'carte-192-' || p_n, 'aaaaaaaaaaaaaaaaaaa192' || p_n, 'bbbbbbbbbbbbbbbbbbb192' || p_n, 'Carte 192 ' || p_n,
            p_starts, 'Ouaga', '{}', 'Africa/Ouagadougou', true, case when p_cancelled then now() end);
    insert into event_ticket_types (id, event_id, name, price) values (v_type, v_event, 'Entrée', p_total);
    insert into event_ticket_requests (id, event_id, ref, buyer_name, buyer_whatsapp, buyer_user_id, status, total, hold_until, txn_ref)
    values (v_req, v_event, 'MK-192' || p_n, 'Bob', '+22619210002', '19219219-0000-0000-0000-000000000002',
            p_status, p_total, p_hold, p_txn);
    insert into event_ticket_lines (request_id, type_id, qty, unit_price) values (v_req, v_type, 1, p_total);
    if p_status = 'paid' then
        insert into event_tickets (request_id, event_id, type_id, holder) values (v_req, v_event, v_type, 'Bob');
    end if;
    return v_event;
end;
$$;

-- Five cards: 1 cancelled with a paid ticket; 2 past, paid and honoured;
-- 3 to come with a paid ticket; 4 never sold; 5 to come, its ticket only
-- held (pending).
insert into events (id, org_id, created_by, kind, card, slug, preview_token, edit_token, title, starts_at, place, content, tz, published, cancelled_at)
select ('19219219-2222-0000-0000-00000000000' || n)::uuid, '19219219-1111-0000-0000-000000000001', '19219219-0000-0000-0000-000000000001',
       'gala', 'gala', 'carte-192-' || n, 'aaaaaaaaaaaaaaaaaaaa192' || n, 'bbbbbbbbbbbbbbbbbbbb192' || n, 'Carte 192 ' || n,
       case n when 2 then now() - interval '10 days' else now() + interval '10 days' end, 'Ouaga', '{}', 'Africa/Ouagadougou', true,
       case n when 1 then now() else null end
  from generate_series(1, 5) n;
insert into event_ticket_types (id, event_id, name, price)
select ('19219219-3333-0000-0000-00000000000' || n)::uuid, ('19219219-2222-0000-0000-00000000000' || n)::uuid, 'Entrée', 5000
  from generate_series(1, 5) n;
insert into event_ticket_requests (id, event_id, ref, buyer_name, buyer_whatsapp, buyer_user_id, status, total, hold_until)
select ('19219219-4444-0000-0000-00000000000' || n)::uuid, ('19219219-2222-0000-0000-00000000000' || n)::uuid,
       'MK-1920' || n, 'Bob', '+22619210002', '19219219-0000-0000-0000-000000000002',
       case n when 5 then 'pending' else 'paid' end, 5000, now() + interval '1 day'
  from generate_series(1, 5) n where n <> 4;
insert into event_ticket_lines (request_id, type_id, qty, unit_price)
select ('19219219-4444-0000-0000-00000000000' || n)::uuid, ('19219219-3333-0000-0000-00000000000' || n)::uuid, 1, 5000
  from generate_series(1, 5) n where n <> 4;
insert into event_tickets (request_id, event_id, type_id, holder)
select ('19219219-4444-0000-0000-00000000000' || n)::uuid, ('19219219-2222-0000-0000-00000000000' || n)::uuid,
       ('19219219-3333-0000-0000-00000000000' || n)::uuid, 'Bob'
  from generate_series(1, 5) n where n <> 4;

-- 1. the bug, before 192's trigger: one sold ticket keeps the card
do $$
declare v_state text;
begin
    drop trigger if exists events_delete_sales on events;
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000002';
        raise exception 'the bug did not show';
    exception when foreign_key_violation then
        get stacked diagnostics v_state = returned_sqlstate;
    end;
    assert v_state = '23503', 'the refusal: ' || coalesce(v_state, '');
    raise notice 'PASS: before 192, a card with a sold ticket is refused (23503, as on the phone)';
end $$;

create temp table t192 (k text primary key, v text);
grant all on t192 to anon, authenticated;
-- The account's plan as it stands before 192 redefines it (claim 10).
insert into t192 select 'plan', row(p.prosecdef, p.provolatile, p.proconfig, p.proacl)::text
  from pg_proc p where p.oid = 'delete_my_account_plan(uuid)'::regprocedure;

\i database/migrations/192_event_delete_with_sales.sql
\i database/migrations/192_event_delete_with_sales.sql

-- 2. cancelled, a paid ticket not refunded: refused, said why
do $$
declare v_err text;
begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000001', true);
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000001';
    exception when others then v_err := sqlerrm;
    end;
    reset role;
    assert v_err like 'Des billets payés ne sont pas remboursés%', 'the refusal, said: ' || coalesce(v_err, 'none');
    assert exists (select 1 from events where id = '19219219-2222-0000-0000-000000000001'), 'the card stays';
    assert exists (select 1 from event_ticket_requests where id = '19219219-4444-0000-0000-000000000001'), 'its sale stays';
    assert exists (select 1 from event_tickets where request_id = '19219219-4444-0000-0000-000000000001'), 'its ticket stays';
    raise notice 'PASS: cancelled with a paid ticket not refunded: refused, « touchez Rembourser », nothing touched';
end $$;

-- 3. refunded: the card goes, its types, sales, lines and tickets with it; the books untouched
insert into t192 select 'entries', count(*)::text from journal_entries;
update event_ticket_requests set status = 'refunded' where id = '19219219-4444-0000-0000-000000000001';
do $$
declare n int;
begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000001', true);
    delete from events where id = '19219219-2222-0000-0000-000000000001';
    get diagnostics n = row_count;
    reset role;
    assert n = 1, 'deleted: ' || n;
    assert not exists (select 1 from events where id = '19219219-2222-0000-0000-000000000001'), 'the card is gone';
    assert not exists (select 1 from event_ticket_types where event_id = '19219219-2222-0000-0000-000000000001'), 'its types too';
    assert not exists (select 1 from event_ticket_requests where event_id = '19219219-2222-0000-0000-000000000001'), 'its sales too';
    assert not exists (select 1 from event_ticket_lines where request_id = '19219219-4444-0000-0000-000000000001'), 'their lines too';
    assert not exists (select 1 from event_tickets where event_id = '19219219-2222-0000-0000-000000000001'), 'their tickets too';
    assert (select count(*)::text from journal_entries) = (select v from t192 where k = 'entries'), 'the books untouched';
    raise notice 'PASS: refunded: the card goes with its types, sales, lines and tickets; the books untouched';
end $$;

-- 4. a past event, paid and honoured: goes; to come with a paid ticket: refused
do $$
declare v_err text;
begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000001', true);
    delete from events where id = '19219219-2222-0000-0000-000000000002';
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000003';
    exception when others then v_err := sqlerrm;
    end;
    reset role;
    assert not exists (select 1 from events where id = '19219219-2222-0000-0000-000000000002'), 'the past card is gone';
    assert v_err like 'Des billets payés ne sont pas remboursés%', 'to come, paid: refused: ' || coalesce(v_err, 'none');
    assert exists (select 1 from event_ticket_requests where event_id = '19219219-2222-0000-0000-000000000003'), 'its sale stays';
    raise notice 'PASS: a past event''s card goes; one still to come with a paid ticket is refused';
end $$;

-- 5. never sold: goes as before; only held (pending): goes; a sold type alone: still refused
do $$
declare v_state text;
begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000001', true);
    delete from events where id = '19219219-2222-0000-0000-000000000004';
    delete from events where id = '19219219-2222-0000-0000-000000000005';
    reset role;
    assert not exists (select 1 from events where id in ('19219219-2222-0000-0000-000000000004', '19219219-2222-0000-0000-000000000005')),
        'the unsold card and the held one are gone';
    begin
        delete from event_ticket_types where id = '19219219-3333-0000-0000-000000000003';
        raise exception 'a sold type went alone';
    exception when foreign_key_violation then
        get stacked diagnostics v_state = returned_sqlstate;
    end;
    assert v_state = '23503', 'a sold type alone: ' || coalesce(v_state, '');
    raise notice 'PASS: a card never sold or only held goes; a sold ticket type alone is still refused';
end $$;

-- 6. not the business's admin: nothing deleted, nothing touched; closed to anon
do $$
declare n int;
begin
    update event_ticket_requests set status = 'refunded' where event_id = '19219219-2222-0000-0000-000000000003';
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000003', true);
    delete from events where id = '19219219-2222-0000-0000-000000000003';
    get diagnostics n = row_count;
    reset role;
    assert n = 0, 'a stranger deleted ' || n;
    assert exists (select 1 from events where id = '19219219-2222-0000-0000-000000000003'), 'the card stays';
    assert exists (select 1 from event_ticket_requests where event_id = '19219219-2222-0000-0000-000000000003'),
        'its sales stay: the trigger ran for nothing of theirs';
    assert not has_function_privilege('anon', 'events_delete_sales()', 'execute'), 'closed to anon';
    raise notice 'PASS: not the admin: nothing deleted, nothing touched; the trigger closed to anon';
end $$;

-- 7. a payment a buyer gave, answered by nobody: refused whatever the date
do $$
declare v_cancelled text; v_past text; v_free text; v_answered text;
begin
    -- cancelled, pending with a transaction number; over for ten days,
    -- expired after its hold with one; cancelled, a free request with one
    perform pg_temp.t192_card(11, '19219219-1111-0000-0000-000000000001', now() + interval '10 days', true, 'pending', 5000, 'OM-TXN-19211');
    perform pg_temp.t192_card(12, '19219219-1111-0000-0000-000000000001', now() - interval '10 days', false, 'expired', 5000, 'OM-TXN-19212',
                              now() - interval '11 days');
    perform pg_temp.t192_card(13, '19219219-1111-0000-0000-000000000001', now() + interval '10 days', true, 'pending', 0, 'OM-TXN-19213');
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000001', true);
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000011';
    exception when others then v_cancelled := sqlerrm;
    end;
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000012';
    exception when others then v_past := sqlerrm;
    end;
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000013';
    exception when others then v_free := sqlerrm;
    end;
    reset role;
    assert v_cancelled = 'Des acheteurs ont indiqué un paiement que vous n''avez ni validé ni refusé : dans « Demandes de billets », touchez « Payé » ou « Refuser » pour chaque demande, puis supprimez la carte.',
        'cancelled, a payment given and not answered: ' || coalesce(v_cancelled, 'deleted');
    assert v_past = v_cancelled, 'over for ten days, expired with a payment given: ' || coalesce(v_past, 'deleted');
    assert exists (select 1 from event_ticket_requests where id = '19219219-4444-0000-0000-000000000011' and txn_ref = 'OM-TXN-19211')
       and exists (select 1 from event_ticket_requests where id = '19219219-4444-0000-0000-000000000012' and txn_ref = 'OM-TXN-19212'),
        'the buyers'' payments are kept';
    assert v_free is null and not exists (select 1 from events where id = '19219219-2222-0000-0000-000000000013'),
        'a free request''s number holds nothing: ' || coalesce(v_free, 'the card stays');
    -- answered (refused by the organiser): the card goes
    update event_ticket_requests set status = 'refused' where id = '19219219-4444-0000-0000-000000000011';
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000001', true);
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000011';
    exception when others then v_answered := sqlerrm;
    end;
    reset role;
    assert v_answered is null and not exists (select 1 from events where id = '19219219-2222-0000-0000-000000000011'),
        'answered, the card goes: ' || coalesce(v_answered, 'the card stays');
    raise notice 'PASS: a payment given and not answered keeps the card, cancelled or past, pending or expired; answered, it goes; free, nothing held';
end $$;

-- 8. an event under way (started an hour ago) with a paid ticket: refused
do $$
declare v_now text; v_over text;
begin
    perform pg_temp.t192_card(14, '19219219-1111-0000-0000-000000000001', now() - interval '1 hour', false, 'paid', 5000, null);
    perform pg_temp.t192_card(15, '19219219-1111-0000-0000-000000000001', now() - interval '3 days', false, 'paid', 5000, null);
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000001', true);
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000014';
    exception when others then v_now := sqlerrm;
    end;
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000015';
    exception when others then v_over := sqlerrm;
    end;
    reset role;
    assert v_now like 'Des billets payés ne sont pas remboursés%', 'started an hour ago, a paid ticket not scanned: ' || coalesce(v_now, 'deleted');
    assert exists (select 1 from event_tickets where event_id = '19219219-2222-0000-0000-000000000014' and status = 'valid'),
        'its valid ticket kept';
    assert v_over is null and not exists (select 1 from events where id = '19219219-2222-0000-0000-000000000015'),
        'over for three days: the card goes: ' || coalesce(v_over, 'the card stays');
    raise notice 'PASS: an event under way keeps its card while a paid ticket is owed; over for three days, it goes';
end $$;

-- 9. cancelled, its only validated request free: the card goes
do $$
declare v_err text;
begin
    perform pg_temp.t192_card(16, '19219219-1111-0000-0000-000000000001', now() + interval '10 days', true, 'paid', 0, null);
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '19219219-0000-0000-0000-000000000001', true);
    begin
        delete from events where id = '19219219-2222-0000-0000-000000000016';
    exception when others then v_err := sqlerrm;
    end;
    reset role;
    assert v_err is null, 'a free ticket owes nothing, refused: ' || coalesce(v_err, '');
    assert not exists (select 1 from events where id = '19219219-2222-0000-0000-000000000016')
       and not exists (select 1 from event_tickets where event_id = '19219219-2222-0000-0000-000000000016'),
        'the card and its free ticket are gone';
    raise notice 'PASS: a cancelled card whose only validated request is free goes';
end $$;

-- 10. the account: refused before the Worker stops anything; refunded, all agree
do $$
declare v_plan jsonb; v_stops jsonb; v_state text; v_err text; v_detail text; v_hint text;
begin
    perform pg_temp.t192_card(17, '19219219-1111-0000-0000-000000000002', now() + interval '5 days', false, 'paid', 5000, null);
    v_plan := delete_my_account_plan('19219219-0000-0000-0000-000000000004');
    assert v_plan ->> 'blocked_code' = 'event_tickets' and v_plan ->> 'blocked_shop' = 'Dina Fêtes 192'
       and v_plan ->> 'blocked' = 'Une carte de « Dina Fêtes 192 » a des billets payés non remboursés ou un paiement indiqué sans réponse : dans ses « Demandes de billets », touchez « Rembourser », « Payé » ou « Refuser » pour chaque demande, puis supprimez votre compte.',
        'the plan: ' || v_plan::text;
    -- the Worker's first step (stops) refuses, by its code and the business
    begin
        v_stops := delete_my_account_stops('19219219-0000-0000-0000-000000000004', array['19219219-1111-0000-0000-000000000002']::uuid[]);
    exception when others then
        get stacked diagnostics v_state = returned_sqlstate, v_err = message_text,
                                v_detail = pg_exception_detail, v_hint = pg_exception_hint;
    end;
    assert v_state = 'P0001' and v_err = v_plan ->> 'blocked' and v_detail = 'event_tickets' and v_hint = 'Dina Fêtes 192',
        'the stops: ' || coalesce(v_state, 'passed') || ' / ' || coalesce(v_detail, '') || ' / ' || coalesce(v_hint, '');
    -- refunded: the plan, the stops and the deletion agree
    update event_ticket_requests set status = 'refunded' where id = '19219219-4444-0000-0000-000000000017';
    v_plan := delete_my_account_plan('19219219-0000-0000-0000-000000000004');
    assert v_plan ->> 'blocked' is null, 'refunded, the plan: ' || v_plan::text;
    v_stops := delete_my_account_stops('19219219-0000-0000-0000-000000000004', array['19219219-1111-0000-0000-000000000002']::uuid[]);
    assert v_stops -> 'orgs' = '["19219219-1111-0000-0000-000000000002"]'::jsonb, 'refunded, the stops: ' || v_stops::text;
    perform delete_my_account('19219219-0000-0000-0000-000000000004', array['19219219-1111-0000-0000-000000000002']::uuid[], '{}'::jsonb);
    assert not exists (select 1 from orgs where id = '19219219-1111-0000-0000-000000000002')
       and not exists (select 1 from events where id = '19219219-2222-0000-0000-000000000017'),
        'the business and its card went with the account';
    -- the plan as it was (security definer, stable, its search path, its grants); the rule closed
    assert (select row(p.prosecdef, p.provolatile, p.proconfig, p.proacl)::text from pg_proc p
             where p.oid = 'delete_my_account_plan(uuid)'::regprocedure) = (select v from t192 where k = 'plan'),
        'delete_my_account_plan: its security, search path or grants changed';
    assert not has_function_privilege('anon', 'delete_my_account_plan(uuid)', 'execute'), 'the plan closed to anon';
    assert not has_function_privilege('anon', 'event_delete_refusal(events)', 'execute')
       and not has_function_privilege('authenticated', 'event_delete_refusal(events)', 'execute')
       and not has_function_privilege('public', 'event_delete_refusal(events)', 'execute'),
        'the rule closed to every role';
    raise notice 'PASS: the account is refused by its plan before the Worker stops anything (event_tickets, the business named); refunded, plan, stops and deletion agree; the plan''s grants unchanged';
end $$;

rollback;
