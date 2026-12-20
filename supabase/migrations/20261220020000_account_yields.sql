-- Interest-bearing accounts ("cuentas con rendimiento").
--
-- Each account with a yield has an annual effective rate (E.A. / APY) with
-- its history, so a daily job can add what the balance earned. Interest is
-- recorded in ONE "Rendimientos" transaction per account and month, updated
-- every day, instead of thirty small ones. Rate-change e-mails from the bank
-- update the rate (ingest-email), and the user can reconcile with the real
-- balance (set_account_balance).

create table if not exists public.account_yields (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  account_uuid text not null,
  enabled boolean not null default true,
  -- Words that identify this product's rate e-mails (all must appear), e.g.
  -- {nu.com.co, Cajitas}: the sender's domain plus the product name.
  email_keywords text[] not null default '{}',
  -- Last day whose interest is already recorded (accrual starts the day after)
  accrued_through date not null default ((now() at time zone 'utc')::date - 1),
  -- This month's "Rendimientos" transaction and its unrounded total
  month_start date,
  month_tx_uuid text,
  month_accrued numeric not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, account_uuid)
);

create table if not exists public.yield_rates (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  account_uuid text not null,
  -- Percent, effective annual: 9.25 means 9.25 % E.A.
  annual_rate numeric not null check (annual_rate >= 0 and annual_rate < 100),
  effective_from date not null,
  source text not null default 'manual'
    check (source in ('manual', 'email', 'mcp')),
  note text,
  created_at timestamptz not null default now(),
  unique (user_id, account_uuid, effective_from),
  foreign key (user_id, account_uuid)
    references public.account_yields (user_id, account_uuid) on delete cascade
);

create index if not exists sync_entities_tx_account_idx
  on public.sync_entities (user_id, ((data ->> 'accountUuid')))
  where entity_type = 'transaction';

alter table public.account_yields enable row level security;
alter table public.yield_rates enable row level security;

drop policy if exists "own yields" on public.account_yields;
create policy "own yields" on public.account_yields
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "own rates" on public.yield_rates;
create policy "own rates" on public.yield_rates
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Clients edit the settings; the accrual bookkeeping is the server's
grant select, delete on public.account_yields to authenticated;
grant insert (user_id, account_uuid, enabled, email_keywords)
  on public.account_yields to authenticated;
grant update (enabled, email_keywords, updated_at)
  on public.account_yields to authenticated;
grant select, insert, update, delete on public.yield_rates to authenticated;

-- ---- Helpers ---------------------------------------------------------------

