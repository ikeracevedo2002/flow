-- Flow Cloud: serverless sync + automatic payment ingestion.
--
-- Every synced Flow entity (account, category, transaction, ...) is stored as
-- the exact JSON the app already produces for backups (`toJson()`), so the
-- mobile app, the web app and the Edge Functions all speak the same format.
--
-- `rev` is a global, monotonically increasing revision number. Clients keep a
-- cursor (the highest `rev` they have seen) and pull `rev > cursor`.

create extension if not exists pgcrypto with schema extensions;

create sequence if not exists public.sync_rev_seq;

create table if not exists public.sync_entities (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  entity_type text not null check (
    entity_type in ('account', 'category', 'transactionTag', 'transaction')
  ),
  uuid text not null,
  data jsonb,
  deleted boolean not null default false,
  rev bigint not null default nextval('public.sync_rev_seq'),
  updated_at timestamptz not null default now(),
  -- Free-form identifier of the writer (device id, "web", "ingest:email", ...)
  updated_by text,
  primary key (user_id, entity_type, uuid)
);

create index if not exists sync_entities_user_rev_idx
  on public.sync_entities (user_id, rev);

-- Used by the ingestion de-duplication lookup
create index if not exists sync_entities_tx_date_idx
  on public.sync_entities (user_id, ((data ->> 'transactionDate')))
  where entity_type = 'transaction';

create or replace function public.sync_entities_bump_rev()
returns trigger
language plpgsql
as $$
begin
  new.rev := nextval('public.sync_rev_seq');
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists sync_entities_bump_rev on public.sync_entities;
create trigger sync_entities_bump_rev
  before update on public.sync_entities
  for each row execute function public.sync_entities_bump_rev();

alter table public.sync_entities enable row level security;

drop policy if exists "own rows" on public.sync_entities;
create policy "own rows" on public.sync_entities
  for all
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- Realtime: web and app get notified instantly when anything changes
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'sync_entities'
     ) then
    alter publication supabase_realtime add table public.sync_entities;
  end if;
end;
$$;

-- push_changes: optimistic-concurrency write used by every client.
--
-- `changes` is a JSON array of
--   { entity_type, uuid, data, deleted, base_rev }
-- A change is applied when the row doesn't exist yet, or when its current
-- `rev` equals `base_rev` (i.e. the client edited the latest version).
-- Otherwise it is reported back as a conflict and the client re-pulls.
create or replace function public.push_changes(
  changes jsonb,
  writer text default null
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  change jsonb;
  current_row public.sync_entities%rowtype;
  new_rev bigint;
  applied jsonb := '[]'::jsonb;
  conflicts jsonb := '[]'::jsonb;
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;

  for change in select * from jsonb_array_elements(changes)
  loop
    select * into current_row
    from public.sync_entities
    where user_id = uid
      and entity_type = change ->> 'entity_type'
      and uuid = change ->> 'uuid'
    for update;

    if not found then
      insert into public.sync_entities
        (user_id, entity_type, uuid, data, deleted, updated_by)
      values (
        uid,
        change ->> 'entity_type',
        change ->> 'uuid',
        change -> 'data',
        coalesce((change ->> 'deleted')::boolean, false),
        writer
      )
      returning rev into new_rev;
    elsif current_row.rev = nullif(change ->> 'base_rev', '')::bigint then
      update public.sync_entities
      set data = case
            when coalesce((change ->> 'deleted')::boolean, false)
              then current_row.data
            else change -> 'data'
          end,
          deleted = coalesce((change ->> 'deleted')::boolean, false),
          updated_by = writer
      where user_id = uid
        and entity_type = current_row.entity_type
        and uuid = current_row.uuid
      returning rev into new_rev;
    else
      conflicts := conflicts || jsonb_build_object(
        'entity_type', current_row.entity_type,
        'uuid', current_row.uuid,
        'rev', current_row.rev
      );
      continue;
    end if;

    applied := applied || jsonb_build_object(
      'entity_type', change ->> 'entity_type',
      'uuid', change ->> 'uuid',
      'rev', new_rev
    );
  end loop;

  return jsonb_build_object('applied', applied, 'conflicts', conflicts);
end;
$$;

grant execute on function public.push_changes(jsonb, text) to authenticated;

-------------------------------------------------------------------------------
-- Payment ingestion (Apple Pay via Shortcuts, Gmail, any HTTP client)
-------------------------------------------------------------------------------

-- Personal access tokens used by Shortcuts / Apps Script. Only the SHA-256
-- hash is stored; the plain token is shown once at creation.
create table if not exists public.ingest_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  name text not null,
  token_hash text not null unique,
  token_hint text not null,
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  revoked boolean not null default false
);

