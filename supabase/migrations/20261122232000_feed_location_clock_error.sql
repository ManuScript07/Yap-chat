create or replace function private.assert_feed_location_fresh(location jsonb)
returns void language plpgsql stable set search_path = '' as $$
declare
  captured timestamptz;
begin
  if not coalesce(location ? 'captured_at', false) then return; end if;
  if jsonb_typeof(location->'captured_at') is distinct from 'string'
    or (location->>'captured_at') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?Z$' then
    raise exception using errcode='22023', message='invalid_post_location';
  end if;

  captured := (location->>'captured_at')::timestamptz;
  if captured > statement_timestamp()+interval '1 minute' then
    raise exception using errcode='22023', message='post_location_clock_mismatch';
  end if;
  if captured < statement_timestamp()-interval '30 minutes' then
    raise exception using errcode='22023', message='post_location_expired';
  end if;
end $$;
