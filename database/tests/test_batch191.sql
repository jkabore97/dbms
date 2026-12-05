-- 191 — « Clôturer la caisse » counts every cash movement of the day.
--
-- A shop's day: cash sales and a cash return (146's), a sale paid by mobile
-- money; an expense paid in cash, a cash income that is not a sale, cash
-- banked, an expense paid by mobile money, an expense entered by mistake and
-- corrected, yesterday's cash expense. The closing expects the change, the
-- cash sales less the returns, and the other cash movements of the day — the
-- mobile money, the correction and yesterday left out; the till's own sales
-- and returns counted once. Kept on the closing and returned. Then an expense
-- entered yesterday whose correction reaches the server today: left out of
-- both days (a reversal is dated when it is synced, not the day it undoes),
-- and a till sale's own entry corrected in the books stays out too.
-- Everything in one transaction, rolled back: run twice the same.

\set ON_ERROR_STOP on

do $$ begin
    if not exists (select 1 from pg_roles where rolname = 'anon') then
        create role anon nologin;
    end if;
    if not exists (select 1 from pg_roles where rolname = 'authenticated') then
        create role authenticated nologin;
    end if;
end $$;
grant usage on schema public to anon, authenticated;
grant usage on schema auth to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
\i database/migrations/191_till_cash_movements.sql
\i database/migrations/191_till_cash_movements.sql

begin;

insert into auth.users (id, phone, email, raw_user_meta_data, created_at) values
    ('19119119-0000-0000-0000-000000000001', '+22619100001', 'shop191@example.com',
     '{"full_name": "Gérance Échoppe Sabla"}', now() - interval '1 year');
update profiles p set phone = u.phone from auth.users u where u.id = p.id and p.phone is null;
insert into orgs (id, name, slug, profile, default_currency, plan) values
    ('19100000-0000-0000-0000-000000000001', 'Échoppe Sabla', 'echoppe-sabla-191', 'retail', 'XOF', 'free');
insert into memberships (org_id, user_id, role, scope_kind, scope_id, visibility) values
    ('19100000-0000-0000-0000-000000000001', '19119119-0000-0000-0000-000000000001', 'owner', 'org',
     '19100000-0000-0000-0000-000000000001', 'full');
insert into products (id, org_id, name, sale_price, quantity) values
    ('191aaaaa-0000-0000-0000-000000000001', '19100000-0000-0000-0000-000000000001', 'Pain', 1000, 100);

create function pg_temp.as191()
returns void language sql as $$
    select set_config('request.jwt.claim.sub', '19119119-0000-0000-0000-000000000001', true),
           set_config('request.jwt.claims', json_build_object('sub', '19119119-0000-0000-0000-000000000001',
                      'role', 'authenticated')::text, true);
$$;

-- A value as the owner, under their role: its text, or « ERR: … ».
create function pg_temp.val191(p_sql text)
returns text language plpgsql as $$
declare v text;
begin
    perform pg_temp.as191();
    execute 'set local role authenticated';
    execute p_sql into v;
    execute 'reset role';
    return v;
exception when others then
    execute 'reset role';
    return 'ERR: ' || sqlerrm;
end;
$$;

\echo ''
\echo '--- TEST 1: the day''s other cash movements in the expected ---'
do $$
declare
    v_org   uuid := '19100000-0000-0000-0000-000000000001';
    v_me    uuid := '19119119-0000-0000-0000-000000000001';
    v_line  jsonb := jsonb_build_array(jsonb_build_object('product_id', '191aaaaa-0000-0000-0000-000000000001',
                                                          'quantity', 1, 'unit_price', 1000));
    v_day   date := (now() at time zone 'UTC')::date;
    v_sale  text;
    v_wrong text;
    r       jsonb;
