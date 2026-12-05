-- ============================================================
-- 192 — A card that sold tickets can be deleted, once nothing is owed.
--
-- Found on the owner's phone: a cancelled card that had sold tickets
-- would not go — « Delete » answered « Impossible : cet élément est
-- utilisé ailleurs. ». Deleting a card takes its ticket types with it
-- (161: on delete cascade), and each sold ticket's line and ticket hold
-- their type with « on delete restrict », so that a type already sold is
-- never deleted alone. Postgres checks a restrict link at once, before the
-- same deletion's cascade has taken the sales: every card that ever sold a
-- ticket refused to be deleted. (« no action » checks too early as well:
-- the type is checked before the sales' cascade has run.)
--
--   * events_delete_sales, before a card's deletion: its ticket sales go
--     first (their lines and tickets with them, 161's cascades), then the
--     card takes its types as before. A sold type alone is still refused:
--     161's links are unchanged.
--   * What is still owed stays — event_delete_refusal, the one rule the
--     card and the account below both read. A card is not deleted:
--       - while it has paid tickets (not free) not refunded, and its event
--         is cancelled, still to come (no date counts as to come) or still
--         under way — started less than two days ago, 163's window for an
--         event in progress: the owner refunds the buyers first
--         (« Demandes de billets » › « Rembourser », event_ticket_refund).
--         An event over for two days honoured its tickets: its card goes;
--       - while a buyer gave a payment (txn_ref) that the organiser has
--         neither validated nor refused — a request pending, or expired
--         after its hold, which 172 still validates « paid late »: the
--         request is the only record of that money. Whatever the event's
--         date, the organiser answers it first (« Payé » or « Refuser »,
--         event_ticket_decide). A free request carries no money: not
--         counted.
--     Each refusal says so in the app's words; the app says it in English
--     too (en.dart, through describeError).
--   * The account: delete_my_account_plan (147's, copied as it stands, one
--     condition added) refuses an owner whose business would go with the
--     account while one of its cards would refuse its deletion
--     ('event_tickets', the business named) — said by the app before the
--     confirmation, and by delete_my_account_stops before the account
--     Worker stops Stripe or Google Play. Before, that check passed and
--     delete_my_account refused afterwards, the subscriptions already
--     stopped.
--   * The money is the books' and stays there: journal_entries are not
--     touched (a request's entry_id is a plain uuid).
--   * Security definer: a card's sales are read by its admins and written
--     only by the ticket functions (161 gives no one a delete). The trigger
--     runs for a card the caller may delete, and for nothing else: the
--     deletion is the caller's, under « events deleted by the business's
--     admins » (152/167). event_delete_refusal is run by the trigger and
--     the plan as their owner: closed to every role.
--
-- Shop, farm, association: none of them has cards (167: an Événementiel's
-- only); nothing changes there — the account's new condition reads cards
-- and never stops them.
-- Applies twice.
-- ============================================================

-- What is still owed on a card, as the refusal its deletion meets (the
-- app's words); null when the card may go.
create or replace function event_delete_refusal(p_event events)
returns text
language sql
stable
set search_path = public
as $$
    select case
        when exists (select 1 from event_ticket_requests r
                      where r.event_id = p_event.id and r.status = 'paid' and r.total > 0)
             and (p_event.cancelled_at is not null or p_event.starts_at is null
                  or p_event.starts_at > now() - interval '2 days')
        then 'Des billets payés ne sont pas remboursés : dans « Demandes de billets », touchez « Rembourser » pour chacun, puis supprimez la carte.'
        when exists (select 1 from event_ticket_requests r
                      where r.event_id = p_event.id and r.status in ('pending', 'expired')
                        and r.txn_ref is not null and r.total > 0)
        then 'Des acheteurs ont indiqué un paiement que vous n''avez ni validé ni refusé : dans « Demandes de billets », touchez « Payé » ou « Refuser » pour chaque demande, puis supprimez la carte.'
    end;
$$;
revoke execute on function event_delete_refusal(events) from public;

create or replace function events_delete_sales()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
    v_refusal text;
begin
    v_refusal := event_delete_refusal(old);
    if v_refusal is not null then
        raise exception '%', v_refusal using errcode = 'P0001';
    end if;
    delete from event_ticket_requests where event_id = old.id;
    return old;
end;
$$;
revoke execute on function events_delete_sales() from public;

do $$
begin
    if exists (select 1 from pg_roles where rolname = 'anon') then
        revoke execute on function events_delete_sales() from anon;
        revoke execute on function event_delete_refusal(events) from anon;
    end if;
    -- Internal: read by the trigger and by the account's plan, as their owner.
    if exists (select 1 from pg_roles where rolname = 'authenticated') then
        revoke execute on function event_delete_refusal(events) from authenticated;
    end if;
end $$;

drop trigger if exists events_delete_sales on events;
create trigger events_delete_sales before delete on events
    for each row execute function events_delete_sales();

-- delete_my_account_plan(uuid) — 147_marakaj_name.sql's, the 192 block
-- added (its security, search path and grants unchanged: create or
-- replace keeps 128's revokes).
create or replace function delete_my_account_plan(p_me uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, auth
as $$
declare
    v_blocked    text;
    v_code       text;
    v_shop       text;
    v_businesses jsonb;
    v_leaves     jsonb;
    v_name       text;
begin
    if p_me is null then
        return jsonb_build_object('blocked', 'Connectez-vous d''abord', 'blocked_code', 'signed_out');
    end if;

    -- The businesses that disappear: those the person is the only owner of.
    select coalesce(jsonb_agg(jsonb_build_object(
               'id', o.id, 'name', o.name, 'profile', o.profile,
               'members', (select count(*) from memberships x
                            where x.org_id = o.id and x.user_id <> p_me),
               'orders', (select count(*) from orders d
                           where d.org_id = o.id and d.status in ('pending', 'accepted', 'ready')),
               'store', coalesce((select jsonb_agg(jsonb_build_object('platform', s.platform,
                                     'state', s.state, 'auto_renew', s.auto_renew,
                                     'expires_at', s.expires_at))
                           from store_subscriptions s
                          where s.org_id = o.id
                            and s.state in ('active', 'grace', 'cancelled', 'on_hold', 'paused', 'pending')
                            and (s.expires_at is null or s.expires_at > now())), '[]'::jsonb),
               'stripe', exists (select 1 from stripe_subscriptions t
                                  where t.org_id = o.id and t.subscription_id is not null
                                    and t.status in ('active', 'trialing', 'past_due', 'unpaid', 'incomplete')))
               order by o.name), '[]'::jsonb)
      into v_businesses
      from orgs o
     where exists (select 1 from memberships m
                    where m.org_id = o.id and m.user_id = p_me and m.role = 'owner')
       and not exists (select 1 from memberships m
                        where m.org_id = o.id and m.user_id <> p_me and m.role = 'owner');

    -- The businesses the person only leaves.
    select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name) order by o.name), '[]'::jsonb)
      into v_leaves
      from orgs o
     where exists (select 1 from memberships m where m.org_id = o.id and m.user_id = p_me)
       and o.id not in (select (b ->> 'id')::uuid from jsonb_array_elements(v_businesses) b);

    -- Each refusal has a code (the app says it in the reader's language)
    -- and, where it names one, the business (blocked_shop).
    if exists (select 1 from profiles where id = p_me and is_platform_admin) then
        v_code := 'platform';
        v_blocked := 'Un compte de la plateforme ne se supprime pas ici.';
    elsif exists (select 1 from orders where customer_id = p_me
                    and status in ('pending', 'accepted', 'ready', 'in_transit')) then
        v_code := 'own_order';
        v_blocked := 'Une commande est en cours : attendez qu''elle soit terminée, ou annulez-la, puis supprimez votre compte.';
    elsif exists (select 1 from orders where courier_id = p_me and status in ('ready', 'in_transit')) then
        v_code := 'delivering';
        v_blocked := 'Une livraison est en cours : terminez-la, puis supprimez votre compte.';
    else
        select o.name into v_name
          from orders d join orgs o on o.id = d.org_id
         where d.org_id in (select (b ->> 'id')::uuid from jsonb_array_elements(v_businesses) b)
           and (d.status = 'in_transit'
                or (d.status in ('pending', 'accepted', 'ready')
                    and d.payment_method = 'wave' and d.paid_at is not null))
         order by o.name
         limit 1;
        if v_name is not null then
            v_code := 'business_order';
            v_shop := v_name;
            v_blocked := format('Une commande de « %s » est en route ou déjà payée en ligne : livrez-la ou remboursez-la, puis supprimez votre compte.', v_name);
        else
            -- S5: money Mara still owes the business (a Wave payout
            -- pending, or failed and to be retried) is never lost with it.
            select o.name into v_name
              from wave_payments w join orgs o on o.id = w.org_id
             where w.org_id in (select (b ->> 'id')::uuid from jsonb_array_elements(v_businesses) b)
               and w.payout_status in ('pending', 'failed')
             order by o.name
             limit 1;
            if v_name is not null then
                v_code := 'payout';
                v_shop := v_name;
                v_blocked := format('Marakaj doit encore verser à « %s » l''argent d''une commande payée par Wave (versement en attente ou en échec) : attendez qu''il arrive, ou écrivez à l''aide Marakaj, puis supprimez votre compte.', v_name);
            end if;
        end if;
    end if;

    -- 192: a card of a business that goes, which would refuse its own
    -- deletion (event_delete_refusal: paid tickets not refunded while its
    -- event is cancelled, to come or under way, or a payment a buyer gave
    -- still waiting for an answer), refuses the account here — before the
    -- account Worker stops anything (delete_my_account_stops reads this).
    if v_code is null then
        select o.name into v_name
          from events e join orgs o on o.id = e.org_id
         where e.org_id in (select (b ->> 'id')::uuid from jsonb_array_elements(v_businesses) b)
           and event_delete_refusal(e) is not null
         order by o.name
         limit 1;
        if v_name is not null then
            v_code := 'event_tickets';
            v_shop := v_name;
            v_blocked := format('Une carte de « %s » a des billets payés non remboursés ou un paiement indiqué sans réponse : dans ses « Demandes de billets », touchez « Rembourser », « Payé » ou « Refuser » pour chaque demande, puis supprimez votre compte.', v_name);
        end if;
    end if;

    return jsonb_build_object(
        'blocked',      v_blocked,
        'blocked_code', v_code,
        'blocked_shop', v_shop,
        'businesses',   v_businesses,
        'leaves',       v_leaves,
        'courier',      exists (select 1 from couriers where user_id = p_me),
        'apple_store',  (select count(*) from jsonb_array_elements(v_businesses) b,
                                jsonb_array_elements(b -> 'store') s
                          where s ->> 'platform' = 'apple' and (s ->> 'auto_renew')::boolean));
end;
$$;
