import Link from 'next/link';
import { cierraPorDia, type RegistroConsumo } from '@/lib/cierreDia';
import { notFound } from 'next/navigation';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { cargarPlanPlanta, metaAprobada } from '@/lib/planServidor';
import {
  BOTONES_EVENTO, ESTADO_TURNO, SELECT_EVENTO, SELECT_TURNO, enCorreccion, fechaLarga, finTexto, haceTexto, horaBolivia, horaConDia, horarioTurno, horarioTurnoTexto, kgTexto,
  leerPlazoRegistroH, limiteRegistros, plazoTurnoH, resumenEventos, turnoAdmiteEventos, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta,
} from '@/lib/turnos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { horasCortas, type EstimadoTurno } from '@/lib/estimado';
import { horasTexto, metaTurno, turnosDeLinea, type PlantillaTurno } from '@/lib/turnosLinea';
import TableroLinea from './TableroLinea';
import HisExtDelTurno from './HisExtDelTurno';
import SiloAlimentacion from './SiloAlimentacion';
import { estadoOrigen, sinSaldos, type OrigenSoya } from '@/lib/origenSoya';
import type { HisExtTurno } from '@/lib/hisExt';
import type { QuienRegistro } from '@/lib/turnoCancelar';
import type { LineaTurno } from '@/lib/lineaContinua';
import { fijarHorasEfectivas, terminarCorreccion } from './acciones';
import ListaEventos from './ListaEventos';
import OperacionTurno, { type DatosOperacion } from './operacion/OperacionTurno';
import { jefesParaAnular } from '@/lib/anulacionFirma';
import { PendientesTurno } from './PendientesTurno';
import { duracionTexto, horaLaPaz, textoApertura, type DuracionTurno } from '@/lib/turnoPlanta';

export type TurnoConLinea = TurnoPlanta & { linea_producto: { producto_id: string | null; codigo: string; registro_consumo?: RegistroConsumo | null; cierre_dia_desde?: string | null; registro_produccion?: 'pesado' | 'estimado' | null } | null };
export interface DatosTurno {
  t: TurnoConLinea; eventos: EventoTurno[]; meta: string | null; metaKg: number;
  /** Turnos por línea: «12 h de 24 h del plan» (horas del turno y de los turnos activos de la línea). */
  metaParte: string | null;
  /** T3b: mantenimientos vencidos de los equipos de la línea (solo avisa). */
  mantVencido?: { id: string; equipo: string; nombre: string }[];
  /** T3c: PIN del jefe del turno desbloqueado en las últimas 24 horas. */
  pinDesbloqueado?: { jefe: string; por: string | null; en: string } | null;
  /** Producción fase 3: jefes que firman una anulación (solo con el control encendido). */
  jefesAnula?: { id: string; nombre: string }[] | null;
  /** Observaciones de Ronald: duración desde la apertura real (duracion_turno). Sin la migración, null. */
  duracion?: DuracionTurno | null;
  /** Línea estimada (harina): producción estimada en vivo, horómetro al abrir de cada extrusora y silos de la materia prima. */
  vivo?: VivoHarina | null;
  /** Auditoría 17-dic: turno de harina cerrado (o en corrección) al que le faltan horas de extrusora o aditivos pesados. */
  faltantes?: FaltantesTurno | null;
  /** Auditoría de turnos · Fase B: controles del cierre que faltan en un turno cerrado (equipo, paradas, borrador). */
  controles?: string[];
  /** Extrusión continua: fórmula, ingredientes y soya estimada (null si la línea no lo tiene activado). */
  linea?: LineaTurno | null;
  /** Quién cargó cada registro (vacío sin la migración). */
  quien?: QuienRegistro[];
  /** HIS-EXT solo por registro (null si el turno usa el cálculo anterior). */
  hisExt?: HisExtTurno | null;
}
export interface FaltantesTurno {
  horas: { equipo_id: string; nombre: string }[];
  aditivos: { codigo: string; producto: string }[];
}
export interface VivoHarina {
  est: EstimadoTurno | null;
  extrusoras: { id: string; nombre: string; apertura: number | null }[];
  /** Silos de donde sale la materia prima por receta: primero el de HIS-EXT, luego el de la línea. */
  siloHis: string | null; siloMp: string | null;
  /** Silo de alimentación de soya (null sin la migración o con el tablero de extrusión continua). */
  origen: OrigenSoya | null;
}

/** Obs. 23: solo las etapas de la línea que guardan producto en proceso (etapas_planta.en_proceso). Sin la columna, todas. */
export async function etapasEnProceso(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, lineaId: string) {
  const q = await supabase.from('etapas_planta').select('id, nombre, en_proceso').eq('linea_id', lineaId).eq('activo', true).order('orden');
  if (!q.error) return ((q.data ?? []) as { id: string; nombre: string; en_proceso: boolean | null }[]).filter((e) => e.en_proceso !== false).map(({ id, nombre }) => ({ id, nombre }));
  const { data } = await supabase.from('etapas_planta').select('id, nombre').eq('linea_id', lineaId).eq('activo', true).order('orden');
  return (data ?? []) as { id: string; nombre: string }[];
}

