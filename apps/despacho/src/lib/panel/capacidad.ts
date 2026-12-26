/**
 * Panel gerencial · cuánta harina más entra en los silos y por cuánto tiempo (01.01). Es una cuenta con los libros, no una medición ni una orden de llenado.
 * Lo que un silo tiene de más nunca se resta del lugar de otro: esa harina está en alguna parte y se muestra aparte.
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import { estadoSilo, ultimaMedicion, type SiloExistencia } from '../existenciasSilos.ts';
import type { EnCurso } from './enCurso.ts';
import { saldosOcultos, type DatosInventario } from './inventario.ts';
import { cifra, kgCelda, num, suma, type CeldaTabla, type Tabla, type Tono } from './modelo.ts';

export interface SiloCapacidad {
  codigo: string; kg: number | null; capacidad: number | null; provisional: boolean; pct: number | null; /** Lugar que se puede usar. */ libre: number; exceso: number;
  medicion: string; /** Por qué su lugar no se cuenta. */ excluido: string | null; tono: Tono;
}
export interface Capacidad {
  silos: SiloCapacidad[]; libre: number; /** Lugar en silos que no se cuentan. */ aparte: number; exceso: number; registrada: number; capacidad: number; sinMedir: number; corte: string;
  /** Kilos por hora con que se simula: los mismos con que el ERP estima cada turno. */ ritmo: number | null; /** Capacidad cargada de la línea, sin ajustar. */ nominal: number | null;
  /** Harina del turno abierto que todavía no está en los libros. null: no hay o no se puede estimar. */ curso: EnCurso | null; /** Lugar que quedaría al anotarla. */ proyectado: number;
}
/** Ritmo con que el ERP estima la harina: capacidad cargada × factor de ajuste. Ninguno de los dos es una medición. Sin factor queda la capacidad. */
export function ritmoHarina(l: { capacidad_kg_h: number | null; harina?: { factor_en_uso: number | null } | null } | undefined, capacidad = num(l?.capacidad_kg_h)): { ritmo: number | null; nominal: number | null } {
  const f = num(l?.harina?.factor_en_uso);
  return { nominal: capacidad || null, ritmo: capacidad ? Math.round(capacidad * (f && f > 0 ? f : 1)) : null };
}
/** De dónde sale el ritmo, para ponerlo al lado de la cifra. */
export const textoRitmo = (ritmo: number, nominal: number | null): string => (nominal && nominal !== ritmo ? `capacidad nominal de ${cifra(nominal, 'kg')} con un factor configurable del ${cifra((ritmo / nominal) * 100, '%')}` : 'la capacidad nominal');
/** Lo que ya hizo el turno abierto, en una frase. */
export const textoCurso = (x: EnCurso): string => `El turno abierto lleva ${cifra(x.horas, 'h')} desde las ${fechaHoraBo(x.desde).slice(11)}: unos ${cifra(x.kg, 'kg')} que todavía no están en los libros${x.anotado ? `, aparte de los ${cifra(x.anotado, 'kg')} que ya anotó` : ''}.`;
/**
 * Tres cosas distintas que no se reemplazan: lo que dice la placa de las máquinas, lo que el ERP supone para estimar cada turno y lo que las máquinas hacen de verdad.
 * El factor se configura en el catálogo: no lo midió nadie.
 */
export function tablaRitmos(ritmo: number | null, nominal: number | null, real: { kg_h: number; como: string } | null = null): Tabla {
  const v = (x: number | null): CeldaTabla => (x ? { t: `${cifra(x, 'kg')} por hora`, v: x } : { t: 'Sin cargar', v: null });
  return { id: 'ritmos', titulo: 'Capacidad nominal, estimada y comprobada', columnas: [{ t: 'Capacidad' }, { t: 'Ritmo', der: true }, { t: 'De dónde sale' }], vacio: '', enlace: { t: 'Abrir catálogo', href: '/catalogos?pestana=lineas' }, filas: [
    [{ t: 'Nominal' }, v(nominal), { t: 'Suma de las máquinas, según el catálogo' }],
    [{ t: 'Estimada actual' }, v(ritmo), { t: ritmo && nominal && ritmo !== nominal ? `Nominal por un factor configurable del ${cifra((ritmo / nominal) * 100, '%')}. No es un rendimiento medido` : 'Igual a la nominal: no hay un factor cargado' }],
    [{ t: 'Real comprobada' }, real ? { ...v(real.kg_h), tono: 'bien' } : { t: 'Pendiente de medición', v: null, tono: 'atencion' }, { t: real?.como ?? 'Hace falta el horómetro en servicio y la harina pesada o contada en el mismo tramo' }],
  ] };
}
export type Llenado = { tipo: 'tiempo'; minutos: number } | { tipo: 'sin-neto' | 'sin-espacio' | 'revisar' };
/** Tiempo hasta llenar el espacio dado. Solo existe si entra más de lo que sale. */
export function llenado(libre: number, produccion: number, envasado: number): Llenado {
  if (![libre, produccion, envasado].every((x) => Number.isFinite(x) && x >= 0)) return { tipo: 'revisar' };
  if (produccion <= envasado) return { tipo: 'sin-neto' };
  return libre <= 0 ? { tipo: 'sin-espacio' } : { tipo: 'tiempo', minutos: Math.round((libre * 60) / (produccion - envasado)) };
}
export const textoLlenado = (x: Llenado): string => (x.tipo === 'tiempo' ? `${Math.floor(x.minutos / 60)} h ${x.minutos % 60} min` : x.tipo === 'sin-neto' ? 'Sin llenado neto' : x.tipo === 'sin-espacio' ? 'Sin espacio en libros' : 'Revise los valores');

