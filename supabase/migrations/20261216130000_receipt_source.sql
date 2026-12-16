-- Receipt photos read by AI (ingest-receipt) are a new ingestion source.
alter table public.ingest_events
  drop constraint if exists ingest_events_source_check;
alter table public.ingest_events
  add constraint ingest_events_source_check
  check (source in ('apple_pay', 'email', 'api', 'receipt'));