/** Horómetro al abrir de cada extrusora de la línea: la lectura de cierre del turno anterior. */
export async function horometrosAlAbrir(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, lineaId: string, turnoId: string) {
  const { data: equ } = await supabase.from('equipos_planta').select('id, nombre').eq('linea_id', lineaId).eq('activo', true).eq('horometro', true).order('nombre');
  return Promise.all(((equ ?? []) as { id: string; nombre: string }[]).map(async (e) => {
    const { data: ult } = await supabase.from('lecturas_horometro_turno').select('cierre')
      .eq('equipo_id', e.id).neq('turno_id', turnoId).order('registrado_en', { ascending: false }).limit(1).maybeSingle();
    return { id: e.id, nombre: e.nombre, apertura: ult ? Number((ult as { cierre: number }).cierre) : null };
  }));
}

/** Producción estimada y materia prima de una línea estimada, hasta ahora. */
export async function cargarVivoHarina(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, t: TurnoPlanta): Promise<VivoHarina> {
  const [{ data: e }, extrusoras, { data: his }, { data: li }, { data: os }] = await Promise.all([
    supabase.rpc('estimado_turno', { p_turno: t.id }),
    horometrosAlAbrir(supabase, t.linea_id, t.id),
    supabase.from('motivos_planta').select('silo:silos(codigo)').eq('destino', 'his_ext').eq('activo', true).not('silo_id', 'is', null).limit(1).maybeSingle(),
    supabase.from('lineas_planta').select('silo_mp:silos!lineas_planta_silo_materia_prima_id_fkey(codigo)').eq('id', t.linea_id).maybeSingle(),
    supabase.rpc('turno_origen_soya_ver', { p_turno: t.id }),
  ]);
  const origen = (os as OrigenSoya | null)?.aplica ? (os as OrigenSoya) : null;
  return {
    est: (e ?? null) as EstimadoTurno | null, extrusoras,
    siloHis: (his as unknown as { silo: { codigo: string } | null } | null)?.silo?.codigo ?? null,
    origen,
    siloMp: (origen?.activo ? origen.silo_actual ?? 'silo sin confirmar' : null) ?? (li as unknown as { silo_mp: { codigo: string } | null } | null)?.silo_mp?.codigo ?? null,
  };
}
/** Qué está abierto en «Registrar»: nada (inicio), un tipo de evento, envasado o transferir. */
export type Activo = 'inicio' | (typeof BOTONES_EVENTO)[number]['id'] | 'envasado' | 'transferir';

/** Turno, sus eventos y la meta del turno (la del día del plan repartida según las horas de los turnos de la línea). */
export async function cargarTurno(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, id: string): Promise<DatosTurno> {
  const [{ data }, { data: ev }, { data: pla }] = await Promise.all([
    supabase.from('turnos_planta').select(`${SELECT_TURNO}, linea_producto:lineas_planta(producto_id, codigo, registro_consumo, cierre_dia_desde, registro_produccion)`).eq('id', id).maybeSingle(),
    supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id).order('registrado_en'),
    supabase.from('turnos_plantilla').select('id, nombre, hora_inicio, hora_fin, linea_id, orden, activo').eq('activo', true),
  ]);
  if (!data) notFound();
  const t = data as unknown as TurnoConLinea;
  t.plazo_h = await leerPlazoRegistroH(supabase);
  // T3b: sin la migración de mantenimiento, no hay aviso.
  const estimada = t.linea_producto?.registro_produccion === 'estimado';
  const pideDatos = estimada && t.estado !== 'abierto' && t.estado !== 'aprobado';
  const [{ data: mv }, { data: pd }, jefesAnula, { data: du }, vivo, { data: fal }, { data: ctl }, { data: lin }, { data: hx }, { data: qr }] = await Promise.all([
    supabase.rpc('mantenimiento_vencido_linea', { p_linea: t.linea_id }),
    // T3c: sin la migración, no hay aviso.
    supabase.rpc('pin_desbloqueado_turno', { p_turno: t.id }),
    jefesParaAnular(supabase),
    supabase.rpc('duracion_turno', { p_turno: t.id }),
    estimada ? cargarVivoHarina(supabase, t) : Promise.resolve(null),
    pideDatos ? supabase.rpc('faltantes_cierre_turno', { p_turno: t.id }) : Promise.resolve({ data: null }),
    t.estado === 'cerrado' ? supabase.rpc('controles_pendientes_turno', { p_turno: t.id }) : Promise.resolve({ data: null }),
    // Sin la migración o sin activar, la línea sigue como antes.
    estimada ? supabase.rpc('turno_ingredientes_ver', { p_turno: t.id }) : Promise.resolve({ data: null }),
    estimada ? supabase.rpc('turno_his_ext_ver', { p_turno: t.id }) : Promise.resolve({ data: null }),
    supabase.rpc('turno_quien_registro', { p_turnos: [t.id] }),
  ]);
  const controles = Array.isArray(ctl) ? (ctl as unknown[]).filter((x): x is string => typeof x === 'string') : [];
  const f = fal as ({ aplica?: boolean } & Partial<FaltantesTurno>) | null;
  const faltantes: FaltantesTurno | null = f?.aplica && ((f.horas?.length ?? 0) + (f.aditivos?.length ?? 0)) > 0
    ? { horas: f.horas ?? [], aditivos: f.aditivos ?? [] } : null;
  // Turnos por línea: la meta es el plan del día × horas del turno ÷ horas de los turnos activos de su línea.
  const turnosLinea = turnosDeLinea((pla ?? []) as PlantillaTurno[], t.linea_id);
  const parte = metaTurno(1, horarioTurno(t), turnosLinea);
  const metaParte = parte.totalMin > 0 ? `${horasTexto(parte.turnoMin)} de ${horasTexto(parte.totalMin)} del plan` : null;
  let meta: string | null = null;
  let metaKg = 0;
  const productoId = t.linea_producto?.producto_id;
  if (productoId) {
    // Fase 2 del plan: la meta sale del plan aprobado (no cambia durante el día); sin plan aprobado, del plan calculado
    // con lo que ya se produjo hoy sumado (la meta del día no baja porque el turno anterior registró producción).
    const plan = await cargarPlanPlanta(supabase);
    const p = plan.planes.find((x) => x.producto.producto_id === productoId);
    const dia = p?.horizonte.find((d) => d.fecha === t.fecha);
    const aprobada = metaAprobada(plan.aprobado, t.fecha, t.linea_id);
    // Parada de toda la planta o de esta línea el día entero: meta 0 aunque el plan aprobado diga otra cosa.
    const paradaPlanta = plan.paradas.some((x) => x.fecha === t.fecha && (!x.linea_id || x.linea_id === t.linea_id) && x.horas == null);
    const diaKg = aprobada ?? (dia?.parada ? 0 : dia?.metaKg ?? 0);
    metaKg = paradaPlanta ? 0 : metaTurno(diaKg, horarioTurno(t), turnosLinea).kg;
    if (p || aprobada != null) {
      meta = paradaPlanta ? 'Día de parada'
        : `${(metaKg / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t${aprobada != null ? ' (plan aprobado)' : ''}`;
    }
  }
  return { t, eventos: (ev ?? []) as unknown as EventoTurno[], meta, metaKg, metaParte, mantVencido: Array.isArray(mv) ? mv : [],
    pinDesbloqueado: pd && typeof pd === 'object' && 'jefe' in pd ? pd as DatosTurno['pinDesbloqueado'] : null, jefesAnula,
    duracion: du && typeof du === 'object' && 'desde' in du ? du as DuracionTurno : null, vivo, faltantes, controles, linea: (lin as LineaTurno | null)?.activo ? lin as LineaTurno : null,
    quien: (qr ?? []) as QuienRegistro[], hisExt: (hx as HisExtTurno | null)?.aplica ? hx as HisExtTurno : null };
}

