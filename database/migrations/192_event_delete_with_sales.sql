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
--   * What is still owed stays: while the event is cancelled or still to
--     come (no date counts as to come), a card with paid tickets not
--     refunded is not deleted — the owner refunds the buyers first
--     (« Demandes de billets » › « Rembourser », event_ticket_refund).
--     The refusal says so, in the app's words. An event that took place
--     honoured its tickets: its card goes.
--   * The money is the books' and stays there: journal_entries are not
--     touched (a request's entry_id is a plain uuid).
--   * Security definer: a card's sales are read by its admins and written
--     only by the ticket functions (161 gives no one a delete). The trigger
--     runs for a card the caller may delete, and for nothing else: the
--     deletion is the caller's, under « events deleted by the business's
--     admins » (152/167).
--
-- Shop, farm, association: none of them has cards; nothing changes there.
-- Applies twice.
-- ============================================================

create or replace function events_delete_sales()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if exists (select 1 from event_ticket_requests r
                where r.event_id = old.id and r.status = 'paid')
       and (old.cancelled_at is not null or old.starts_at is null or old.starts_at > now()) then
        raise exception 'Des billets payés ne sont pas remboursés : dans « Demandes de billets », touchez « Rembourser » pour chacun, puis supprimez la carte.'
            using errcode = 'P0001';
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
    end if;
end $$;

drop trigger if exists events_delete_sales on events;
create trigger events_delete_sales before delete on events
    for each row execute function events_delete_sales();