const RETENIDO = ['retenido', 'rechazado', 'en_reproceso'];
/** El producto de la línea es el del silo en llenado y, si no se sabe, el que está en más silos. */
function productoDe(s: SiloExistencia[], enCurso: string | null | undefined): string | null {
  const n = new Map<string, number>();
  for (const x of s) if (x.producto) n.set(x.producto, (n.get(x.producto) ?? 0) + 1);
  return s.find((x) => x.id === enCurso)?.producto ?? [...n].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0]?.[0] ?? null;
}
/** null: no se puede mostrar (conteo a ciegas, sin lectura o sin silos). */
export function capacidadHarina(d: Pick<DatosInventario, 'silos' | 'cuenta'>, { ritmo, nominal }: { ritmo: number | null; nominal: number | null } = { ritmo: null, nominal: null }, curso: EnCurso | null = null): Capacidad | null {
  if (saldosOcultos(d) || !d.silos?.silos?.length) return null;
  const s = d.silos.silos, ahora = d.silos.calculado_en, producto = productoDe(s, d.silos.produccion_en_curso?.silo_id);
  const silos = s.map((x): SiloCapacidad => {
    const e = estadoSilo(x, s, ahora), kg = e.existencia === 'sin_informacion' ? null : num(x.saldo_kg), medida = ultimaMedicion(x), dias = medida ? Math.floor((Date.parse(ahora) - Date.parse(medida)) / 86_400_000) : null;
    const excluido = kg === null ? 'Sin información de su saldo' : !num(x.capacidad_kg) ? 'Sin capacidad cargada' : x.producto && producto && x.producto !== producto ? `Guarda ${x.producto.toLowerCase()}` : x.lotes?.some((l) => RETENIDO.includes(l.estado) && Number(l.saldo_kg) > 0) ? 'Tiene harina retenida por Calidad' : null;
    return { codigo: x.codigo, kg, capacidad: num(x.capacidad_kg), provisional: x.capacidad_tipo !== 'comprobada', pct: e.ocupacion_pct, libre: e.libre_kg ?? 0, exceso: e.exceso_kg, excluido,
      medicion: medida ? `${fechaBo(medida)}${dias! > 7 ? `, hace ${dias} días` : ''}` : 'Nunca se midió', tono: e.exceso_kg > 0 || e.capacidad === 'alcanzada' ? 'alerta' : e.capacidad === 'proximo' ? 'atencion' : 'neutro' };
  });
  const cuentan = silos.filter((x) => !x.excluido), libre = suma(cuentan.map((x) => x.libre));
  return { silos, libre, curso, proyectado: Math.max(0, libre - (curso?.kg ?? 0)), aparte: suma(silos.filter((x) => x.excluido).map((x) => x.libre)), exceso: suma(silos.map((x) => x.exceso)), registrada: suma(silos.map((x) => x.kg)), capacidad: suma(silos.map((x) => x.capacidad)),
    sinMedir: silos.filter((x) => x.medicion === 'Nunca se midió').length, corte: `Saldo al ${fechaHoraBo(ahora)}`, ritmo, nominal };
}
export const alLimite = (c: Capacidad | null) => c?.silos.filter((x) => x.tono === 'alerta') ?? [];

export function tablaCapacidad(c: Capacidad): Tabla {
  const horas = c.ritmo ? `Si entran ${cifra(c.ritmo, 'kg')} por hora, ${textoRitmo(c.ritmo, c.nominal)}, y no se envasa nada, ese espacio dura ${textoLlenado(llenado(c.proyectado, c.ritmo, 0))}. ` : '', curso = c.curso?.kg ? `${textoCurso(c.curso)} Al anotarla quedarían ${cifra(c.proyectado, 'kg')}${c.curso.kg > c.libre ? `, y ${cifra(c.curso.kg - c.libre, 'kg')} no tendrían lugar en libros` : ''}. ` : '';
  return {
    id: 'capacidad', titulo: 'Espacio de los silos de harina', nota: `Espacio teórico que se puede usar: ${cifra(c.libre, 'kg')}. ${curso}${horas}${c.exceso > 0 ? `Aparte, ${cifra(c.exceso, 'kg')} pasan la capacidad de su silo: no se descuentan de otro. ` : ''}Es una cuenta con los libros: hay que verificarla en planta antes de llenar.`,
    columnas: [{ t: 'Silo' }, { t: 'En libros', der: true }, { t: 'Capacidad', der: true }, { t: 'Ocupación', der: true }, { t: 'Espacio', der: true }, { t: 'Sobre su capacidad', der: true }, { t: 'Última medición' }, { t: 'Se cuenta' }],
    filas: c.silos.map((x) => [{ t: x.codigo }, kgCelda(x.kg), x.capacidad ? { t: `${cifra(x.capacidad, 'kg')}, ${x.provisional ? 'provisional' : 'comprobada'}`, v: x.capacidad } : kgCelda(null), x.pct === null ? { t: 'Sin dato', v: null } : { t: cifra(x.pct, '%'), v: Math.round(x.pct * 10) / 10, tono: x.tono },
      kgCelda(x.libre), { ...kgCelda(x.exceso), tono: x.exceso > 0 ? 'alerta' as const : undefined }, { t: x.medicion, tono: x.medicion === 'Nunca se midió' ? 'atencion' as const : undefined }, { t: x.excluido ? `No. ${x.excluido}` : 'Sí' }]),
    vacio: 'No hay silos de harina registrados.', enlace: { t: 'Abrir silos', href: '/produccion/silos/existencias' },
  };
}