create or replace function public.flow_iso(ts timestamptz)
returns text
language sql
immutable
as $$
  select to_char(ts at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
$$;

-- Confirmed balance of an account up to (not including) [before]
create or replace function public.flow_account_balance(
  p_user uuid,
  p_account text,
  p_before timestamptz default 'infinity'
)
returns numeric
language sql
stable
set search_path = public
as $$
  select coalesce(sum((data ->> 'amount')::numeric), 0)
  from public.sync_entities
  where user_id = p_user
    and entity_type = 'transaction'
    and not deleted
    and data ->> 'accountUuid' = p_account
    and coalesce((data ->> 'isDeleted')::boolean, false) = false
    and coalesce((data ->> 'isPending')::boolean, false) = false
    and (data ->> 'transactionDate')::timestamptz < p_before;
$$;

-- The user's interest category, created the first time it's needed
create or replace function public.flow_yield_category(p_user uuid)
returns text
language plpgsql
set search_path = public
as $$
declare
  found_uuid text;
begin
  select uuid into found_uuid
  from public.sync_entities
  where user_id = p_user
    and entity_type = 'category'
    and not deleted
    and lower(data ->> 'name') in
      ('rendimientos', 'intereses', 'interest', 'interests', 'yield')
  order by updated_at
  limit 1;

  if found_uuid is null then
    found_uuid := gen_random_uuid()::text;
    insert into public.sync_entities
      (user_id, entity_type, uuid, data, updated_by)
    values (p_user, 'category', found_uuid, jsonb_build_object(
      'uuid', found_uuid,
      'createdDate', public.flow_iso(now()),
      'name', 'Rendimientos',
      'iconCode', 'CharacterFlowIcon:📈',
      'colorSchemeName', null
    ), 'yield');
  end if;
  return found_uuid;
end;
$$;

-- Creates or updates a transaction in the app's JSON format
create or replace function public.flow_put_transaction(
  p_user uuid,
  p_uuid text,
  p_account text,
  p_currency text,
  p_amount numeric,
  p_date timestamptz,
  p_title text,
  p_category text,
  p_subtype text default null
)
returns void
language plpgsql
set search_path = public
as $$
declare
  body jsonb := jsonb_build_object(
    'uuid', p_uuid,
    'createdDate', public.flow_iso(now()),
    'transactionDate', public.flow_iso(p_date),
    'isDeleted', false,
    'deletedDate', null,
    'title', p_title,
    'description', null,
    'location', null,
    'amount', round(p_amount, 2),
    'isPending', false,
    'currency', p_currency,
    'subtype', p_subtype,
    'extra', null,
    'extraTags', jsonb_build_array('flow:yield'),
    'tagsUuids', '[]'::jsonb,
    'attachmentsUuids', '[]'::jsonb,
    'categoryUuid', p_category,
    'accountUuid', p_account
  );
begin
  insert into public.sync_entities
    (user_id, entity_type, uuid, data, updated_by)
  values (p_user, 'transaction', p_uuid, body, 'yield')
  on conflict (user_id, entity_type, uuid) do update
    set data = public.sync_entities.data
          -- Keep what the user changed (title, category, notes...)
          || jsonb_build_object(
            'amount', body -> 'amount',
            'transactionDate', body -> 'transactionDate'
          ),
        deleted = false,
        updated_by = 'yield';
end;
$$;

-- Adds [p_amount] to the account's "Rendimientos" transaction of [p_day]'s
-- month (a new one each month, or if the user deleted it).
create or replace function public.flow_add_interest(
  y public.account_yields,
  p_day date,
  p_amount numeric,
  p_currency text
)
returns public.account_yields
language plpgsql
set search_path = public
as $$
declare
  month date := date_trunc('month', p_day)::date;
  alive boolean;
begin
  select not deleted and coalesce((data ->> 'isDeleted')::boolean, false) = false
  into alive
  from public.sync_entities
  where user_id = y.user_id and entity_type = 'transaction'
    and uuid = y.month_tx_uuid;

  if y.month_start is distinct from month or y.month_tx_uuid is null
     or alive is not true then
    y.month_start := month;
    y.month_tx_uuid := gen_random_uuid()::text;
    y.month_accrued := 0;
  end if;
  y.month_accrued := y.month_accrued + p_amount;

  perform public.flow_put_transaction(
    y.user_id, y.month_tx_uuid, y.account_uuid, p_currency, y.month_accrued,
    (p_day + time '12:00') at time zone 'utc', 'Rendimientos',
    public.flow_yield_category(y.user_id)
  );
  return y;
end;
$$;

-- ---- Daily accrual ---------------------------------------------------------

-- Records interest up to [p_through] (default: yesterday, UTC) for every
-- enabled yield, or only [p_user]'s. Daily compounding of the E.A. rate on
-- the end-of-day balance. Safe to run repeatedly: it continues from
-- accrued_through. Returns how many account-days were processed.
create or replace function public.accrue_yields(
  p_user uuid default null,
  p_through date default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  through date := coalesce(p_through, (now() at time zone 'utc')::date - 1);
  y public.account_yields;
  account jsonb;
  day date;
  rate numeric;
  balance numeric;
  processed integer := 0;
begin
  for y in
    select * from public.account_yields
    where enabled and accrued_through < through
      and (p_user is null or user_id = p_user)
    for update skip locked
  loop
    select data into account
    from public.sync_entities
    where user_id = y.user_id and entity_type = 'account'
      and uuid = y.account_uuid and not deleted;

    if account is not null
       and coalesce((account ->> 'archived')::boolean, false) = false then
      -- Never backfill more than a year (e.g. a job that was off for long)
      day := greatest(y.accrued_through + 1, through - 365);
      while day <= through loop
        select annual_rate into rate
        from public.yield_rates
        where user_id = y.user_id and account_uuid = y.account_uuid
          and effective_from <= day
        order by effective_from desc
        limit 1;

        balance := public.flow_account_balance(
          y.user_id, y.account_uuid, (day + 1)::timestamp at time zone 'utc'
        );
        if rate > 0 and balance > 0 then
          y := public.flow_add_interest(
            y, day,
            balance * (power(1 + rate / 100, 1.0 / 365) - 1),
            account ->> 'currency'
          );
        end if;
        processed := processed + 1;
        day := day + 1;
      end loop;
    end if;

    update public.account_yields
    set accrued_through = through,
        month_start = y.month_start,
        month_tx_uuid = y.month_tx_uuid,
        month_accrued = y.month_accrued,
        updated_at = now()
    where user_id = y.user_id and account_uuid = y.account_uuid;
  end loop;
  return processed;
end;
$$;

revoke all on function public.accrue_yields(uuid, date) from public;
revoke all on function public.accrue_yields(uuid, date) from anon, authenticated;

-- Lets the web catch up the signed-in user's yields (if the job was late)
create or replace function public.accrue_my_yields()
returns integer
language sql
security definer
set search_path = public
as $$
  select case when auth.uid() is null then 0
    else public.accrue_yields(auth.uid()) end;
$$;

revoke all on function public.accrue_my_yields() from public;
grant execute on function public.accrue_my_yields() to authenticated;

-- ---- Reconciling with the real balance -------------------------------------

-- Makes the account's balance [p_balance]. A positive difference on an
-- account with a yield is recorded as interest (this month's Rendimientos);
-- otherwise as a balance update, like the app's "Update balance".
create or replace function public.reconcile_account_balance(
  p_user uuid,
  p_account text,
  p_balance numeric,
  p_as_interest boolean default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  account jsonb;
  y public.account_yields;
  previous numeric;
  difference numeric;
  today date := (now() at time zone 'utc')::date;
  recorded text;
begin
  select data into account
  from public.sync_entities
  where user_id = p_user and entity_type = 'account'
    and uuid = p_account and not deleted;
  if account is null then
    raise exception 'account % not found', p_account;
  end if;

  perform public.accrue_yields(p_user);
  select * into y from public.account_yields
  where user_id = p_user and account_uuid = p_account and enabled
  for update;

  previous := public.flow_account_balance(p_user, p_account);
  difference := round(p_balance - previous, 2);
  if difference = 0 then
    recorded := 'nothing';
  elsif difference > 0 and coalesce(p_as_interest, y.user_id is not null)
        and y.user_id is not null then
    y := public.flow_add_interest(y, today, difference, account ->> 'currency');
    update public.account_yields
    set month_start = y.month_start, month_tx_uuid = y.month_tx_uuid,
        month_accrued = y.month_accrued, updated_at = now()
    where user_id = p_user and account_uuid = p_account;
    recorded := 'interest';
  else
    perform public.flow_put_transaction(
      p_user, gen_random_uuid()::text, p_account, account ->> 'currency',
      difference, now(), 'Ajuste de saldo', null, 'updateBalance'
    );
    recorded := 'balance_update';
  end if;

  return jsonb_build_object(
    'previous_balance', previous,
    'balance', round(p_balance, 2),
    'difference', difference,
    'recorded_as', recorded
  );
end;
$$;

revoke all on function public.reconcile_account_balance(uuid, text, numeric, boolean)
  from public;
revoke all on function public.reconcile_account_balance(uuid, text, numeric, boolean)
  from anon, authenticated;

create or replace function public.set_account_balance(
  account_uuid text,
  balance numeric,
  as_interest boolean default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;
  return public.reconcile_account_balance(
    auth.uid(), account_uuid, balance, as_interest
  );
end;
$$;

revoke all on function public.set_account_balance(text, numeric, boolean) from public;
grant execute on function public.set_account_balance(text, numeric, boolean)
  to authenticated;

-- Internal helpers aren't for clients
revoke all on function public.flow_yield_category(uuid) from public, anon, authenticated;
revoke all on function public.flow_put_transaction(uuid, text, text, text, numeric, timestamptz, text, text, text)
  from public, anon, authenticated;
revoke all on function public.flow_add_interest(public.account_yields, date, numeric, text)
  from public, anon, authenticated;
revoke all on function public.flow_account_balance(uuid, text, timestamptz)
  from public, anon, authenticated;

-- ---- Schedule --------------------------------------------------------------

-- Every day at 06:07 UTC (01:07 in Colombia, 07:07 in Spain). If pg_cron
-- can't be enabled here, enable it in Database › Extensions and run this
-- block again; the web also catches up on load (accrue_my_yields).
do $$
begin
  create extension if not exists pg_cron with schema pg_catalog;
  perform cron.unschedule(jobid) from cron.job where jobname = 'accrue-yields';
  perform cron.schedule('accrue-yields', '7 6 * * *', 'select public.accrue_yields()');
exception when others then
  raise notice 'pg_cron not available (%): yields accrue when the web opens', sqlerrm;
end;
$$;