/** Íconos de los tipos de registro (trazo de 24 px, como el menú). */
const ICONO: Record<string, React.ReactNode> = {
  soya: <><ellipse cx="12" cy="5" rx="8" ry="3" /><path d="M4 5v14c0 1.7 3.6 3 8 3s8-1.3 8-3V5M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3" /></>,
  aditivo: <><path d="M9 3h6M10 3v6l-5 9a2 2 0 0 0 1.8 3h10.4a2 2 0 0 0 1.8-3l-5-9V3" /></>,
  envasado: <><path d="M21 8 12 3 3 8v8l9 5 9-5zM3 8l9 5 9-5M12 13v8" /></>,
  merma: <><path d="M3 6h18M8 6V4h8v2M6 6l1 14h10l1-14" /></>,
  parada: <><circle cx="12" cy="12" r="9" /><path d="M10 9v6M14 9v6" /></>,
  humedad: <><path d="M12 3s7 7.5 7 12a7 7 0 0 1-14 0c0-4.5 7-12 7-12z" /></>,
  energia: <><path d="M13 2 4 14h7l-1 8 9-12h-7z" /></>,
  nota: <><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z" /></>,
  transferir: <><path d="M4 12h14M13 6l6 6-6 6" /></>,
};
const Icono = ({ id }: { id: string }) => (
  <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">{ICONO[id]}</svg>
);

const TITULO: Record<string, string> = { soya: 'Consumo de soya', aditivo: 'Aditivo', envasado: 'Envasado', merma: 'Merma', parada: 'Parada', humedad: 'Humedad', energia: 'Energía', nota: 'Nota', transferir: 'Transferir' };

/**
 * Turno de una línea dentro del panel (diseño «Registro de turnos - v2»): cabecera, cifras, «Registrar en el turno»
 * con el formulario del tipo elegido debajo, y «Lo registrado» a la derecha. En el celular, cada registro ocupa
 * la pantalla con una ✕ para volver. T0: turno vencido en rojo, registro bloqueado, solo se cierra.
 */
