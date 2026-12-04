# Жалобы и баны в YapChat

## Где смотреть жалобы

Жалобы на аккаунты, публикации и комментарии хранятся вместе в `private.user_reports`. Оператору доступны исходные строки и представление `private.moderation_user_reports` с именами, никнеймами и счётчиками. Для работы открой **Supabase → Yap chat → SQL Editor**. Запросы можно сохранить там по отдельности, например «последние жалобы», «карточка жалобы» и «история банов». [Документация Supabase](https://supabase.com/docs/guides/database/overview)

Отдельного статуса «новая», «в работе» или «закрыта» у жалоб сейчас нет. Первый запрос показывает последние поступившие заявки. После решения строка жалобы остаётся на месте. Для отслеживания уже просмотренных заявок можно записывать их `report_id` в журнале модерации.

```sql
with recent_reports as (
  select id, created_at, target_type, reason, reporter_user_id, target_user_id, content_id
  from private.user_reports
  order by created_at desc, id desc
  limit 50
)
select r.id as report_id, r.created_at, r.target_type, r.reason,
       r.reporter_user_id, reporter.username as reporter_username,
       r.target_user_id, target.username as target_username, r.content_id
from recent_reports r
join public.profiles reporter on reporter.id = r.reporter_user_id
join public.profiles target on target.id = r.target_user_id
order by r.created_at desc, r.id desc;
```

`target_type` принимает `user`, `post` или `comment`. `target_user_id` всегда относится к аккаунту, на который пожаловались, либо к автору материала. `content_id` относится к самой публикации или комментарию. Чтобы показать только один тип, добавь `where target_type = 'comment'` (или `post`, `user`) в `recent_reports` перед `order by`.

Пользователь выбирает причину `spam` (спам), `scam` (мошенничество), `pornography` (порнография) или `other` (другое). Жалоба на материал скрывает его у отправителя жалобы. Глобальный бан аккаунта и скрытие материала для других пользователей применяет оператор. Сервер ограничивает повтор жалобы от одного пользователя на тот же объект семью днями и дополнительно ограничивает количество жалоб за сутки по каждому типу.

## Как открыть карточку жалобы

Подставь `report_id` из списка вместо `UUID_ЖАЛОБЫ`. Карточка показывает, кто пожаловался, на кого и по какой причине. Для жалоб на материал она также показывает снимок на момент подачи и текущее состояние, если запись сохранилась.

```sql
select r.*,
       private.is_account_globally_banned(r.target_user_id) as target_banned_now,
       totals.post_reports_received,
       totals.comment_reports_received,
       coalesce(p.id, c.post_id, (r.content_snapshot ->> 'post_id')::uuid) as post_id,
       coalesce(p.text, c.text) as current_text,
       coalesce(p.moderation_status, c.moderation_status) as current_moderation_status,
       coalesce(p.deleted_at, c.deleted_at) as current_deleted_at
from private.moderation_user_reports r
left join feed.posts p on r.target_type = 'post' and p.id = r.content_id
left join feed.comments c on r.target_type = 'comment' and c.id = r.content_id
cross join lateral (
  select count(*) filter (where q.target_type = 'post') as post_reports_received,
         count(*) filter (where q.target_type = 'comment') as comment_reports_received
  from private.user_reports q
  where q.target_user_id = r.target_user_id
) totals
where r.id = 'UUID_ЖАЛОБЫ'::uuid;
```

| Поле | Что показывает |
| --- | --- |
| `target_report_count` | Сколько сохранённых жалоб подали непосредственно на аккаунт |
| `post_reports_received`, `comment_reports_received` | Сколько сохранённых жалоб подали на публикации и комментарии этого автора по всем его материалам |
| `content_report_count` | Сколько сохранённых жалоб подали на конкретный пост или комментарий, включая открытую жалобу |
| `reporter_report_count` | Сколько сохранённых жалоб на аккаунты подал отправитель этой жалобы |
| `target_personal_block_count` | Сколько пользователей держат этот аккаунт в личном чёрном списке |
| `target_global_ban_count` | Сколько глобальных банов выдали непосредственно на этот UUID за всё время, включая действующие, истёкшие и снятые |
| `target_banned_now` | Действует ли сейчас хотя бы один глобальный бан, включая бан через связанный аккаунт |
| `content_snapshot` | Текст и версия материала в момент жалобы. Для комментария также есть ID публикации и корня ветки. Для публикации есть число фото и ID оригинала, если он указан |

`current_moderation_status = 'hidden'` означает, что материал скрыт оператором. Заполненное `current_deleted_at` означает, что запись помечена удалённой. Если текущей записи уже нет, у жалобы на материал остаётся снимок, пока хранится сама жалоба. Счётчики учитывают сохранённые заявки. При окончательном удалении аккаунта его жалобы могут быть очищены.

Если у публикации есть фото, подставь её `post_id` и посмотри пути к опубликованным файлам. В **Storage → feed-media** оператор может открыть сохранившиеся файлы по этим путям. Снимок жалобы хранит число фото, поэтому удалённые файлы по нему восстановить нельзя.

```sql
select position, image_path, thumbnail_path
from feed.photo_uploads
where draft_id = 'UUID_ПУБЛИКАЦИИ'::uuid and state = 'attached'
order by position;
```

## Как проверить историю и выдать бан аккаунта

Для бессрочного бана достаточно вставить UUID существующего аккаунта в `private.global_account_bans.target_user_id`. Остальные обязательные значения база заполнит сама, а триггеры зарегистрируют связи с аккаунтами. Минимальный запрос выглядит так. Выполняй его после проверки UUID и действующих банов.

```sql
insert into private.global_account_bans (target_user_id)
values ('UUID_АККАУНТА'::uuid)
returning id as ban_id, target_user_id, expires_at;
```

Для обычной работы используй вариант ниже с причиной и именем оператора. В нём уже есть проверка действующего бана перед вставкой.

Подставь `target_user_id` из жалобы. Запрос показывает баны, выданные прямо на этот UUID или связанные с ним в базе. `issued_for_user_id` показывает, на какой аккаунт изначально выдали конкретный бан. YapChat строит привязки автоматически по собственной учётной записи, идентификатору Яндекса и доступным совпадениям контактных данных.

```sql
select b.id as ban_id, b.target_user_id as issued_for_user_id,
       b.created_at, b.expires_at, b.revoked_at, b.created_by, b.note,
       case
         when b.revoked_at is not null then 'revoked'
         when b.expires_at <= now() then 'expired'
         else 'active'
       end as status
from private.global_account_bans b
where b.target_user_id = 'UUID_АККАУНТА'::uuid
   or exists (
     select 1
     from private.global_ban_account_links l
     where l.ban_id = b.id and l.user_id = 'UUID_АККАУНТА'::uuid
   )
order by b.created_at desc, b.id desc;
```

Проверь UUID аккаунта и действующие ограничения. В примере бан выдаётся на сутки. Для другого срока измени `interval '1 day'`. Для бессрочного бана укажи `null` вместо всей формулы времени. Укажи себя в `created_by`, а в `note` коротко запиши решение и `report_id`, если оно принято по жалобе. Поле `note` хранится для оператора. При действующем бане пользователь видит экран ограничения доступа к YapChat.

```sql
insert into private.global_account_bans (target_user_id, expires_at, created_by, note)
select p.id, now() + interval '1 day', 'имя модератора', 'причина и UUID жалобы'
from public.profiles p
where p.id = 'UUID_АККАУНТА'::uuid
  and not private.is_account_globally_banned(p.id)
returning id as ban_id, target_user_id, created_at, expires_at;
```

Если запрос вернул строку, сохрани `ban_id` в журнале. Если вернул ноль строк, проверь UUID и историю. Бан мог уже действовать. Для проверки итогового статуса используй запрос ниже.

```sql
select private.is_account_globally_banned('UUID_АККАУНТА'::uuid) as banned_now;
```

## Как снять бан аккаунта

Возьми `ban_id` нужной записи из истории. Отзыв сохраняет причину, срок и исходную запись о бане.

```sql
update private.global_account_bans
set revoked_at = now()
where id = 'UUID_БАНА'::uuid and revoked_at is null
returning id as ban_id, target_user_id, revoked_at;
```

Твой сохранённый запрос по `target_user_id` отзывает **все** ещё не отозванные баны, выданные прямо на этот аккаунт, включая истёкшие. Бан, выданный на другой связанный аккаунт, он пропустит. После отзыва проверь `banned_now`. Если значение `true`, посмотри оставшиеся активные записи. Отзыв связанного бана снимает действие этой записи со всех аккаунтов, к которым она применялась.

## Как скрыть публикацию или комментарий

Штатное действие модератора меняет `moderation_status` на `hidden`. Материал становится недоступен для обычного просмотра, запись сохраняется для возможного восстановления. Удаление из приложения через `delete_feed_post` или `delete_feed_comment` доступно автору его собственного материала и проставляет `deleted_at`.

Оператор с правами `postgres` технически может удалить строку SQL-командой. Это административное вмешательство с каскадными последствиями, например можно удалить всю ветку при удалении корневого комментария. Такой запрос сам по себе не создаёт решение модерации и уведомление автору. Штатное удаление модератором выделено в [отдельный шаг плана](YapChat_Feed_Implementation_Plan.md#административное-удаление-контента).

Возьми `content_id` из жалобы. Для комментария используй UUID самого комментария. Сначала получи отдельный UUID решения и сохрани его вместе с `report_id`.

```sql
select gen_random_uuid() as decision_id;
```

Подставь оба UUID. Для комментария выбери `'comment'`, для публикации `'post'`. Коды решения оператора — `rules_violation` (нарушение правил), `spam` (спам), `harassment` (травля) и `privacy` (нарушение приватности). Последний аргумент `true` разрешает показать автору текст скрытого материала и миниатюры прикреплённых фото. Укажи `false`, если эти данные нужно скрыть.

```sql
select private.moderate_feed_content(
  'UUID_РЕШЕНИЯ'::uuid,
  'post',
  'UUID_МАТЕРИАЛА'::uuid,
  'rules_violation',
  true
) as applied;
```

`true` означает, что решение применилось либо тот же запрос уже был выполнен. При повторе сохрани прежний `decision_id` и аргументы. `false` означает, что решение не применено. Сверь ID, тип, автора и текущее состояние материала по карточке жалобы.

Подтверждённое скрытие создаёт системное уведомление во «входящих» автора, если его аккаунт доступен для уведомлений. В карточке на сервере до 30 дней доступны вид материала, причина, дата и разрешённый текст, если он был. При действующем разрешении автор увидит миниатюры сохранившегося скрытого поста. Для первой загрузки нужен интернет. При повторном открытии уже загруженные миниатюры доступны вместе с текстом до одного часа и в пределах срока решения. Личность отправителя жалобы автору не раскрывается. Скрытие меняет видимость выбранного материала. Для ограничения доступа всего аккаунта используется глобальный бан.

## Как удалить материал за нарушение

После применения [миграции административного удаления](../supabase/migrations/20261204201837_feed_moderator_removal.sql) используй `private.remove_feed_content`. Эта команда помечает материал удалённым и фиксирует решение для автора. Ответы на удалённый комментарий остаются под заглушкой. Для восстановления материала предназначена операция обратимого скрытия выше.

Возьми тип и `content_id` из карточки жалобы. Получи новый `decision_id` через `select gen_random_uuid()`. Укажи себя как оператора. Последний аргумент — `report_id` именно этой жалобы или `null`, если решение принято без жалобы. Аргумент `false` перед ним запрещает показывать текст в уведомлении.

```sql
select private.remove_feed_content(
  'UUID_РЕШЕНИЯ'::uuid,
  'comment',
  'UUID_МАТЕРИАЛА'::uuid,
  'rules_violation',
  'имя модератора',
  true,
  'UUID_ЖАЛОБЫ'::uuid
) as applied;
```

`true` означает, что удаление применилось или этот запрос уже выполнен с теми же аргументами. При `false` проверь, существует ли материал и был ли он уже удалён. История операции хранится в `private.feed_moderation_removals`. Автор может открыть решение и разрешённый текст до 30 дней по действующему сроку хранения входящих.

## Как отменить скрытие материала

Выполни только запрос для нужного типа. Оба запроса требуют существующую скрытую запись без отметки об удалении.

**Публикация**

```sql
update feed.posts
set moderation_status = 'allowed'
where id = 'UUID_ПУБЛИКАЦИИ'::uuid and moderation_status = 'hidden' and deleted_at is null
returning id, moderation_status;
```

**Комментарий**

```sql
update feed.comments
set moderation_status = 'allowed', version = version + 1, updated_at = statement_timestamp()
where id = 'UUID_КОММЕНТАРИЯ'::uuid and moderation_status = 'hidden' and deleted_at is null
returning id, post_id, moderation_status;
```

После возврата записи снова действуют обычные правила доступа, включая аудиторию поста, статус родительской публикации и личное скрытие у отправителя жалобы. Карточка прежнего решения при следующей загрузке может показать статус «восстановлено». Если запрос вернул ноль строк, проверь состояние в карточке жалобы. Удалённую запись или файл эти запросы не восстанавливают.
