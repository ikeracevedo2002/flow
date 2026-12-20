-- What the user lets the AI do (Flow Cloud › AI). Keys:
--   create_transactions  read e-mails/receipts the rules can't (default true)
--   assign_categories    pick one of the user's categories (default true)
--   create_categories    create a category when none fits (default false)
-- Missing keys take those defaults (see readCapabilities).
alter table public.ingest_settings
  add column if not exists ai_capabilities jsonb not null default '{}'::jsonb;

alter table public.ingest_settings
  drop constraint if exists ingest_settings_ai_capabilities_object;
alter table public.ingest_settings
  add constraint ingest_settings_ai_capabilities_object
  check (jsonb_typeof(ai_capabilities) = 'object');
