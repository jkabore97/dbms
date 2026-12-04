-- 191 — « Clôturer la caisse » counts every cash movement of the day.
--
-- Found filming the shop's tutorials (4 December). 146's close_till expected
-- the morning's change plus the day's cash sales, less the cash returns — and
-- nothing else. Every other cash movement the books hold for the day was left
-- out: an expense paid from the till in cash (the supplier, the transport, a
-- stock delivery paid in cash), a customer repaying their credit in cash,
-- cash banked or withdrawn (« Transfert »), cash income that is not a sale.
-- A shop that paid its 5 000 F of transport from the drawer was told
-- « Il manque 5 000 FCFA » with the drawer exactly right; one that took in a
-- 5 000 F repayment, « 5 000 FCFA de trop ».
--
-- The books already know: every one of those goes through record_entry /
-- record_transfer / the credit book with its method, and « cash » is the
-- business's account 1000 (037's resolve_cash_account). So the expected cash
-- is now
--
--     the change  +  cash sales  −  cash returns  +  the day's other cash movements
--
-- the last being the day's lines on account 1000 (debit in, credit out),
-- leaving out the till's own sales and returns — already counted above, a
-- delivered order's cash with its courier (073) as before — and a correction
-- of one of them. A movement corrected the same day nets to nothing (its
-- reversal is on the same account). It is kept on the closing
-- (till_closings.cash_other) and shown on the sheet as its own line.
--
-- Shop and farm close a till; an association closes its day (134), refused
-- here as before. Same signature, same definer and grants: create or replace
-- keeps 146's privileges. Re-runnable.

alter table till_closings add column if not exists cash_other numeric(14,2) not null default 0;

comment on column till_closings.cash_other is
    'The day''s other cash movements (191): the business''s cash account (1000) '
    'debits less credits, its till sales and returns left out — expenses, '
    'repayments, transfers paid or taken in cash.';

create or replace function close_till(
    p_org_id             uuid,
    p_day                date,
    p_utc_offset_minutes int,
    p_counted            numeric,
    p_float              numeric default 0,
    p_note               text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
    v_org     orgs%rowtype;
    v_from    timestamptz;
    v_to      timestamptz;
    v_sales   numeric;
    v_returns numeric;
    v_other   numeric;
    v_float   numeric := coalesce(p_float, 0);
    v_expect  numeric;
    v_name    text;
    v_row     till_closings%rowtype;
    v_note    text := nullif(btrim(coalesce(p_note, '')), '');
begin
    if auth.uid() is null then
        raise exception 'Connectez-vous d''abord';
    end if;
    select * into v_org from orgs where id = p_org_id;
    if not found or not can_write_org(p_org_id) then
        raise exception 'Vous ne pouvez pas clôturer la caisse de cette activité';
    end if;
    if v_org.profile in ('association', 'church') then
        raise exception 'Une association clôture sa journée, pas une caisse';
    end if;
    if p_day is null or p_day > current_date + 1 or p_day < current_date - 31 then
        raise exception 'Choisissez un jour des 31 derniers jours';
    end if;
    if p_utc_offset_minutes is null or p_utc_offset_minutes not between -840 and 840 then
        raise exception 'Décalage horaire invalide : %', p_utc_offset_minutes using errcode = '22023';
    end if;
    if p_counted is null or p_counted < 0 or v_float < 0
       or p_counted > 1000000000 or v_float > 1000000000 then
        raise exception 'Indiquez un montant positif';
    end if;
    if v_note is not null and char_length(v_note) > 300 then
        v_note := left(v_note, 300);
    end if;

    -- 145's local day.
    v_from := (p_day::timestamp - make_interval(mins => p_utc_offset_minutes)) at time zone 'UTC';
    v_to   := v_from + interval '1 day';

    -- The till's cash: counter sales and pickup orders paid in cash; a
    -- delivered order's cash comes back through its courier (073).
    select coalesce(sum(s.total) filter (where s.kind = 'sale'
                                          and not exists (select 1 from orders o
                                                           where o.id = s.order_id
                                                             and o.fulfilment = 'delivery')), 0),
           coalesce(sum(s.total) filter (where s.kind = 'return'), 0)
      into v_sales, v_returns
      from sales s
     where s.org_id = p_org_id
       and s.method = 'cash'
       and s.occurred_at >= v_from and s.occurred_at < v_to;

    -- Every other cash movement of the day (191): the lines on the business's
    -- cash account, its till's sales and returns (and a correction of one)
    -- left out — they are counted above.
    select coalesce(sum(jl.debit - jl.credit), 0)
      into v_other
      from journal_entries je
      join journal_lines jl on jl.journal_entry_id = je.id
      join accounts a on a.id = jl.account_id
     where je.org_id = p_org_id
       and a.org_id = p_org_id
       and a.code = '1000'
       and je.created_at >= v_from and je.created_at < v_to
       and not exists (select 1 from sales s
                        where s.org_id = p_org_id
                          and s.entry_id is not null
                          and (s.entry_id = je.id or s.entry_id = je.reverses_entry_id));

    v_expect := v_float + v_sales - v_returns + v_other;

    select coalesce(nullif(btrim(coalesce(full_name, '')), ''), 'Membre') into v_name
      from profiles where id = auth.uid();

    insert into till_closings (org_id, day, utc_offset_minutes, currency, opening_float,
                               cash_sales, cash_returns, cash_other, expected, counted, gap, note,
                               label, closed_by, closer_name)
    values (p_org_id, p_day, p_utc_offset_minutes, coalesce(v_org.default_currency, 'XOF'),
            v_float, v_sales, v_returns, v_other, v_expect, p_counted, p_counted - v_expect, v_note,
            'Clôture de caisse du ' || to_char(p_day, 'DD/MM/YYYY'), auth.uid(), v_name)
    returning * into v_row;

    return jsonb_build_object(
        'id', v_row.id, 'day', v_row.day, 'currency', v_row.currency,
        'opening_float', v_row.opening_float, 'cash_sales', v_row.cash_sales,
        'cash_returns', v_row.cash_returns, 'cash_other', v_row.cash_other,
        'expected', v_row.expected,
        'counted', v_row.counted, 'gap', v_row.gap, 'closed_at', v_row.closed_at);
end;
$$;
