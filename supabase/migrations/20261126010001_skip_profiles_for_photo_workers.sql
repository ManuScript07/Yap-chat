-- Auth sets this column. User-editable metadata must never decide profile creation.
create or replace trigger on_auth_user_created
after insert on auth.users
for each row
when (new.role is distinct from 'yap_feed_media_worker'
  and new.role is distinct from 'yap_feed_vision_worker')
execute function private.handle_new_auth_user_impl();
