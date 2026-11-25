begin;

do $$
declare
  account record;
  account_id uuid;
begin
  for account in
    select * from (values
      ('yap_feed_media_worker', false),
      ('yap_feed_vision_worker', false),
      ('authenticated', true),
      (null, true)
    ) cases(auth_role, expects_profile)
  loop
    account_id := gen_random_uuid();
    insert into auth.users (id, role, raw_user_meta_data, is_sso_user, is_anonymous)
    values (account_id, account.auth_role, '{"role":"yap_feed_media_worker"}', false, false);

    if (exists (select from public.profiles where id = account_id)) <> account.expects_profile then
      raise exception 'Unexpected profile creation for role %', account.auth_role;
    end if;
  end loop;
end;
$$;

rollback;
