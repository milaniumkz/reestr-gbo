import { BadRequestException } from "@nestjs/common";

type Point = { latitude: number; longitude: number };
export function validPoint(value: unknown): value is Point {
  const p = value as Point | null;
  return !!p && Number.isFinite(p.latitude) && Math.abs(p.latitude) <= 90 &&
    Number.isFinite(p.longitude) && Math.abs(p.longitude) <= 180;
}

export function checkRadius(record: {lat: number | null; lng: number | null}, finish: unknown) {
  const start = {latitude: record.lat, longitude: record.lng};
  if (!validPoint(start)) throw new BadRequestException("Нет координат начала инспекции. Откройте черновик с разрешённой геолокацией.");
  if (!validPoint(finish)) throw new BadRequestException("Нет координат завершения. Сохраните черновик, обновите приложение и разрешите геолокацию.");
  const rad = Math.PI / 180;
  const a = Math.sin((finish.latitude - start.latitude) * rad / 2) ** 2 +
    Math.cos(start.latitude * rad) * Math.cos(finish.latitude * rad) *
    Math.sin((finish.longitude - start.longitude) * rad / 2) ** 2;
  const meters = 2 * 6371008.8 * Math.asin(Math.sqrt(Math.min(1, a)));
  // Allow floating-point noise at the exact boundary only.
  if (meters > 1000 + 1e-7) {
    throw new BadRequestException(`До места начала инспекции ${Math.ceil(meters - 1e-7)} м. Вернитесь в радиус 1 000 м и повторите отправку.`);
  }
  return {start, finish: {latitude: finish.latitude, longitude: finish.longitude}, meters};
}
