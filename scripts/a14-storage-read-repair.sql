-- A14 exact DEV correction: provider 1.100.1-version.1 requires authenticated object info for download.
-- Keep existing bucket, authenticated owner/session/state and deletion constraints unchanged.
BEGIN;
DO $guard$ BEGIN
 IF (SELECT count(*) FROM pg_policies WHERE schemaname='storage' AND tablename='objects')<>3
 OR NOT EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND policyname='scc_a14_read' AND cmd='SELECT' AND roles=ARRAY['authenticated']::name[] AND qual LIKE '%object.get_authenticated%' AND qual NOT LIKE '%object.get_authenticated_info%' AND qual LIKE '%scc_evidence_access.allowed%')
 OR NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='scc-temp-evidence' AND public=false AND versioning_status='DISABLED' AND file_size_limit=524288 AND allowed_mime_types=ARRAY['image/jpeg']::text[] AND lifecycle_configuration IS NULL)
 OR (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>21
 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL)
 THEN RAISE EXCEPTION 'A14 exact read repair prerequisites changed'; END IF;
END $guard$;
ALTER POLICY scc_a14_read ON storage.objects TO authenticated USING (
 bucket_id='scc-temp-evidence' AND (
 (storage.allow_any_operation(ARRAY['storage.object.get_authenticated','object.get_authenticated','storage.object.get_authenticated_info','object.get_authenticated_info']) AND scc_evidence_access.allowed(name,'read'))
 OR (storage.allow_any_operation(ARRAY['storage.object.delete_many','object.delete_many']) AND scc_evidence_access.allowed(name,'delete'))));
SET LOCAL ROLE authenticated;
DO $check$ BEGIN
 PERFORM set_config('storage.operation','object.get_authenticated_info',true);
 IF NOT storage.allow_any_operation(ARRAY['storage.object.get_authenticated','object.get_authenticated','storage.object.get_authenticated_info','object.get_authenticated_info']) OR scc_evidence_access.allowed('a14/00000000-0000-4000-8000-000000000241/40000000-0000-4000-8000-000000000241.jpg','read') THEN RAISE EXCEPTION 'metadata operation/no-session boundary'; END IF;
 PERFORM set_config('storage.operation','object.list',true);
 IF storage.allow_any_operation(ARRAY['storage.object.get_authenticated','object.get_authenticated','storage.object.get_authenticated_info','object.get_authenticated_info']) THEN RAISE EXCEPTION 'list operation must remain denied'; END IF;
END $check$;
RESET ROLE;
COMMIT;
