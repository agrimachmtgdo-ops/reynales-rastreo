/**
 * Panel gerencial · por qué el Tablero y Cumplimiento del plan no dan la misma producción (01.02). El Tablero suma lo que anotaron los turnos; Cumplimiento suma
 * lotes. Aquí se explica la diferencia por causa, lote por lote, y lo que ninguna causa explica queda a la vista como residual. No elige una cifra ni ajusta nada.
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import type { Cumplimiento } from '../planAprobado.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import { balanceDe, consumoCircular, type EventoBalance } from './balance.ts';
import { cifra, kgCelda, kgExacto, num, suma, type CeldaTabla, type Tabla } from './modelo.ts';
import type { TurnoPanel } from './produccion.ts';

/** Lote de producción que nadie asoció a un turno. `ajustes`: correcciones de saldo posteriores, que ninguna de las dos pantallas cuenta. */
export interface LoteSinTurno { codigo: string; producto: string; linea_id: string | null; fecha: string; kg: number; registrado: string | null; ajustes: number }
/** Producto que ya existía cuando el ERP empezó a llevar los lotes: es una existencia de partida, no producción. */
export interface LoteInicial { codigo: string; producto: string; linea_id: string | null; fecha: string; kg: number }
export type ClaseCausa = 'sin-turno' | 'directo' | 'turno';
export interface Causa { clase: ClaseCausa; t: string; kg: number; detalle: string }
export interface Conciliacion {
  linea_id: string; linea: string; tablero: number; cumplimiento: number; diferencia: number; causas: Causa[]; /** Lo que ninguna causa explica. */ residual: number;
  /** Lo del día de planta en curso, que las dos cifras incluyen. */ hoy: number; cerrados: number; lotes: LoteSinTurno[] | null; turnos: Causa[];
}
const redondo = (v: number) => Math.round(v * 10) / 10 || 0;
const lista = (xs: string[]) => (xs.length <= 3 ? xs.join(', ') : `${xs.slice(0, 3).join(', ')} y ${xs.length - 3} más`);
const kilosTurno = (t: TurnoPanel) => num(t.estimado ? t.llenado_kg : t.envasado_kg) ?? 0;

/** null: faltan lecturas; no se concilia con la mitad de los datos. */
export function conciliar(l: ResumenLinea, d: { cumplimiento: Cumplimiento | null; turnos: TurnoPanel[]; eventos?: EventoBalance[] | null; lotes: LoteSinTurno[] | null }, dia: string): Conciliacion | null {
  const c = d.cumplimiento, eventos = d.eventos;
  if (!c || !eventos) return null;
  const dias = c.dias.filter((x) => x.linea_id === l.linea_id), suyos = d.turnos.filter((t) => t.linea_id === l.linea_id), real = new Map(c.turnos.filter((t) => t.linea_id === l.linea_id).map((t) => [t.id, num(t.real_kg) ?? 0]));
  const tablero = num(l.produccion_kg) ?? 0, cumplimiento = suma(dias.map((x) => num(x.real_kg))), lotes = d.lotes?.filter((x) => x.linea_id === l.linea_id) ?? null;
  // Por turno: primero lo envasado sin pasar por silo, que Cumplimiento suma y el Tablero no; el resto es una diferencia propia de ese turno.
  const porTurno = suyos.map((t) => { const dif = (real.get(t.id) ?? 0) - kilosTurno(t), directo = t.estimado ? Math.min(Math.max(0, dif), balanceDe([t], eventos, true).directo) : 0; return { t, directo, otro: redondo(dif - directo) }; });
  const directos = porTurno.filter((x) => x.directo > 0), otros = porTurno.filter((x) => x.otro !== 0), nombre = (t: TurnoPanel) => `${fechaBo(t.fecha)}${t.turno ? ` ${t.turno.toLowerCase()}` : ''}`;
  const sinTurno = lotes ? suma(lotes.map((x) => x.kg)) : cumplimiento - suma([...real.values()]);
  const causas: Causa[] = [
    ...(sinTurno ? [{ clase: 'sin-turno' as const, t: 'Producción histórica sin respaldo de turno', kg: redondo(sinTurno), detalle: lotes ? lista(lotes.map((x) => x.codigo)) : 'No se pudo leer la lista de lotes: sale de restar los turnos' }] : []),
    ...(directos.length ? [{ clase: 'directo' as const, t: 'Envasado directo, sin pasar por silo', kg: redondo(suma(directos.map((x) => x.directo))), detalle: lista(directos.map((x) => nombre(x.t))) }] : []),
    ...(otros.length ? [{ clase: 'turno' as const, t: 'Turnos con otra cantidad en sus lotes', kg: redondo(suma(otros.map((x) => x.otro))), detalle: lista(otros.map((x) => nombre(x.t))) }] : []),
  ];
  const diferencia = redondo(cumplimiento - tablero), hoy = suma(dias.filter((x) => x.fecha >= dia).map((x) => num(x.real_kg)));
  return { linea_id: l.linea_id, linea: l.linea, tablero, cumplimiento, diferencia, causas, residual: redondo(diferencia - suma(causas.map((x) => x.kg))), hoy, cerrados: redondo(cumplimiento - hoy), lotes,
    turnos: otros.map((x) => ({ clase: 'turno', t: nombre(x.t), kg: x.otro, detalle: 'Sus lotes no suman lo que anotó el turno' })) };
}

