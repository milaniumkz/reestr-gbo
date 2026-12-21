\set ON_ERROR_STOP on
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='8s';
CREATE TABLE ersi_review.workspace_secret_v2 (value text NOT NULL CHECK(length(value)>32));
REVOKE ALL ON ersi_review.workspace_secret_v2 FROM PUBLIC, ersi_reviewer_reader;
INSERT INTO ersi_review.workspace_secret_v2 VALUES (gen_random_uuid()::text||gen_random_uuid()::text);

CREATE VIEW ersi_review.workspace_v2 WITH (security_barrier=true) AS
WITH salt AS (SELECT value AS salt FROM ersi_review.workspace_secret_v2),
organizations AS (
  SELECT o.id, o."createdAt", o.type,
    left(encode(sha256(convert_to(s.salt||':org:'||o.id,'UTF8')),'hex'),32) AS ref,
    CASE WHEN o.status='active' THEN 'active' ELSE 'inactive' END AS status,
    CASE WHEN o.region IN ('Астана','Алматы','Шымкент','Павлодарская область','Акмолинская область','Актюбинская область','Алматинская область','Атырауская область','Западно-Казахстанская область','Жамбылская область','Карагандинская область','Костанайская область','Кызылординская область','Мангистауская область','Северо-Казахстанская область','Туркестанская область','Восточно-Казахстанская область','Область Абай','Область Жетісу','Область Ұлытау') THEN o.region ELSE 'Не указан' END AS region,
    CASE WHEN o."accreditationValidUntil" IS NULL THEN 'Не указана'
      WHEN o."accreditationValidFrom">CURRENT_DATE THEN 'Ещё не действует'
      WHEN o."accreditationValidUntil"<CURRENT_DATE THEN 'Истекла' ELSE 'Действует' END AS accreditation
  FROM public."Organization" o CROSS JOIN salt s
), organization_cards AS (
  SELECT
    CASE WHEN o.type IN ('government','nca') THEN 'authorities' WHEN o.type IN ('installer','installation','installation_org') THEN 'installers' ELSE 'organizations' END AS dataset,
    o.ref,o.ref AS org,'ORG-'||upper(substr(o.ref,1,10)) AS code,'ORG-'||upper(substr(o.ref,1,10)) AS org_code,o.status,
    CASE WHEN o.type IN ('government','nca') THEN 'Контрольный орган' WHEN o.type IN ('installer','installation','installation_org') THEN 'Установщик' ELSE 'Инспекционный орган' END AS label,
    o.region AS summary,
    jsonb_build_array(jsonb_build_array('Регион',o.region),jsonb_build_array('Аккредитация',o.accreditation)) AS details,
    ''::text AS link, extract(epoch from o."createdAt")::bigint AS sort
  FROM organizations o
), inspection_cards AS (
  SELECT 'inspections'::text AS dataset,
    left(encode(sha256(convert_to(s.salt||':inspection:'||i.id,'UTF8')),'hex'),32) AS ref,
    o.ref AS org,
    'ORG-'||upper(substr(o.ref,1,10)) AS org_code,
    CASE i.status WHEN 'draft' THEN 'draft' WHEN 'submitted' THEN 'submitted'
      WHEN 'quality_approved' THEN 'quality-approved' WHEN 'approved' THEN 'approved'
      WHEN 'rejected' THEN 'rejected' ELSE 'other' END AS status,
    'Инспекция ГБО'::text AS label,
    CASE WHEN i."usesTwoCylinders" THEN 'Два баллона' ELSE 'Один баллон' END AS summary,
    jsonb_build_array(
      jsonb_build_array('Организация','ORG-'||upper(substr(o.ref,1,10))),
      jsonb_build_array('Оборудование',CASE WHEN i."usesTwoCylinders" THEN 'Два баллона' ELSE 'Один баллон' END),
      jsonb_build_array('Отправка в отдел качества',CASE WHEN i."submittedAt" IS NOT NULL THEN 'Отправлена' ELSE 'Нет отметки' END),
      jsonb_build_array('Проверка качества',CASE WHEN i."qualityConfirmedAt" IS NOT NULL THEN 'Подтверждена' WHEN i."qualityReviewStartedAt" IS NOT NULL THEN 'Начата' ELSE 'Нет отметки' END),
      jsonb_build_array('Основной документ',CASE WHEN i."qualityDocumentUploadedAt" IS NOT NULL THEN 'Загружен, оригинал закрыт' ELSE 'Нет отметки' END),
      jsonb_build_array('Документ второго баллона',CASE WHEN NOT i."usesTwoCylinders" THEN 'Не требуется' WHEN i."secondQualityDocumentUploadedAt" IS NOT NULL THEN 'Загружен, оригинал закрыт' ELSE 'Нет отметки' END),
      jsonb_build_array('Утверждение руководителем',CASE WHEN i."approvedAt" IS NOT NULL THEN 'Утверждена' ELSE 'Нет отметки' END),
      jsonb_build_array('Свидетельство',CASE WHEN c.id IS NOT NULL THEN 'Связано с инспекцией' ELSE 'Не выпущено' END)
    ) AS details,
    COALESCE(left(encode(sha256(convert_to(s.salt||':cert:'||c.id,'UTF8')),'hex'),32),'') AS link,
    extract(epoch from i."createdAt")::bigint AS sort
  FROM public."Inspection" i JOIN organizations o ON o.id=i."organizationId" CROSS JOIN salt s
    LEFT JOIN public."Certificate" c ON c."inspectionId"=i.id AND c."organizationId"=i."organizationId"
), certificate_cards AS (
  SELECT 'certificates'::text AS dataset,
    left(encode(sha256(convert_to(s.salt||':cert:'||c.id,'UTF8')),'hex'),32) AS ref,
    o.ref AS org,
    'ORG-'||upper(substr(o.ref,1,10)) AS org_code,
    CASE WHEN c.status IN ('revoked','cancelled') THEN 'revoked'
      WHEN c."validUntil"<CURRENT_DATE THEN 'expired'
      WHEN c.status='active' THEN 'active' ELSE 'other' END AS status,
    'Свидетельство ГБО'::text AS label,
    CASE WHEN c."validUntil">=CURRENT_DATE AND c.status='active' THEN 'Срок не истёк' ELSE 'Не действует или требует проверки статуса' END AS summary,
    jsonb_build_array(jsonb_build_array('Организация','ORG-'||upper(substr(o.ref,1,10))),
      jsonb_build_array('Срок',CASE WHEN c."validUntil"<CURRENT_DATE THEN 'Истёк' ELSE 'Не истёк' END),
      jsonb_build_array('Месяц выдачи',to_char(c."issuedAt",'YYYY-MM')),
      jsonb_build_array('Месяц окончания',to_char(c."validUntil",'YYYY-MM')),
      jsonb_build_array('Оборудование',CASE WHEN i."usesTwoCylinders" THEN 'Два баллона' ELSE 'Режим одного баллона' END),
      jsonb_build_array('Контроль качества',CASE WHEN i."qualityConfirmedAt" IS NULL THEN 'Нет отметки' ELSE 'Подтверждён' END),
      jsonb_build_array('Руководитель',CASE WHEN i."approvedAt" IS NULL THEN 'Нет отметки' ELSE 'Утверждено' END),
      jsonb_build_array('Связь с инспекцией','Есть'),
      jsonb_build_array('Оригинал, QR и номер','Закрыты в режиме проверки')) AS details,
    ''::text AS link, extract(epoch from c."issuedAt")::bigint AS sort
  FROM public."Certificate" c JOIN organizations o ON o.id=c."organizationId"
    JOIN public."Inspection" i ON i.id=c."inspectionId" AND i."organizationId"=c."organizationId" CROSS JOIN salt s
), catalog AS (
  SELECT 'banners'::text AS dataset,b.id,
    CASE WHEN b."isActive" AND (b."startsAt" IS NULL OR b."startsAt"<=now())
      AND (b."endsAt" IS NULL OR b."endsAt">=now()) AND char_length(btrim(b.title)) BETWEEN 1 AND 240
      AND b.title !~* '(@|https?://|[+]?[78][[:space:]()-]*[0-9]{3}[[:space:]()-]*[0-9]{3}[[:space:]()-]*[0-9]{2}[[:space:]()-]*[0-9]{2}|[0-9]{12})'
      THEN btrim(b.title) ELSE 'Баннер' END AS label,
    CASE WHEN b."isActive" THEN 'enabled' ELSE 'disabled' END AS status,
    CASE WHEN b."startsAt">now() THEN 'Запланирован'
      WHEN b."endsAt"<now() THEN 'Период закончился' ELSE 'Показ по расписанию' END AS summary,b."createdAt"
    FROM public."Banner" b
  UNION ALL SELECT 'equipment',e.id,
    CASE WHEN e.type IN ('reducer','control_unit','cylinder_manufacturer') AND char_length(btrim(e.name)) BETWEEN 1 AND 240
      AND e.name !~* '(@|https?://|[+]?[78][[:space:]()-]*[0-9]{3}[[:space:]()-]*[0-9]{3}[[:space:]()-]*[0-9]{2}[[:space:]()-]*[0-9]{2}|[0-9]{12})'
      THEN btrim(e.name) ELSE 'Позиция оборудования' END,
    CASE WHEN e."isActive" THEN 'enabled' ELSE 'disabled' END,
    CASE e.type WHEN 'reducer' THEN 'Редуктор' WHEN 'control_unit' THEN 'Блок управления' WHEN 'cylinder_manufacturer' THEN 'Производитель баллона' ELSE 'Другая категория' END,e."createdAt"
    FROM public."GboEquipmentItem" e
  UNION ALL SELECT 'laws',l.id,
    CASE WHEN l."isActive" AND char_length(btrim(l.title)) BETWEEN 1 AND 240
      AND l.title !~* '(@|https?://|[+]?[78][[:space:]()-]*[0-9]{3}[[:space:]()-]*[0-9]{3}[[:space:]()-]*[0-9]{2}[[:space:]()-]*[0-9]{2}|[0-9]{12})'
      THEN btrim(l.title) ELSE 'Правовой документ' END,
    CASE WHEN l."isActive" THEN 'enabled' ELSE 'disabled' END,
    'Карточка публикации',l."createdAt" FROM public."LegalDocument" l
  UNION ALL SELECT 'imports',j.id,'Пакет импорта',
    CASE WHEN j."finishedAt" IS NULL THEN 'pending' WHEN j."errorCount">0 THEN 'failed' ELSE 'done' END,
    format('Добавлено: %s · обновлено: %s · пропущено: %s · ошибок: %s',j."createdCount",j."updatedCount",j."skippedCount",j."errorCount"),j."createdAt"
    FROM public."CertificateImportJob" j
  UNION ALL SELECT 'checks',p.id,'Проверка свидетельства',CASE WHEN p.found THEN 'active' ELSE 'inactive' END,
    CASE WHEN p.found THEN 'Свидетельство найдено' ELSE 'Свидетельство не найдено' END,p."createdAt" FROM public."PublicCertificateCheck" p
  UNION ALL SELECT 'notifications',n.id,'Системное уведомление',CASE WHEN n."readAt" IS NULL THEN 'pending' ELSE 'done' END,
    CASE WHEN n."readAt" IS NULL THEN 'Не прочитано' ELSE 'Прочитано' END,n."createdAt" FROM public."Notification" n
  UNION ALL SELECT 'audit',a.id,'Событие журнала','metric',
    CASE WHEN a.entity IN ('inspection','Inspection') THEN 'Инспекции' WHEN a.entity IN ('certificate','Certificate') THEN 'Свидетельства'
      WHEN a.entity IN ('organization','Organization') THEN 'Организации' WHEN a.entity IN ('auth','session','Auth','Session') THEN 'Вход и сеансы'
      ELSE 'Другое системное событие' END,a."createdAt" FROM public."AuditLog" a
), catalog_cards AS (
  SELECT c.dataset,left(encode(sha256(convert_to(s.salt||':'||c.dataset||':'||c.id,'UTF8')),'hex'),32) AS ref,
    ''::text AS org,''::text AS org_code,c.status,c.label,c.summary,
    jsonb_build_array(jsonb_build_array('Название',c.label),jsonb_build_array('Сведения',c.summary),jsonb_build_array('Исходные файлы и ссылки','Недоступны проверяющему')) AS details,
    ''::text AS link,extract(epoch from c."createdAt")::bigint AS sort FROM catalog c CROSS JOIN salt s
), measurements AS (
  SELECT 'dashboard'::text AS dataset,'orgs'::text AS key,'Организации'::text AS label,count(*)::text AS value FROM public."Organization"
  UNION ALL SELECT 'dashboard','inspections','Инспекции ГБО',count(*)::text FROM public."Inspection"
  UNION ALL SELECT 'dashboard','documents','Свидетельства',count(*)::text FROM public."Certificate"
  UNION ALL SELECT 'dashboard','quality','На контроле качества',count(*)::text FROM public."Inspection" WHERE status='submitted'
  UNION ALL SELECT 'dashboard','drafts','Локальные черновики организации',count(*)::text FROM public."InspectionDraft"
  UNION ALL SELECT 'users','members','Учётные записи системы',count(*)::text FROM public."User"
  UNION ALL SELECT 'users','inspectors','Роль инспекционного органа',count(*)::text FROM public."UserRole" WHERE role='inspection_org'
  UNION ALL SELECT 'users','government','Роли контроля',count(*)::text FROM public."UserRole" WHERE role IN ('government','nca')
  UNION ALL SELECT 'users','administrators','Роль администратора',count(*)::text FROM public."UserRole" WHERE role='super_admin'
  UNION ALL SELECT 'checks','found','Свидетельство найдено',count(*)::text FROM public."PublicCertificateCheck" WHERE found
  UNION ALL SELECT 'checks','absent','Свидетельство не найдено',count(*)::text FROM public."PublicCertificateCheck" WHERE NOT found
  UNION ALL SELECT 'notifications','read','Прочитано',count(*)::text FROM public."Notification" WHERE "readAt" IS NOT NULL
  UNION ALL SELECT 'notifications','unread','Не прочитано',count(*)::text FROM public."Notification" WHERE "readAt" IS NULL
  UNION ALL SELECT 'audit','events','Зафиксировано событий',count(*)::text FROM public."AuditLog"
  UNION ALL SELECT 'blocks','active','Заблокированные учётные записи',count(*)::text FROM public."User" WHERE "isBlocked"
)
SELECT dataset,ref,org,code,org_code,status,label,summary,details,link,sort FROM organization_cards
UNION ALL SELECT dataset,ref,org,'INS-'||upper(substr(ref,1,10)),org_code,status,label,summary,details,link,sort FROM inspection_cards
UNION ALL SELECT dataset,ref,org,'CRT-'||upper(substr(ref,1,10)),org_code,status,label,summary,details,link,sort FROM certificate_cards
UNION ALL SELECT dataset,ref,org,'CAT-'||upper(substr(ref,1,10)),org_code,status,label,summary,details,link,sort FROM catalog_cards
UNION ALL SELECT m.dataset,left(encode(sha256(convert_to(s.salt||':metric:'||m.dataset||':'||m.key,'UTF8')),'hex'),32),'',
  'SUM-'||upper(substr(encode(sha256(convert_to(s.salt||':metric:'||m.dataset||':'||m.key,'UTF8')),'hex'),1,10)),
  '','metric',m.label,m.value,jsonb_build_array(jsonb_build_array(m.label,m.value),jsonb_build_array('Имена, номера и источники','Скрыты')),'',0
  FROM measurements m CROSS JOIN salt s;
REVOKE ALL ON ersi_review.workspace_v2 FROM PUBLIC;
GRANT SELECT ON ersi_review.workspace_v2 TO ersi_reviewer_reader;
-- Avoid compilation overhead on the small, bounded read queries; no global setting changes.
ALTER ROLE ersi_reviewer_reader SET jit=off;
DO $$ BEGIN
  IF has_table_privilege('ersi_reviewer_reader','ersi_review.workspace_secret_v2','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
     OR has_table_privilege('ersi_reviewer_reader','ersi_review.workspace_v2','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
    RAISE EXCEPTION 'Reviewer grants are broader than a SELECT on the workspace projection';
  END IF;
END $$;
COMMIT;
