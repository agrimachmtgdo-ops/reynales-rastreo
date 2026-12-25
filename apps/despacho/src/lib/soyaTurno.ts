import { kgTexto } from './turnos.ts';

/** De qué silos salió la soya de un turno estimado (turno_soya_ver). */
export interface SoyaTurno {
  aplica: boolean; puede?: boolean; calculada_kg?: number; /** Silo indicado por el jefe o, si no indicó, el de la línea. */ silo?: string;
  indicado?: { nota: string; registrado_en: string } | null;
  salidas?: { silo: string; kg: number; calculada: boolean; siguio: boolean }[];
  faltante_kg?: number | null;
  opciones?: { id: string; codigo: string; saldo_kg: number; actual: boolean }[];
}

/** «1.000 kg de A y 7.505 kg de B». Con el turno abierto todavía no salió nada: dice de dónde saldrá. */
export function textoSoya(v: SoyaTurno | null | undefined, kg: number, siloLinea: string | null): string | null {
  const s = (v?.salidas ?? []).filter((x) => Number(x.kg) > 0);
  if (s.length) return s.map((x) => `${kgTexto(Number(x.kg))} de ${x.silo}`).join(' y ');
  return kg > 0 ? `${kgTexto(kg)} de ${v?.silo ?? siloLinea ?? 'el silo de la línea'}` : null;
}

/** Lo que el jefe tiene que saber en una línea. */
export function estadoSoya(v: SoyaTurno): { tono: 'oro' | 'verde'; texto: string } {
  const falta = Number(v.faltante_kg ?? 0);
  if (falta > 0) return { tono: 'oro', texto: `Faltan ${kgTexto(falta)} de soya: ningún silo los tiene en libros. Revise si falta registrar una recepción.` };
  const siguio = (v.salidas ?? []).filter((x) => x.siguio);
  if (siguio.length) return { tono: 'oro', texto: `${v.silo} quedó sin saldo y el cálculo siguió en ${siguio.map((x) => x.silo).join(' y ')}. Confirme de qué silo salió.` };
  if (v.indicado) return { tono: 'verde', texto: `Salió de ${v.silo}, según lo indicado.` };
  return { tono: 'verde', texto: `Sale de ${v.silo}, el silo de la línea. Si fue otro, indíquelo aquí.` };
}

/** Lee el formulario. «Una parte» sin kilos es un dato que falta, nunca toda la soya ni cero. */
export function leerSoya(alcance: string, silo: string, kg: number | null, nota: string): { ok: true; kg: number | null } | { ok: false; mensaje: string; campo: string } {
  if (!silo) return { ok: false, mensaje: 'Elija el silo de donde salió la soya.', campo: 'silo' };
  if (alcance !== 'toda' && alcance !== 'parte') return { ok: false, mensaje: 'Indique si salió toda la soya de ese silo o solo una parte.', campo: 'alcance' };
  if (alcance === 'parte' && (kg == null || !Number.isFinite(kg) || kg <= 0)) return { ok: false, mensaje: 'Escriba los kilos que salieron de ese silo.', campo: 'kg' };
  if (nota.trim().length < 5) return { ok: false, mensaje: 'Escriba cómo se sabe que salió de ese silo.', campo: 'nota' };
  return { ok: true, kg: alcance === 'parte' ? kg : null };
}