export function tablaConciliacion(x: Conciliacion): Tabla {
  const f = (t: string, kg: number, detalle: string, tono?: CeldaTabla['tono']): CeldaTabla[] => [{ t }, { ...kgExacto(kg), tono }, { t: detalle }];
  return {
    id: `conciliacion-${x.linea_id}`, titulo: `Por qué hay dos cifras, ${x.linea.toLowerCase()}`, nota: 'Mismo período, misma zona horaria y mismo día de planta en las dos cifras. Explicar la diferencia no dice cuál es la correcta: eso lo decide Gerencia. Aquí no se corrige ningún registro.',
    columnas: [{ t: 'Concepto' }, { t: 'Kilos', der: true }, { t: 'De dónde sale' }], vacio: '',
    filas: [f('Tablero de producción', x.tablero, 'Lo que anotaron los turnos'), ...x.causas.map((c) => f(`+ ${c.t}`, c.kg, c.detalle)), f('Sin explicar', x.residual, x.residual ? 'Ninguna causa conocida: hay que revisarlo' : 'Nada: las causas suman toda la diferencia', x.residual ? 'alerta' : 'bien'),
      f('Cumplimiento del plan', x.cumplimiento, 'La suma de los lotes, con el día en curso'), ...(x.hoy ? [f('De ello, del día en curso', x.hoy, 'También está en el Tablero: no causa diferencia'), f('Solo días cerrados', x.cerrados, 'La cifra que usa el porcentaje de cumplimiento')] : [])],
    enlace: { t: 'Abrir cumplimiento', href: '/produccion/cumplimiento' },
  };
}

/** Lo envasado en un turno sin pasar por un silo y qué prueba que salió de la línea ese día. */
export interface Directo { turno: string; fecha: string; kg: number; entradas: number; comprobado: boolean; falta: string[] }
/**
 * Un envasado directo es producción solo si se sabe que salió de la línea y que no entró antes a un silo. Los sacos no pueden salir de un silo (lo mira
 * balanceDe) ni el turno haber llenado uno; además hace falta que esté aprobado, que lo que entró lo cubra y que esa entrada no se haya anotado a partir de los mismos sacos.
 */
