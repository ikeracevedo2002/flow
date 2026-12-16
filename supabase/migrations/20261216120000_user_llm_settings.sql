-- Per-user AI settings for reading bank e-mails: each user brings their own
-- OpenCode Go API key and picks the models (https://opencode.ai/docs/go/).

-- Model IDs from https://opencode.ai/inference/go/v1/models. NULL means the
-- built-in defaults (deepseek-v4.1-flash, then muse-ember-1.1).
alter table public.ingest_settings
  add column if not exists llm_model text,
  add column if not exists llm_fallback_model text;

-- The key is write-only for clients: RLS is on with no policies and no grants,
-- so only the service role (Edge Functions) can read it. Users set or clear it
-- with set_llm_api_key() and see only its last 4 characters.
create table if not exists public.llm_credentials (
  user_id uuid primary key references auth.users (id) on delete cascade,
  api_key text not null,
  key_hint text not null,
  updated_at timestamptz not null default now()
);

alter table public.llm_credentials enable row level security;
revoke all on public.llm_credentials from public, anon, authenticated;

-- Saves (or, with an empty value, removes) the caller's key. Returns the hint.
create or replace function public.set_llm_api_key(api_key text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  k text := btrim(coalesce(api_key, ''));
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;

  if k = '' then
    delete from public.llm_credentials where user_id = uid;
    return null;
  end if;

  if length(k) < 8 or length(k) > 512 or k ~ '\s' then
    raise exception 'invalid API key';
  end if;

  insert into public.llm_credentials (user_id, api_key, key_hint)
  values (uid, k, right(k, 4))
  on conflict (user_id) do update
    set api_key = excluded.api_key,
        key_hint = excluded.key_hint,
        updated_at = now();

  return right(k, 4);
end;
$$;

-- Last 4 characters of the caller's key, or NULL if none is saved.
create or replace function public.llm_api_key_hint()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select key_hint from public.llm_credentials where user_id = auth.uid();
$$;

revoke all on function public.set_llm_api_key(text) from public, anon;
revoke all on function public.llm_api_key_hint() from public, anon;
grant execute on function public.set_llm_api_key(text) to authenticated;
grant execute on function public.llm_api_key_hint() to authenticated;
