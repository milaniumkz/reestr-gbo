\set ON_ERROR_STOP on
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='8s';
-- Only files belonging to an already-issued, approved inspection are projected.
-- No source document names or object paths are returned to the browser.
CREATE VIEW ersi_review.issued_media_v3 WITH (security_barrier=true) AS
WITH eligible AS (
 SELECT c.id,c."inspectionId",c."pdfObjectKey",i."usesTwoCylinders",i."secondCylinderSerial",
   left(encode(sha256(convert_to(s.value||':cert:'||c.id,'UTF8')),'hex'),32) AS cert_ref,s.value AS seed
 FROM public."Certificate" c
 JOIN public."Inspection" i ON i.id=c."inspectionId" AND i."organizationId"=c."organizationId"
 CROSS JOIN ersi_review.workspace_secret_v2 s
 WHERE c.status='active' AND i.status='approved' AND c."issuedAt" IS NOT NULL
),
uploads AS (
 -- Keep each distinct scan in a certificate slot, coalescing exact duplicates only.
 SELECT DISTINCT ON (e.id,p.type,COALESCE(p."cylinderSerial",''),COALESCE(NULLIF(p.checksum,''),p."objectKey"))
   e.id,e.cert_ref,e.seed,
   CASE WHEN p.type='certificate_document_2' THEN 'scan-secondary' ELSE 'scan-primary' END AS kind,
   p."objectKey" AS object_key
 FROM eligible e JOIN public."InspectionPhoto" p ON p."inspectionId"=e."inspectionId"
 WHERE p.type IN ('certificate_document','certificate_document_2')
   AND (p.type<>'certificate_document_2' OR (e."usesTwoCylinders" AND e."secondCylinderSerial" IS NOT NULL AND p."cylinderSerial"=e."secondCylinderSerial"))
   AND p."objectKey" ~ ('^inspections/'||e."inspectionId"||'/'||p.type||'(-rotated)?-[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}[.](pdf|jpe?g|jpe|jfif|png|webp|gif|bin)$')
   AND e."inspectionId" ~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 ORDER BY e.id,p.type,COALESCE(p."cylinderSerial",''),COALESCE(NULLIF(p.checksum,''),p."objectKey"),p."createdAt" DESC,p.id DESC
),
candidates AS (
 SELECT e.cert_ref,e.seed,'issued-pdf'::text AS kind,e."pdfObjectKey" AS object_key
 FROM eligible e WHERE e."pdfObjectKey"='certificates/'||e.id||'.pdf'
   AND e.id ~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 UNION ALL SELECT u.cert_ref,u.seed,u.kind,u.object_key FROM uploads u
)
SELECT c.cert_ref,left(encode(sha256(convert_to(c.seed||':issued-media:'||c.cert_ref||':'||c.object_key,'UTF8')),'hex'),32) AS media_ref,
 c.kind,c.object_key,s."contentType" AS mime,s."sizeBytes" AS size_bytes,s.bucket
FROM candidates c JOIN public."StorageObject" s ON s."objectKey"=c.object_key
WHERE s."sizeBytes" BETWEEN 1 AND 26214400
 AND ((c.object_key ~ '[.]pdf$' AND s."contentType"='application/pdf')
   OR (c.object_key ~ '[.](jpe?g|jpe|jfif)$' AND s."contentType"='image/jpeg')
   OR (c.object_key ~ '[.]png$' AND s."contentType"='image/png')
   OR (c.object_key ~ '[.]webp$' AND s."contentType"='image/webp')
   OR (c.object_key ~ '[.]gif$' AND s."contentType"='image/gif')
   OR (c.kind<>'issued-pdf' AND c.object_key ~ '[.]bin$' AND s."contentType" IN ('application/pdf','image/jpeg','image/png','image/webp','image/gif')));
REVOKE ALL ON ersi_review.issued_media_v3 FROM PUBLIC;
GRANT SELECT ON ersi_review.issued_media_v3 TO ersi_reviewer_reader;
DO $$ BEGIN
 IF has_table_privilege('ersi_reviewer_reader','ersi_review.issued_media_v3','INSERT,UPDATE,DELETE') OR has_table_privilege('ersi_reviewer_reader','public."StorageObject"','SELECT') THEN
   RAISE EXCEPTION 'Storage or write permissions exceed the approved scope';
 END IF;
END $$;
COMMIT;
