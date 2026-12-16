import { monto } from '@/lib/tesoreria';

/** Total al pie de una tabla con montos en bolivianos y dólares: «Bs 84.300,00 · $us 1.200,00» (sin mezclar monedas). */
export function sumaPorMoneda<T>(filas: T[], moneda: (f: T) => 'BOB' | 'USD', valor: (f: T) => number): string {
  const t = { BOB: 0, USD: 0 };
  for (const f of filas) t[moneda(f)] += valor(f);
  const partes = (['BOB', 'USD'] as const).filter((m) => t[m] !== 0).map((m) => monto(Math.round(t[m] * 100) / 100, m));
  return partes.join(' · ') || '—';
}