export function envasadosDirectos(turnos: TurnoPanel[], eventos: EventoBalance[]): Directo[] {
  return turnos.filter((t) => t.estimado).flatMap((t): Directo[] => {
    const b = balanceDe([t], eventos, true);
    if (!(b.directo > 0)) return [];
    const falta = [b.producto > 0 && 'el turno también llenó un silo y los sacos pudieron salir de ahí', t.estado !== 'aprobado' && 'el turno no está aprobado', b.entra < b.directo - 0.5 && (b.entra ? 'lo que entró no alcanza a cubrirlo' : 'el turno no anotó entradas'), b.entra > 0 && (consumoCircular(eventos, new Set([t.id])) > 0 || Math.abs(b.entra - b.sale) < 2) && 'la entrada es igual a la salida y pudo anotarse a partir de ella'].filter((x): x is string => !!x);
    return [{ turno: t.turno ?? 'Sin turno', fecha: t.fecha, kg: b.directo, entradas: b.entra, comprobado: !falta.length, falta }];
  });
}

/** Los cinco orígenes que pidió separar Gerencia (26/12). Solo el segundo es producción del período por sí mismo; ninguno se suma con otro sin decirlo. */
export interface Origenes { linea: string; linea_id: string; iniciales: number | null; conTurno: number; sinRespaldo: number | null; directo: Directo[]; traslados: number }
export function origenes(l: ResumenLinea, d: { turnos: TurnoPanel[]; eventos: EventoBalance[]; lotes: LoteSinTurno[] | null; iniciales: LoteInicial[] | null }): Origenes {
  const suyos = d.turnos.filter((t) => t.linea_id === l.linea_id), ids = new Set(suyos.map((t) => t.id));
  return { linea: l.linea, linea_id: l.linea_id, iniciales: d.iniciales && suma(d.iniciales.filter((x) => x.linea_id === l.linea_id).map((x) => x.kg)), conTurno: num(l.produccion_kg) ?? 0, sinRespaldo: d.lotes && suma(d.lotes.filter((x) => x.linea_id === l.linea_id).map((x) => x.kg)), directo: envasadosDirectos(suyos, d.eventos),
    traslados: l.estimado ? num(l.harina?.envasado_silo_kg) ?? suma(d.eventos.filter((e) => ids.has(e.turno_id) && e.tipo === 'envasado' && e.silo_id).map((e) => Number(e.kg))) : 0 };
}
/** Producción del período con respaldo: la de los turnos y lo envasado directo que está probado. */
export const produccionRespaldada = (o: Origenes) => o.conTurno + suma(o.directo.filter((x) => x.comprobado).map((x) => x.kg));
export function tablaOrigenes(xs: Origenes[]): Tabla {
  const kg = (v: number | null): CeldaTabla => (v === null ? { t: 'No se pudo leer', v: null } : v ? kgExacto(v) : { t: 'Ninguno', v: null });
  return {
    id: 'origenes', titulo: 'De dónde viene cada kilo de producto', nota: 'Los cinco orígenes van por separado y con los registros tal como están: aquí no se cambia ninguno. Solo cuenta como producción del período lo que tiene turno y lo envasado directo que está probado.',
    columnas: [{ t: 'Línea' }, { t: 'Origen' }, { t: 'Kilos', der: true }, { t: '¿Es producción del período?' }, { t: 'Respaldo' }], vacio: 'No se pudieron leer los registros.', enlace: { t: 'Abrir lotes', href: '/lotes' },
    filas: xs.flatMap((o): CeldaTabla[][] => {
      const probado = o.directo.filter((x) => x.comprobado), dudoso = o.directo.filter((x) => !x.comprobado), dias = (ds: Directo[]) => lista(ds.map((x) => `${fechaBo(x.fecha)} ${x.turno.toLowerCase()}`));
      return [
        [{ t: o.linea }, { t: 'Existencias iniciales' }, kg(o.iniciales), { t: 'No' }, { t: 'Ya estaban cuando el ERP empezó a llevar los lotes' }],
        [{ t: o.linea }, { t: 'Producción con turno' }, kg(o.conTurno), { t: 'Sí' }, { t: 'La anotó un turno de planta' }],
        [{ t: o.linea }, { t: 'Producción histórica sin respaldo de turno' }, { ...kg(o.sinRespaldo), tono: o.sinRespaldo ? 'atencion' : undefined }, { t: o.sinRespaldo ? 'No comprobada' : '—' }, { t: o.sinRespaldo ? 'Ningún turno la respalda y su fecha es la que alguien escribió al cargar el lote' : 'Todos los lotes tienen turno' }],
        ...(o.directo.length ? [...(probado.length ? [[{ t: o.linea }, { t: 'Envasado directo, probado' }, kg(suma(probado.map((x) => x.kg))), { t: 'Sí' }, { t: `${dias(probado)}: sin llenado de silo y con entradas que lo cubren` }]] : []),
          ...(dudoso.length ? [[{ t: o.linea }, { t: 'Envasado directo, por confirmar' }, { ...kg(suma(dudoso.map((x) => x.kg))), tono: 'atencion' as const }, { t: 'Todavía no' }, { t: `${dias(dudoso)}: no pasó por un silo, pero ${[...new Set(dudoso.flatMap((x) => x.falta))].join('; ')}. Falta el parte de planta` }]] : [])] : []),
        ...(o.traslados ? [[{ t: o.linea }, { t: 'Traslado de silo a envasado' }, kg(o.traslados), { t: 'No' }, { t: 'Ya se contó cuando entró al silo' }]] : []),
        [{ t: o.linea }, { t: 'Producción del período con respaldo' }, kg(produccionRespaldada(o)), { t: 'Resultado' }, { t: 'Con turno, más el envasado directo probado' }],
      ];
    }),
  };
}

