begin;

set local lock_timeout = '3s';

create index feed_inbox_events_group_recipient_idx
  on feed.inbox_events (group_id, recipient_id);

commit;
