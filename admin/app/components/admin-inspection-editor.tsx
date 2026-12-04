'use client';

import { FormEvent, useRef, useState } from 'react';
import { Inspection, getInspectionDetail, updateAdminInspection, replaceAdminInspectionPhoto } from '@/lib/api';
import { fileTypeLabel } from '../lib/labels';

const slots = ['vehicle_photo', 'tech_passport', 'tech_passport_back', 'applicant_application', 'cylinder_label', 'gas_work_record', 'cylinder_work_record', 'gas_inspection_report', 'cylinder_inspection_report', 'certificate_document', 'photo'];
const secondSlots = ['cylinder_label_2', 'cylinder_work_record_2', 'cylinder_inspection_report_2', 'certificate_document_2'];
const day = (value?: string | null) => value?.slice(0, 10) ?? '';

export function AdminInspectionEditor({ inspection, token, onSaved, onCancel }: {
  inspection: Inspection; token: string; onSaved: (value: Inspection) => void; onCancel: () => void;
}) {
  const owner = inspection.vehicle?.owners?.[0];
  const car = inspection.vehicle;
  const cylinder = car?.cylinders?.[0];
  const [two, setTwo] = useState(inspection.usesTwoCylinders ?? false);
  const [kind, setKind] = useState(owner?.kind ?? 'individual');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [saved, setSaved] = useState('');
  const [current, setCurrent] = useState(inspection);
  const [slot, setSlot] = useState('vehicle_photo');
  const [file, setFile] = useState<File | null>(null);
  const fileInput = useRef<HTMLInputElement>(null);
  function field(name: string, label: string, value?: string | number | null, type = 'text', required = false) {
    return <label key={name}>{label}<input name={name} type={type} defaultValue={value ?? ''} required={required} step={type === 'number' ? 'any' : undefined} /></label>;
  }
  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const text = (key: string) => String(data.get(key) ?? '');
    const number = (key: string) => text(key).trim() ? Number(text(key)) : null;
    setBusy(true); setError(''); setSaved('');
    try {
      const result = await updateAdminInspection(token, inspection.id, {
        updatedAt: current.updatedAt, certificateNumber: text('certificateNumber'), inspectionDate: text('inspectionDate'),
        owner: { kind, fullName: text('fullName'), phone: text('phone'), iin: text('iin'), bin: text('bin'), address: text('ownerAddress') },
        vehicle: { vin: text('vin'), plateNumber: text('plateNumber'), make: text('make'), model: text('model'), year: number('year') },
        cylinder: { shape: text('shape'), serialNumber: text('serialNumber'), manufacturer: text('manufacturer'), volumeLiters: number('volumeLiters'), fuelType: text('fuelType'), reducerName: text('reducerName'), controlUnitName: text('controlUnitName'), producedAt: text('producedAt') },
        usesTwoCylinders: two, secondCylinderSerial: two ? text('secondCylinderSerial') : null,
        secondCylinder: two ? { shape: text('secondShape'), manufacturer: text('secondManufacturer'), volumeLiters: number('secondVolume'), producedAt: text('secondProducedAt') } : null,
        address: text('address'), lat: number('lat'), lng: number('lng'), notes: text('notes'), inspectorName: text('inspectorName'),
      });
      setCurrent(result); onSaved(result); setSaved('Изменения сохранены');
    } catch (e) { setError(e instanceof Error ? e.message : 'Не удалось сохранить изменения'); }
    finally { setBusy(false); }
  }
  async function upload() {
    if (!file) return;
    if (file.size > 12 * 1024 * 1024) { setError('Размер файла должен быть не больше 12 МБ'); return; }
    setBusy(true); setError(''); setSaved('');
    try {
      await replaceAdminInspectionPhoto(token, inspection.id, slot, file);
      const result = await getInspectionDetail(token, inspection.id);
      setCurrent(result); onSaved(result); setFile(null); if (fileInput.current) fileInput.current.value = ''; setSaved('Файл загружен. Остальные поля формы сохраните отдельной кнопкой.');
    } catch (e) { setError(e instanceof Error ? e.message : 'Не удалось загрузить файл'); }
    finally { setBusy(false); }
  }
  return <section className="detailPanel" aria-label="Редактирование инспекции">
    <h3>Редактирование инспекции {current.certificateNumber}</h3>
    <p>Статус и авторы инспекции сохраняются. Данные владельца, автомобиля и первого баллона общие для записей этого автомобиля.</p>
    {error && <p role="alert" className="error">{error}</p>}
    {saved && <p role="status">{saved}</p>}
    <form onSubmit={save}>
      <fieldset disabled={busy}>
        <legend>Свидетельство и место осмотра</legend>
        <div className="detailGrid">
          {field('certificateNumber', 'Номер свидетельства', inspection.certificateNumber, 'text', true)}
          {field('inspectionDate', 'Дата инспекции', day(cylinder?.inspectedAt) || day(inspection.createdAt), 'date', true)}
          {field('address', 'Адрес места инспекции', inspection.address, 'text', true)}
          {field('lat', 'Широта', inspection.lat, 'number')}{field('lng', 'Долгота', inspection.lng, 'number')}
          {field('inspectorName', 'Имя инспектора в документе', inspection.inspectorName)}
          {field('notes', 'Примечание', inspection.notes)}
        </div>
        <h4>Владелец</h4><div className="detailGrid">
          <label>Тип владельца<select value={kind} onChange={e => setKind(e.target.value)}><option value="individual">Физическое лицо</option><option value="legal_entity">Юридическое лицо</option></select></label>
          {field('fullName', 'ФИО / наименование', owner?.fullName, 'text', true)}
          {field('phone', 'Телефон', owner?.phone)}
          {kind === 'legal_entity' ? field('bin', 'БИН', owner?.bin, 'text', true) : field('iin', 'ИИН', owner?.iin)}
          {field('ownerAddress', 'Адрес владельца', owner?.address, 'text', true)}
        </div>
        <h4>Автомобиль</h4><div className="detailGrid">
          {field('vin', 'VIN', car?.vin, 'text', true)}{field('plateNumber', 'Госномер', car?.plateNumber, 'text', true)}
          {field('make', 'Марка', car?.make)}{field('model', 'Модель', car?.model)}{field('year', 'Год', car?.year, 'number')}
        </div>
        <h4>Первый баллон</h4><div className="detailGrid">
          <label>Форма<select name="shape" defaultValue={cylinder?.shape ?? ''} required><option value="">Выберите форму</option><option>Тороидальный</option><option>Цилиндрический</option></select></label>
          {field('serialNumber', 'Серийный номер', cylinder?.serialNumber, 'text', true)}
          {field('manufacturer', 'Производитель', cylinder?.manufacturer)}{field('volumeLiters', 'Объем, л', cylinder?.volumeLiters, 'number', true)}
          <label>Газ<select name="fuelType" defaultValue={cylinder?.fuelType ?? ''} required><option value="">Выберите газ</option><option>СНГ</option><option>КПГ</option></select></label>
          {field('producedAt', 'Дата выпуска', day(cylinder?.producedAt), 'date')}
          {field('reducerName', 'Редуктор', cylinder?.reducerName, 'text', true)}{field('controlUnitName', 'ЭБУ', cylinder?.controlUnitName, 'text', true)}
        </div>
        <label><input type="checkbox" checked={two} onChange={e => setTwo(e.target.checked)} /> Два баллона</label>
        {two && <><h4>Второй баллон</h4><div className="detailGrid">
          {field('secondCylinderSerial', 'Серийный номер', inspection.secondCylinderSerial, 'text', true)}
          {field('secondManufacturer', 'Производитель', inspection.secondCylinderManufacturer, 'text', true)}
          {field('secondVolume', 'Объем, л', inspection.secondCylinderVolumeLiters, 'number', true)}
          <label>Форма<select name="secondShape" defaultValue={inspection.secondCylinderShape ?? ''} required><option value="">Выберите форму</option><option>Тороидальный</option><option>Цилиндрический</option></select></label>
          {field('secondProducedAt', 'Дата выпуска', day(inspection.secondCylinderProducedAt), 'date', true)}
        </div></>}
        <button type="submit">{busy ? 'Сохранение…' : 'Сохранить изменения'}</button>
        <button type="button" className="ghostButton" onClick={onCancel}>Закрыть редактирование</button>
      </fieldset>
    </form>
    <h4>Загрузить / заменить фото или документ</h4>
    <p>Замена обновит все вложения выбранного типа. Старые оригиналы сохранятся на сервере в истории действий. Для второго баллона сначала сохраните его данные.</p>
    <fieldset disabled={busy}>
      <label>Тип файла<select aria-label="Тип файла" value={slot} onChange={e => setSlot(e.target.value)}>{[...slots, ...(current.usesTwoCylinders ? secondSlots : [])].map(type => <option key={type} value={type}>{fileTypeLabel(type)}</option>)}</select></label>
      <input ref={fileInput} type="file" accept="image/*,application/pdf" onChange={e => setFile(e.target.files?.[0] ?? null)} aria-label="Новый файл" />
      <button type="button" disabled={!file} onClick={upload}>Загрузить файл</button>
    </fieldset>
  </section>;
}
