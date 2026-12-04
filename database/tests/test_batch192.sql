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
--      trigger touches nothing for them; the function is closed to anon.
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
    ('19219219-0000-0000-0000-000000000003', '22619210003', 'zoe192@example.com', '{"full_name": "Zoé Ailleurs"}', now());
insert into profiles (id, full_name) values
    ('19219219-0000-0000-0000-000000000001', 'Awa'), ('19219219-0000-0000-0000-000000000002', 'Bob'),
    ('19219219-0000-0000-0000-000000000003', 'Zoé')
on conflict (id) do update set full_name = excluded.full_name;
insert into orgs (id, name, slug, profile, default_currency, plan, events_allowed) values
    ('19219219-1111-0000-0000-000000000001', 'Awa Fêtes 192', 'awa-fetes-192', 'events', 'XOF', 'pro', true);
insert into memberships (user_id, org_id, role, scope_kind, scope_id, visibility) values
    ('19219219-0000-0000-0000-000000000001', '19219219-1111-0000-0000-000000000001', 'owner', 'org', '19219219-1111-0000-0000-000000000001', 'full');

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

\i database/migrations/192_event_delete_with_sales.sql
\i database/migrations/192_event_delete_with_sales.sql

create temp table t192 (k text primary key, v text);
grant all on t192 to anon, authenticated;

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

rollback;