/** Cada lote sin turno, con lo que hace falta para decidir: si ese día hubo turnos, cuándo se cargó y si después lo corrigieron. */
export function tablaLotesSinTurno(lotes: LoteSinTurno[], turnos: TurnoPanel[]): Tabla {
  const primero = (id: string | null) => turnos.filter((t) => t.linea_id === id).map((t) => t.fecha).sort()[0];
  return {
    id: 'lotes-sin-turno', titulo: `Lotes sin respaldo de turno${lotes.length ? `: ${lotes.length}, ${cifra(suma(lotes.map((x) => x.kg)), 'kg')}` : ''}`, nota: 'No se cuentan como producción comprobada del período. Que un lote no tenga turno tampoco prueba que esté duplicado ni que esté de más. Si se cargó horas antes de despacharlo, su fecha de producción es la que alguien escribió: falta respaldo de planta.',
    columnas: [{ t: 'Lote' }, { t: 'Producto' }, { t: 'Fecha de producción' }, { t: 'Kilos', der: true }, { t: 'Se cargó' }, { t: 'Turnos ese día', der: true }, { t: 'Ajustes después', der: true }, { t: 'Qué revisar' }], vacio: 'Todos los lotes del período tienen su turno.',
    filas: [...lotes].sort((a, b) => a.fecha.localeCompare(b.fecha) || a.codigo.localeCompare(b.codigo)).map((x) => {
      const delDia = suma(turnos.filter((t) => t.linea_id === x.linea_id && t.fecha === x.fecha).map((t) => kilosTurno(t) || (num(t.envasado_kg) ?? 0))), p = primero(x.linea_id);
      const que = x.linea_id === null ? 'De qué línea es' : x.ajustes ? 'Cuál es la cantidad correcta' : delDia > 0 ? 'Si es aparte de lo que anotó el turno' : !p || x.fecha < p ? 'Es anterior al primer turno del período' : 'A qué turno corresponde';
      return [{ t: x.codigo }, { t: x.producto }, { t: fechaBo(x.fecha) }, kgExacto(x.kg), { t: x.registrado ? fechaHoraBo(x.registrado) : 'Sin dato' }, delDia ? kgCelda(delDia) : { t: 'Ninguno', v: null }, x.ajustes ? { ...kgExacto(x.ajustes), t: `${x.ajustes > 0 ? '+' : ''}${kgExacto(x.ajustes).t}`, tono: 'atencion' as const } : { t: 'Ninguno', v: null }, { t: que }];
    }), enlace: { t: 'Abrir lotes', href: '/lotes' },
  };
}