alter table public.ingest_tokens enable row level security;

drop policy if exists "own tokens read" on public.ingest_tokens;
create policy "own tokens read" on public.ingest_tokens
  for select using (user_id = auth.uid());

drop policy if exists "own tokens update" on public.ingest_tokens;
create policy "own tokens update" on public.ingest_tokens
  for update using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "own tokens delete" on public.ingest_tokens;
create policy "own tokens delete" on public.ingest_tokens
  for delete using (user_id = auth.uid());

create or replace function public.create_ingest_token(token_name text)
returns text
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  plain text;
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;

  plain := 'flw_' || encode(extensions.gen_random_bytes(24), 'hex');

  insert into public.ingest_tokens (user_id, name, token_hash, token_hint)
  values (
    uid,
    coalesce(nullif(trim(token_name), ''), 'Token'),
    encode(extensions.digest(plain, 'sha256'), 'hex'),
    right(plain, 4)
  );

  return plain;
end;
$$;

revoke all on function public.create_ingest_token(text) from public;
grant execute on function public.create_ingest_token(text) to authenticated;

create table if not exists public.ingest_settings (
  user_id uuid primary key default auth.uid()
    references auth.users (id) on delete cascade,
  -- Account used when nothing else matches (uuid of a Flow account)
  default_account_uuid text,
  -- Imported payments start as "pending" so you can review them in Flow
  mark_pending boolean not null default true,
  -- Payments with the same amount within this window are treated as the same
  -- purchase (e.g. Apple Pay notification + bank email)
  dedupe_window_hours integer not null default 48,
  -- [{ "match": "mercadona", "category": "Groceries" }]  (name or uuid)
  merchant_rules jsonb not null default '[]'::jsonb,
  -- { "BBVA Visa": "<account name or uuid>", "1234": "..." }
  card_accounts jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.ingest_settings enable row level security;

drop policy if exists "own settings" on public.ingest_settings;
create policy "own settings" on public.ingest_settings
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());

create table if not exists public.ingest_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  source text not null check (source in ('apple_pay', 'email', 'api')),
  external_id text,
  received_at timestamptz not null default now(),
  status text not null check (
    status in ('imported', 'duplicate', 'ignored', 'error')
  ),
  parsed jsonb,
  summary text,
  transaction_uuid text,
  error text
);

create unique index if not exists ingest_events_idempotency_idx
  on public.ingest_events (user_id, source, external_id)
  where external_id is not null;

create index if not exists ingest_events_user_received_idx
  on public.ingest_events (user_id, received_at desc);

alter table public.ingest_events enable row level security;

drop policy if exists "own events" on public.ingest_events;
create policy "own events" on public.ingest_events
  for select using (user_id = auth.uid());

-- Explicit grants (Supabase adds these by default, but be explicit)
grant select, insert, update, delete on public.sync_entities to authenticated;
grant usage, select on sequence public.sync_rev_seq to authenticated;
grant select, update, delete on public.ingest_tokens to authenticated;
grant select, insert, update, delete on public.ingest_settings to authenticated;
grant select on public.ingest_events to authenticated;
