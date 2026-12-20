-- What each personal token may do:
--   ingest     send payments (Apple Pay Shortcut, Gmail script, API)
--   mcp:read   read accounts, categories and transactions over MCP (Claude)
--   mcp:write  also create and edit them over MCP
-- Existing tokens keep doing what they did (ingest).
alter table public.ingest_tokens
  add column if not exists scopes text[] not null default '{ingest}';

alter table public.ingest_tokens
  drop constraint if exists ingest_tokens_scopes_check;
alter table public.ingest_tokens
  add constraint ingest_tokens_scopes_check check (
    cardinality(scopes) > 0
    and scopes <@ array['ingest', 'mcp:read', 'mcp:write']::text[]
  );

create or replace function public.create_access_token(
  token_name text,
  token_scopes text[] default '{ingest}'
)
returns text
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  plain text;
  uid uuid := auth.uid();
  wanted text[] := coalesce(token_scopes, '{ingest}');
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;
  -- Writing implies reading
  if 'mcp:write' = any (wanted) and not 'mcp:read' = any (wanted) then
    wanted := wanted || 'mcp:read'::text;
  end if;

  plain := 'flw_' || encode(extensions.gen_random_bytes(24), 'hex');

  insert into public.ingest_tokens (user_id, name, token_hash, token_hint, scopes)
  values (
    uid,
    coalesce(nullif(trim(token_name), ''), 'Token'),
    encode(extensions.digest(plain, 'sha256'), 'hex'),
    right(plain, 4),
    wanted
  );

  return plain;
end;
$$;

revoke all on function public.create_access_token(text, text[]) from public;
grant execute on function public.create_access_token(text, text[]) to authenticated;

-- Clients may rename or revoke their tokens, but not widen what they do
revoke update on public.ingest_tokens from authenticated;
grant update (name, revoked) on public.ingest_tokens to authenticated;