export default function MarcoTurno({ datos, activo, ok, soloPlanta, veBalance = false, extra, cancelar, children, operacion = null }: {
  datos: DatosTurno; activo: Activo; ok?: string; soloPlanta: boolean;
  /** Administrador, producción o gerencia: enlace al balance (T1a). */
  veBalance?: boolean;
  /** Debajo de las cifras (p. ej. producto en proceso al abrir, T1b). */
  extra?: React.ReactNode;
  /** «Cancelar turno» (administrador y producción): la tarjeta, si está abierta. Sin permiso, undefined. */
  cancelar?: { tarjeta: React.ReactNode };
  children?: React.ReactNode;
  /** Operación de turno (etapa 02): con su control encendido, reemplaza las cifras y ordena el turno en cinco accesos. */
  operacion?: DatosOperacion | null;
}) {
  const { t, eventos, meta, metaKg, metaParte, mantVencido = [], pinDesbloqueado, jefesAnula = null, duracion = null, vivo = null, faltantes = null, controles = [], linea = null, hisExt = null } = datos;
  const abierto = t.estado === 'abierto';
  const venc = vencimientoTurno(t);
  const vencido = venc.estado === 'vencido';
  const admite = turnoAdmiteEventos(t);
  const fin = venc.fin != null ? finTexto(venc.fin, t.fecha) : '';
  const horaFin = venc.fin != null ? horaBolivia(new Date(venc.fin).toISOString()) : '';
  const limite = venc.fin != null ? horaConDia(new Date(venc.fin + plazoTurnoH(t) * 3_600_000).toISOString(), t.fecha) : '';
  const r = resumenEventos(eventos);
  const est = ESTADO_TURNO[t.estado];
  const base = `/planta/${t.id}`;
  const turnos = soloPlanta ? '/planta' : '/produccion/turnos';
  const conForm = activo !== 'inicio';
  // Turnos · E1: en una línea con cierre del día, la soya, los aditivos y las mermas se registran en el Cierre del día.
  const porDia = cierraPorDia(t.linea_producto, t.fecha);
  // Turnos v4 (V3): en una línea estimada (harina) la materia prima sale por receta: consumo, aditivo y merma pasan a «Más».
  const estimada = t.linea_producto?.registro_produccion === 'estimado';
  const delDia = new Set(['soya', 'aditivo', 'merma']);
  const todos = [
    // Harina (obs. 5 y 17): no se envasa en el turno; se envasa del silo después de cerrar (enlace aparte, abajo).
    ...(estimada ? [] : [{ id: 'envasado', href: `${base}/envasar` }]),
    ...BOTONES_EVENTO.map((b) => ({ id: b.id as string, href: `${base}/registrar?tipo=${b.id}` })),
  ].filter((x) => !(porDia && delDia.has(x.id)) && !(linea && (x.id === 'soya' || x.id === 'aditivo')) && !(operacion && estimada && x.id === 'aditivo'));
  // Botones grandes solo para lo que la línea registra por turno; lo demás, en «Más».
  // Harina: humedad (entrada y salida de extrusora), parada, merma, aditivos pesados y nota a la vista.
  const visibles = new Set(estimada ? ['humedad', 'parada', 'merma', ...(operacion ? [] : ['aditivo']), 'nota']
    : ['envasado', 'parada', 'nota', ...(!porDia ? ['soya', 'aditivo', 'merma'] : [])]);
  const tipos = todos.filter((x) => visibles.has(x.id)).map((x) => ({ ...x, principal: x.id === 'envasado' }));
  const mas = todos.filter((x) => !visibles.has(x.id));
  // T2c: parada abierta (la línea sigue parada).
  const paradaAbierta = eventos.find((e) => e.tipo === 'parada' && e.parada_inicio && !e.parada_fin && !e.anulado_en);
  // T2a: reabierto para corregir (sigue cerrado, la línea no se bloquea).
  const correccion = enCorreccion(t);
  const nombre = `${t.linea?.nombre ?? ''} · ${t.turno?.nombre?.split(' - ')[0] ?? ''}`;
  const quedaMin = venc.fin != null ? Math.round((venc.fin - Date.now()) / 60_000) : null;
  const quedaTexto = quedaMin == null || quedaMin <= 0 ? '' : quedaMin >= 60 ? `${Math.floor(quedaMin / 60)} h${quedaMin % 60 ? ` ${quedaMin % 60} min` : ''}` : `${quedaMin} min`;
  const pildora = vencido ? { texto: 'Sin cerrar', clase: 'rojo' }
    : correccion ? { texto: `En corrección hasta ${horaBolivia(t.correccion_hasta)}`, clase: 'oro' }
      : abierto && venc.estado === 'por_cerrar' ? { texto: 'Terminó · cierre y entregue', clase: 'oro' }
        : abierto && quedaTexto ? { texto: `Abierto · quedan ${quedaTexto}`, clase: '' } : est;
  // Envasado por producto (calibre), en unidades.
  const porProducto = new Map<string, number>();
  for (const e of eventos) if (e.tipo === 'envasado' && !e.anulado_en) {
    const n = e.detalle?.[0]?.producto ?? 'Producto';
    porProducto.set(n, (porProducto.get(n) ?? 0) + Number(e.unidades ?? 0));
  }
  const nombres = [...porProducto.keys()];
  const prefijo = nombres.length > 1 ? nombres.reduce((a, b) => { let i = 0; while (i < a.length && a[i] === b[i]) i += 1; return a.slice(0, i); }) : '';
  const corto = (n: string) => (prefijo.includes(' ') ? n.slice(prefijo.lastIndexOf(' ') + 1) : n);
  const ultimaParada = [...eventos].reverse().find((e) => e.tipo === 'parada' && !e.anulado_en);
  // Obs. 22: la apertura real, marcada si quedó fuera del horario de la plantilla (el turno conserva su nombre).
  const apertura = duracion ? textoApertura(duracion) : { texto: t.abierto_en ? `Abierto a las ${horaLaPaz(t.abierto_en)}` : '', fuera: false };
  const materiaPrimaDe = vivo?.est ? [
    Number(vivo.est.his_ext_kg ?? 0) > 0 ? `${kgTexto(Number(vivo.est.his_ext_kg))} de ${vivo.siloHis ?? 'HIS-EXT'}` : null,
    Number(vivo.est.his_ext_registro?.pendiente_kg ?? 0) > 0 ? `${kgTexto(Number(vivo.est.his_ext_registro!.pendiente_kg))} de HIS-EXT por declarar` : null,
    Number(vivo.est.soya_kg ?? 0) > 0 ? `${kgTexto(Number(vivo.est.soya_kg))} de ${vivo.siloMp ?? 'el silo de la línea'}` : null,
  ].filter(Boolean).join(' · ') : '';

  // Turnos v4 (V3): un solo aviso a la vista (el más urgente) y «N avisos más». Rojo solo para lo que bloquea.
  const avisos: React.ReactNode[] = [];
  if (vencido) avisos.push(
    <div key="vencido" role="alert" className="tn-vencido">
      <div>
        <strong>Este turno terminó a las {fin} ({haceTexto(venc.pasadoMin)}). Ya no se pueden registrar consumos ni envasados.</strong>
        <p>Lo que se haga ahora no debe quedar en este turno. Cierre el turno con el PIN del jefe y abra el siguiente.</p>
      </div>
      <Link href={`${base}/cerrar`} className="boton peligro">Cerrar turno</Link>
    </div>);
  if (paradaAbierta && admite) avisos.push(
    <div key="parada" role="alert" className="tn-parada-abierta">
      <div>
        <strong>La línea está parada desde las {horaBolivia(paradaAbierta.parada_inicio)}{paradaAbierta.motivo?.nombre ? ` · ${paradaAbierta.motivo.nombre}` : ''}</strong>
        <p>Cuando arranque, termine la parada con la hora real.</p>
      </div>
      <Link href={`${base}/registrar?tipo=parada`} className="boton peligro">Terminar parada</Link>
    </div>);
  if (abierto && venc.estado === 'por_cerrar') avisos.push(
    <div key="por-cerrar" role="status" className="tn-por-cerrar">
      Su turno terminó a las {horaFin}: entregue y cierre. Todavía puede registrar lo que falte hasta las {limite}.
    </div>);
  if (t.motivo_reapertura && abierto) avisos.push(
    <div key="reabierto" role="status" className="mensaje-aviso">Reabierto por administración: {t.motivo_reapertura}. Corrija lo necesario y vuelva a cerrar el turno.</div>);
  // Auditoría 17-dic: el turno cerrado o tardío no termina la corrección ni se aprueba sin horas y aditivos pesados.
  if (faltantes) avisos.push(
    <div key="faltantes" role="alert" className="tn-faltantes">
      <strong>Faltan datos reales del turno{correccion ? ': sin ellos no se termina la corrección' : ': sin ellos no se aprueba'}.</strong>
      {faltantes.horas.length > 0 && (
        <FormularioAccion accion={fijarHorasEfectivas.bind(null, t.id)} boton="Guardar horas" claseBoton="boton secundario boton-chico" clase="tn-faltantes-horas">
          <p>Horas que trabajó cada extrusora (por ejemplo 11,5):</p>
          {faltantes.horas.map((h) => (
            <label key={h.equipo_id}>{h.nombre}
              <input name={`horas_${h.equipo_id}`} inputMode="decimal" autoComplete="off" maxLength={6} required />
            </label>
          ))}
        </FormularioAccion>
      )}
      {faltantes.aditivos.length > 0 && (
        <p>Peso real de {faltantes.aditivos.map((a) => `${a.producto} (${a.codigo})`).join(', ')}.{' '}
          {linea ? 'Regístrelo o márquelo «No se usó» en el tablero de la línea.' : admite ? <Link href={`${base}/registrar?tipo=aditivo`}>+ Agregar aditivo</Link> : 'Pida a producción que reabra el turno para registrarlo.'}</p>
      )}
    </div>);
  // Auditoría de turnos · Fase B: lo que pide el cierre (equipo, paradas del sensor, borrador de mermas) también se pide
  // para terminar la corrección y para aprobar.
  if (controles.length) avisos.push(
    <div key="controles" role="alert" className="tn-faltantes">
      <strong>Faltan controles del turno{correccion ? ': sin ellos no se termina la corrección' : ': sin ellos no se aprueba (devuélvalo al jefe)'}.</strong>
      <ul>{controles.map((c) => <li key={c}>{c}</li>)}</ul>
    </div>);
  // J2c: la última corrección es una devolución del supervisor (con su observación).
  const devuelto = !!t.devuelto_en && (!t.reabierto_en || Date.parse(t.devuelto_en) >= Date.parse(t.reabierto_en));
  if (correccion) avisos.push(
    <div key="correccion" role="status" className="tn-correccion">
      <div>
        {devuelto
          ? <strong>Devuelto por el supervisor · {horaConDia(t.devuelto_en!, t.fecha)} · «{t.observacion_devolucion}»</strong>
          : <strong>Reabierto para corregir{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}{t.motivo_reapertura ? ` · «${t.motivo_reapertura}»` : ''}</strong>}
        <p>El turno sigue cerrado y la línea trabaja con normalidad. Hasta las {horaBolivia(t.correccion_hasta)} se pueden agregar o anular registros de este turno; después vuelve a «Por aprobar».</p>
      </div>
      <FormularioAccion accion={terminarCorreccion.bind(null, t.id)} boton="Terminar corrección" claseBoton="boton secundario" clase="tn-correccion-form">{null}</FormularioAccion>
    </div>);
  if (!abierto && !correccion) avisos.push(
    <div key="cerrado" role="status" className="t4-aviso-info">
      <strong>Turno cerrado{t.jefe_cierre ? `: firmó ${t.jefe_cierre.nombre} a las ${horaBolivia(t.cerrado_en)}` : ''}.</strong>
      {admite ? ` Puede completar o anular registros hasta las ${horaBolivia(new Date(Math.min(Date.parse(t.cerrado_en!) + 2 * 3_600_000, limiteRegistros(t) ?? Infinity)).toISOString())}.` : ''} <Link href={turnos}>Volver a Turnos</Link>
    </div>);
  if (pinDesbloqueado) avisos.push(
    <div key="pin" role="status" className="cs-aviso">
      <strong>El PIN de {pinDesbloqueado.jefe} fue desbloqueado{pinDesbloqueado.por ? ` por ${pinDesbloqueado.por}` : ''} a las {horaBolivia(pinDesbloqueado.en)}.</strong>
      <span>Se había bloqueado por 5 intentos fallidos. Si {pinDesbloqueado.jefe} no lo pidió, avise a producción y cambie el PIN.</span>
    </div>);
  if (mantVencido.length > 0) avisos.push(
    <div key="mant" role="status" className="cs-aviso mt-aviso-turno">
      <strong>{t.linea?.nombre ?? 'La línea'} tiene {mantVencido.length === 1 ? '1 mantenimiento vencido' : `${mantVencido.length} mantenimientos vencidos`}:</strong>
      <span>{mantVencido.map((m) => `${m.equipo} · ${m.nombre}`).join(', ')}. No bloquea el turno; regístrelo en una parada planificada.{!soloPlanta ? <> <Link href="/produccion/mantenimiento">Ver mantenimiento</Link></> : null}</span>
    </div>);

  const navRegistro = (<>
          {admite || vencido ? (
            <nav className={`tn-tipos${vencido ? ' bloqueado' : ''}`} aria-label="Tipo de registro" aria-hidden={vencido || undefined}>
              {tipos.map((x) => vencido || !admite ? (
                <span key={x.id} className={`tn-tipo${x.principal ? ' principal' : ''}`}><Icono id={x.id} />{TITULO[x.id]}</span>
              ) : (
                <Link key={x.id} href={x.href} className={`tn-tipo${x.principal ? ' principal' : ''}${activo === x.id ? ' activo' : ''}`} aria-current={activo === x.id ? 'page' : undefined}>
                  <Icono id={x.id} />{TITULO[x.id]}
                </Link>
              ))}
              {mas.length > 0 && !vencido && admite && (
                <details className="t4-tipos-mas" open={mas.some((x) => x.id === activo) || undefined}>
                  <summary className="tn-tipo">Más ▾</summary>
                  <div>{mas.map((x) => (
                    <Link key={x.id} href={x.href} className={`tn-tipo${activo === x.id ? ' activo' : ''}`} aria-current={activo === x.id ? 'page' : undefined}><Icono id={x.id} />{TITULO[x.id]}</Link>
                  ))}</div>
                </details>
              )}
            </nav>
          ) : (
            <p className="ayuda tn-sin-registro">Este turno ya no admite registros.</p>
          )}
  </>);
  const notas = (<>
          {porDia && (
            <p className="t4-cierre-dia-nota">La salida de soya y las mermas se registran una vez al día, en el{' '}
              <Link href={`/produccion/turnos/cierre?linea=${t.linea_id}&fecha=${t.fecha}`}>Cierre del día</Link>.</p>
          )}
          {estimada && (
            <p className="pt-envasar-nota">La harina se envasa del silo después de cerrar el turno.{' '}
              <Link href={`/planta/envasar-silo?linea=${t.linea_id}`}>Envasar del silo</Link></p>
          )}
  </>);
  const bitacora = (
        <aside id="registrado" className="tarjeta tn-registrado" aria-labelledby="tn-registrado-titulo">
          <div className="tn-tarjeta-cabeza">
            <h2 id="tn-registrado-titulo">Bitácora del turno</h2>
            <small>{r.eventos} evento{r.eventos === 1 ? '' : 's'}{r.anulados ? ` · ${r.anulados} anulado${r.anulados === 1 ? '' : 's'}` : ''}</small>
          </div>
          <PendientesTurno turnoId={t.id} />
          <ListaEventos eventos={eventos} turnoId={t.id} anula={admite} fecha={t.fecha} jefesAnula={jefesAnula} quien={datos.quien} />
        </aside>
  );

  return (
    <div className={`tn-turno pt${conForm ? ' con-form' : ''}`}>
      {conForm && (
        <div className="tn-movil-form">
          <Link href={base} className="tn-cerrar-x" aria-label="Volver al turno">×</Link>
          <div><strong>{TITULO[activo]}</strong><small>{`${t.linea?.nombre ?? ''} · ${t.turno?.nombre?.split(' - ')[0] ?? ''}`}</small></div>
        </div>
      )}

      <div className="rp-cabecera rp-cabecera-fila tn-cabeza">
        <div>
          <p className="rp-migas"><Link href={turnos}>Turnos</Link> › <span>{nombre}</span></p>
          <div className="tn-titulo"><h1>{nombre}</h1><span className={`rp-pildora ${pildora.clase}`}>{pildora.texto}</span></div>
          <p className="rp-bajada">{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())}{horarioTurnoTexto(t) ? ` · ${horarioTurnoTexto(t)}` : ''} · Jefe de turno {t.jefe_apertura?.nombre}
            {apertura.texto ? <> · <span className={apertura.fuera ? 'pt-fuera-horario' : undefined}>{apertura.texto}</span></> : null}
            {duracion && abierto ? ` · lleva ${duracionTexto(duracion.minutos)}` : ''}</p>
        </div>
        <div className="rp-acciones">
          {!soloPlanta && veBalance && <Link href={`/produccion/turnos/${t.id}`} className="boton secundario">Ver ficha</Link>}
          {cancelar && !cancelar.tarjeta && <Link href={`${base}?cancelar=1#cancelar`} className="boton secundario">Cancelar turno</Link>}
          {abierto && <Link href={`${base}/cerrar`} className={vencido ? 'boton peligro' : 'boton'}>Cerrar turno</Link>}
        </div>
      </div>

      {ok && <div role="status" className="mensaje-ok">{/[.!]$/.test(ok) ? ok : `Registrado: ${ok}.`}</div>}
      {cancelar?.tarjeta}
      {avisos[0]}
      {avisos.length > 1 && (
        <details className="t4-mas-avisos">
          <summary>{avisos.length - 1 === 1 ? '1 aviso más' : `${avisos.length - 1} avisos más`} ›</summary>
          <div>{avisos.slice(1)}</div>
        </details>
      )}
      {!abierto && (
        <dl className="tn-entrega-fila">
          <div><dt>Entregó</dt><dd>{t.jefe_cierre?.nombre ?? '—'}{t.cerrado_en ? ` · ${horaConDia(t.cerrado_en, t.fecha)}` : ''}</dd></div>
          <div><dt>Recibió</dt><dd>{t.jefe_recibio?.nombre ? `${t.jefe_recibio.nombre}${t.recibido_en ? ` · ${horaConDia(t.recibido_en, t.fecha)}` : ''}` : 'Todavía nadie'}</dd></div>
        </dl>
      )}

      {operacion ? (
        <OperacionTurno datos={operacion} veFicha={veBalance && !soloPlanta}
          turno={{ id: t.id, linea_id: t.linea_id, fecha: t.fecha, linea: t.linea?.nombre ?? '', nombre: t.turno?.nombre?.split(' - ')[0] ?? '', abierto_en: t.abierto_en ?? null, jefe: t.jefe_apertura?.nombre ?? 'sin nombre', jefe_apertura_id: t.jefe_apertura_id ?? null, estado: t.estado, cerrado_en: t.cerrado_en ?? null, harina: estimada, factor: vivo?.est?.factor != null ? Number(vivo.est.factor) : null }}
          paradas={eventos.filter((e) => e.tipo === 'parada' && !e.anulado_en && e.parada_inicio).map((e) => ({ inicio: e.parada_inicio!, fin: e.parada_fin ?? null }))}
          cifras={{ envasado: kgTexto(r.envasadoKg), detalle: `${unidadesTexto(r) || 'Todavía sin envasado'}${meta ? ` · meta ${meta}` : ''}`, paradaMin: r.paradaMin, paradas: r.paradas }}
          registro={<>{navRegistro}{notas}</>} bitacora={bitacora} equipo={extra}
          silo={vivo?.origen && !linea ? {
            listo: estadoOrigen(vivo.origen).tono === 'verde' && !vivo.origen.aviso,
            contenido: <SiloAlimentacion dentro turnoId={t.id} v={operacion.d.conteo_abierto ? sinSaldos(vivo.origen) : vivo.origen} />,
          } : null}
          his={hisExt ? <HisExtDelTurno turnoId={t.id} v={hisExt} dentro={{ sinSaldo: !!operacion.d.conteo_abierto }} /> : null}
          linea={linea ? <TableroLinea turnoId={t.id} v={linea} abierto={abierto} jefes={jefesAnula} /> : null} />
      ) : (<>
      {estimada ? (
        <div className="tn-cifras t4-cifras-turno pt-cifras">
          <div className="pt-cifra-marca"><small>Producción estimada a silo{vivo?.est?.silo_llenado ? ` · ${vivo.est.silo_llenado.codigo}` : ''}</small>
            <strong>{kgTexto(Number(vivo?.est?.total_kg ?? 0))}</strong>
            <span>{duracion ? `Supuesta con ${horasCortas(Number(vivo?.est?.turno_h ?? duracion.horas))} de turno desde las ${horaLaPaz(duracion.desde)}` : 'Por horas de extrusora'} · entra al stock al cerrar, con las horas anotadas</span></div>
          <div><small>{linea ? 'Mezcla total estimada' : 'Materia prima usada'}</small>
            <strong>{linea ? kgTexto(Number(linea.mezcla_kg ?? 0)) : vivo?.est?.materia_prima_kg != null ? kgTexto(Number(vivo.est.materia_prima_kg)) : '—'}</strong>
            <span>{linea ? `${kgTexto(Number(linea.incorporado_kg ?? 0))} registrados · soya ${kgTexto(Number(linea.soya?.kg ?? 0))} estimada` : materiaPrimaDe || 'Por receta, al cerrar'}</span></div>
          <div><small>Extrusoras · horómetro al abrir</small>
            {(vivo?.extrusoras ?? []).length ? (vivo!.extrusoras.map((x) => (
              <span key={x.id} className="pt-extrusora"><b>{x.nombre}</b> {x.apertura != null ? `${x.apertura.toLocaleString('es-BO', { maximumFractionDigits: 1 })} h` : 'sin lectura'}</span>
            ))) : <span>Sin extrusoras con horómetro</span>}</div>
          <div><small>Paradas y mermas</small><strong className={paradaAbierta ? 'oro' : undefined}>{r.paradaMin} min</strong>
            <span>{r.paradas ? `${r.paradas} parada${r.paradas === 1 ? '' : 's'}` : 'Sin paradas'} · merma {kgTexto(r.descarteKg)}{r.reprocesoKg > 0 ? ` · reproceso ${kgTexto(r.reprocesoKg)}` : ''}</span></div>
        </div>
      ) : (
        <div className={`tn-cifras t4-cifras-turno${!porDia && !estimada ? ' con-mp' : ''}`}>
          <div><small>Envasado{meta ? ` · meta ${meta}` : ''}</small>
            <strong className="verde">{unidadesTexto(r) ? `${unidadesTexto(r)} · ` : ''}{(r.envasadoKg / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t</strong>
            {metaKg > 0 ? <span className="tn-avance" aria-label={`${Math.round((r.envasadoKg / metaKg) * 100)} % de la meta`}><i style={{ width: `${Math.min(100, (r.envasadoKg / metaKg) * 100)}%` }} /></span>
              : <span>{t.linea_producto?.producto_id ? (metaParte ?? 'Sin meta en el plan') : 'La línea no tiene producto asignado (Catálogos → Planta → Líneas).'}</span>}
            {r.transferidoKg > 0 && <span>Subproducto a silo {kgTexto(r.transferidoKg)}</span>}</div>
          <div><small>{nombres.length > 1 ? 'Por calibre' : 'Producto'}</small>
            <strong className="t4-chico">{nombres.length ? nombres.map((n) => `${nombres.length > 1 ? corto(n) : n} ${porProducto.get(n)}`).join(' · ') : '—'}</strong>
            <span>{nombres.length ? (r.bigBags && !r.sacos ? 'big bags' : 'sacos') : 'Todavía sin envasado'}</span></div>
          {!porDia && !estimada && (
            <div><small>Materia prima</small><strong>{kgTexto(r.soyaKg + r.subproductoKg + r.aditivosKg)}</strong>
              <span>Merma {kgTexto(r.descarteKg)} · HIS-EXT {kgTexto(r.hisExtKg)}</span></div>
          )}
          <div><small>Paradas</small><strong className={paradaAbierta ? 'oro' : undefined}>{r.paradaMin} min</strong>
            <span>{r.paradas ? `${r.paradas} parada${r.paradas === 1 ? '' : 's'}${ultimaParada?.motivo?.nombre ? ` · ${ultimaParada.motivo.nombre.toLowerCase()}` : ''}` : 'Sin paradas'}</span></div>
        </div>
      )}

      {vivo?.origen && !linea && activo === 'inicio' && <SiloAlimentacion turnoId={t.id} v={vivo.origen} />}
      {hisExt && activo === 'inicio' && <HisExtDelTurno turnoId={t.id} v={hisExt} />}
      {linea && activo === 'inicio' && <TableroLinea turnoId={t.id} v={linea} abierto={abierto} jefes={jefesAnula} />}

      {extra}

      <div className="tn-cuerpo">
        <section className="tarjeta tn-registrar" aria-labelledby="tn-registrar-titulo">
          <div className="tn-tarjeta-cabeza">
            <h2 id="tn-registrar-titulo">{vencido ? 'Registro bloqueado: cierre el turno vencido' : 'Registrar en el turno'}</h2>
          </div>
          {navRegistro}
          {notas}
          {conForm ? <div className="tn-form">{children}</div>
            : null}
        </section>

        {bitacora}
      </div>
      </>)}
      {abierto && !operacion && <div className="pt-pie-movil"><Link href={`${base}/cerrar`} className={`boton ${vencido ? 'peligro' : ''} tn-cerrar-movil`}>Cerrar el turno</Link></div>}
    </div>
  );
}