begin
    -- The till: 3 000 F of cash sales, one of them returned; 2 000 F by mobile money.
    perform pg_temp.val191(format('select record_sale(%L, %L::jsonb, ''cash'')::text', v_org,
                                  jsonb_build_array(jsonb_build_object('product_id', '191aaaaa-0000-0000-0000-000000000001',
                                                                       'quantity', 2, 'unit_price', 1000))));
    v_sale := pg_temp.val191(format('select record_sale(%L, %L::jsonb, ''cash'')::text', v_org, v_line));
    if pg_temp.val191(format('select record_return(%L)::text', v_sale)) like 'ERR:%' then
        raise exception 'FAIL: the return was refused';
    end if;
    perform pg_temp.val191(format('select record_sale(%L, %L::jsonb, ''mobile_money'')::text', v_org,
                                  jsonb_build_array(jsonb_build_object('product_id', '191aaaaa-0000-0000-0000-000000000001',
                                                                       'quantity', 2, 'unit_price', 1000))));
    -- The rest of the day in the books: 1 500 F of transport paid in cash,
    -- 500 F of cash that is not a sale, 2 000 F banked, 700 F paid by mobile
    -- money, 800 F entered by mistake and corrected.
    perform pg_temp.val191(format('select record_entry(p_org_id => %L, p_amount => 1500, p_direction => ''out'', '
                                  'p_label => ''Transport'', p_recorded_by => %L, p_method => ''cash'')::text', v_org, v_me));
    perform pg_temp.val191(format('select record_entry(p_org_id => %L, p_amount => 500, p_direction => ''in'', '
                                  'p_label => ''Sacs vides vendus'', p_recorded_by => %L, p_method => ''cash'')::text', v_org, v_me));
    perform pg_temp.val191(format('select record_transfer(p_org_id => %L, p_amount => 2000, p_from_method => ''cash'', '
                                  'p_to_method => ''bank'', p_recorded_by => %L)::text', v_org, v_me));
    perform pg_temp.val191(format('select record_entry(p_org_id => %L, p_amount => 700, p_direction => ''out'', '
                                  'p_label => ''Crédit téléphone'', p_recorded_by => %L, p_method => ''mobile_money'')::text', v_org, v_me));
    v_wrong := pg_temp.val191(format('select record_entry(p_org_id => %L, p_amount => 800, p_direction => ''out'', '
                                     'p_label => ''Erreur de saisie'', p_recorded_by => %L, p_method => ''cash'')::text', v_org, v_me));
    perform reverse_entry(v_wrong::uuid, v_me, 'Saisie en double');
    -- Yesterday's 300 F of cash: another day.
    perform pg_temp.val191(format('select record_entry(p_org_id => %L, p_amount => 300, p_direction => ''out'', '
                                  'p_label => ''Eau'', p_recorded_by => %L, p_method => ''cash'', '
                                  'p_occurred_at => now() - interval ''1 day'')::text', v_org, v_me));

    -- 5 000 + (2 000 + 1 000) − 1 000 + (−1 500 + 500 − 2 000) = 4 000.
    r := pg_temp.val191(format('select close_till(%L, %L, 0, 4000, 5000)::text', v_org, v_day))::jsonb;
    if (r ->> 'cash_sales')::numeric <> 3000 or (r ->> 'cash_returns')::numeric <> 1000
       or (r ->> 'cash_other')::numeric <> -3000 or (r ->> 'expected')::numeric <> 4000
       or (r ->> 'counted')::numeric <> 4000 or (r ->> 'gap')::numeric <> 0
       or (r ->> 'opening_float')::numeric <> 5000 then
        raise exception 'FAIL: the closing reads %', r;
    end if;
    if (select cash_other from till_closings where id = (r ->> 'id')::uuid) <> -3000 then
        raise exception 'FAIL: the other movements are not kept on the closing';
    end if;
    -- Yesterday's closing: its own 300 F only (none of today's).
    r := pg_temp.val191(format('select close_till(%L, %L, 0, 0)::text', v_org, v_day - 1))::jsonb;
    if (r ->> 'cash_other')::numeric <> -300 or (r ->> 'expected')::numeric <> -300
       or (r ->> 'cash_sales')::numeric <> 0 then
        raise exception 'FAIL: yesterday''s closing reads %', r;
    end if;
    raise notice 'PASS: expenses, income and transfers in cash counted; mobile money, a correction and another day left out; the till''s sales once';
end $$;

\echo ''
\echo '--- TEST 2: a correction that reaches the server the next day ---'
do $$
declare
    v_org   uuid := '19100000-0000-0000-0000-000000000001';
    v_me    uuid := '19119119-0000-0000-0000-000000000001';
    v_day   date := (now() at time zone 'UTC')::date;
    v_late  text;
    v_entry uuid;
    r       jsonb;
begin
    -- Yesterday, 600 F of cash entered by mistake; its « Annuler » reaches
    -- the server today — reverse_entry dates the reversal now().
    v_late := pg_temp.val191(format('select record_entry(p_org_id => %L, p_amount => 600, p_direction => ''out'', '
                                    'p_label => ''Saisie de la veille'', p_recorded_by => %L, p_method => ''cash'', '
                                    'p_occurred_at => now() - interval ''1 day'')::text', v_org, v_me));
    if v_late like 'ERR:%' then
        raise exception 'FAIL: yesterday''s entry was refused: %', v_late;
    end if;
    perform reverse_entry(v_late::uuid, v_me, 'Saisie en double');
    if (select created_at from journal_entries where reverses_entry_id = v_late::uuid)
       < (v_day::timestamp at time zone 'UTC') then
        raise exception 'FAIL: the setup is wrong, the correction is not dated today';
    end if;
    -- A till sale's own entry corrected in the books: the sale is still the
    -- till's (146), so neither its entry nor the correction is another movement.
    select s.entry_id into v_entry from sales s
     where s.org_id = v_org and s.kind = 'sale' and s.method = 'cash' and s.total = 2000;
    perform reverse_entry(v_entry, v_me, 'Correction');

    -- Today, the drawer right as in TEST 1: nothing short.
    r := pg_temp.val191(format('select close_till(%L, %L, 0, 4000, 5000)::text', v_org, v_day))::jsonb;
    if (r ->> 'cash_other')::numeric <> -3000 or (r ->> 'expected')::numeric <> 4000
       or (r ->> 'gap')::numeric <> 0 or (r ->> 'cash_sales')::numeric <> 3000 then
        raise exception 'FAIL: today''s closing moves with yesterday''s correction: %', r;
    end if;
    -- Yesterday: its own 300 F only, the mistaken 600 F left out.
    r := pg_temp.val191(format('select close_till(%L, %L, 0, 0)::text', v_org, v_day - 1))::jsonb;
    if (r ->> 'cash_other')::numeric <> -300 or (r ->> 'expected')::numeric <> -300 then
        raise exception 'FAIL: yesterday''s closing reads %', r;
    end if;
    raise notice 'PASS: an entry corrected the next day is out of both days; a till sale''s corrected entry stays out';
end $$;

\echo ''
\echo '--- TEST 3: the door as before ---'
do $$
begin
    if not (select prosecdef from pg_proc where proname = 'close_till') then
        raise exception 'FAIL: close_till is no longer SECURITY DEFINER';
    end if;
    if has_function_privilege('anon', 'close_till(uuid, date, integer, numeric, numeric, text)', 'execute') then
        raise exception 'FAIL: anon may close a till';
    end if;
    if not has_function_privilege('authenticated', 'close_till(uuid, date, integer, numeric, numeric, text)', 'execute') then
        raise exception 'FAIL: a signed-in owner may no longer close a till';
    end if;
    raise notice 'PASS: same definer, same doors';
end $$;

rollback;
