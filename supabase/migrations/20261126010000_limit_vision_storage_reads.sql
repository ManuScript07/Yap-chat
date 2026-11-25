alter policy "Vision reads leased prepared images" on storage.objects
using (
    bucket_id = 'feed-media'
    and storage.allow_only_operation('object.get_authenticated')
    and private.vision_storage_readable(name)
);
