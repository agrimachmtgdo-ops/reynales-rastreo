import AvisoLectura from '@/componentes/AvisoLectura';
import { cierraPorDia, type LineaCierre } from '@/lib/cierreDia';
import { Fragment } from 'react';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import BotonImprimir from '@/componentes/BotonImprimir';
import AutoImprimir from './AutoImprimir';
import ParteImpreso, { type DatosParte } from './ParteImpreso';
import { empresaPublica } from '@/lib/empresa';
import {
  CLAVES_LIMITES_TURNO, CLAVE_PLAZO_REGISTRO, plazoTurnoH, diferenciaTurno, limitesTurno, toleranciaTurno, turnoEstimado, mermaPct, pctSigno,
  SELECT_EVENTO, SELECT_TURNO, ESTADO_TURNO, enCorreccion, fechaLarga, finTexto, haceTexto, horaBolivia, horaConDia, kgTexto,
  presentacionTexto, resumenEventos, turnoAdmiteEventos, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta,
} from '@/lib/turnos';
import { aprobarTurno, devolverTurno, reabrirTurno, terminarCorreccion } from '@/app/planta/acciones';
import type { Balance } from '@/lib/balance';
import TarjetaBalance from '../TarjetaBalance';
import TarjetaOee from '../TarjetaOee';
import { pctOee } from '@/lib/oee';
import type { Oee } from '@/lib/oee';
import type { DatosCosto } from '@/lib/datosCosto';
import type { EnergiaTurno, EstimadoTurno, SiloProducto } from '@/lib/estimado';
import TarjetaEstimado from './TarjetaEstimado';
import TarjetaExcepcion from './TarjetaExcepcion';
import TarjetaOrigen from './TarjetaOrigen';
import { CATEGORIA_HORAS, type OrigenTurno } from '@/lib/origenProduccion';
import { TarjetaBalanceLinea, TarjetaPeriodos, TarjetaTrazaMezcla } from './TarjetaLineaContinua';
import type { BalanceExtrusion, TrazaMezcla } from '@/lib/lineaContinua';
import type { ExcepcionTurno } from '@/lib/excepcionTurno';
import { ORIGEN_HORAS } from '@/lib/dispositivos';
import TarjetaSilosProducto from './TarjetaSilosProducto';
import RegistrosTurno from './RegistrosTurno';
import TarjetaCancelar, { cargarCancelar } from '@/app/planta/TarjetaCancelar';
import { ofreceCancelar, type QuienRegistro } from '@/lib/turnoCancelar';
import { jefesParaAnular } from '@/lib/anulacionFirma';
import {
  balanceSimple, decisionAprobar, oeeImposible, duracionCorta, horarioReal, horometroImposible, minutosParadaEnTurno, paradasEnTurno, periodoTurno,
  producidoTurno, rendimientoPct, separarAlertas, type AlertaTurno, type DuracionBase, type Semaforo,
  compararSensor, horasTexto, textoControles, textoFaltantes, unirFaltantes, type Faltantes, type SensorTurno,
} from '@/lib/revisionTurno';
import { avisoPrincipal, balanceHise, diferenciaFisica, existenciasHise, filasEquipos, motivosOeeProvisional, observaciones as observacionesHise, pendienteHis, TEXTO_BALANCE, textoDevolucion, type RevisionHise } from '@/lib/revisionHise';
import type { SiloComprobado } from '@/lib/origenProduccion';
import AbastecimientoHise from './hise/AbastecimientoHise';
import type { Abastecimiento, OrigenSoya } from '@/lib/origenSoya';
import { lotesPropios } from '@/lib/calidadSalidasServidor';
import { BalanceMasaHise, ConsumosHise, EncabezadoHise, ExistenciasHise, ExtrusorasHise, HisExtHise, lotesPorDictaminar, ObservacionesHise } from './hise/BloquesHise';
import VistaPreviaCorreccion from './hise/VistaPreviaCorreccion';
import { estadoSilo } from '@/lib/origenSoya';
import type { MaximosTurno } from '@/lib/previaCorreccion';
import '../revision.css';

export const dynamic = 'force-dynamic';

/** La vista previa cambia el silo solo si el turno confirmó uno: con varios tramos se corrige en «Abastecimiento». */
function tramoUnico(o: OrigenSoya | null) {
  const xs = (o?.historial ?? []).filter((h) => !h.anulado_en), x = xs[0];
  return o?.activo && xs.length === 1 && x ? { fila: x.id, actual: x.silo, opciones: (o.silos ?? []).filter((s) => s.id !== x.silo_id && estadoSilo(s).elegible).map((s) => ({ id: s.id, codigo: s.codigo })) } : null;
}

/** Etapa 2: rendimiento del turno (rendimiento_turno en la base). */
interface Rendimiento { rendimiento_pct: number | null; con_rango: boolean; min_pct: number | null; max_pct: number | null; pide_motivo: boolean; sin_merma: boolean; aviso: string | null }

/** alertas_turno en la base (fase 2 + encargo B): cada alerta con nivel (rojo / aviso) y si bloquea la aprobación. */
interface AlertasTurno { alertas: AlertaTurno[]; pide_motivo: boolean; texto: string | null; rojas?: number; bloquea?: boolean; propia_sin_rojas?: boolean }
interface Historial { datos?: { resumen?: string; por_que?: string; completo?: string } | null; id: string; accion: string; motivo: string | null; diferencia_pct: number | null; creado_en: string; usuario: { nombre: string } | null }
const ACCION_HISTORIAL: Record<string, string> = {
  aprobado: 'Aprobado', aprobado_con_motivo: 'Aprobado con motivo', corregir: 'Corregir (reabierto)', terminar_correccion: 'Corrección terminada',
  aprobado_excepcional: 'Aprobado por excepción (turno histórico)',
  devuelto: 'Devuelto al jefe', horas: 'Horas corregidas', marcha: 'Marcha corregida', cancelado: 'Cancelado', correccion: 'Dato corregido',
};
const SEMAFORO_TEXTO: Record<Semaforo, string> = { verde: 'Cuadra', ambar: 'Revisar', rojo: 'Fuera de tolerancia', gris: 'Sin datos' };
const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');
const pct1 = (n: number | null | undefined) => (n == null ? '—' : `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`);

/**
 * «Revisar turno» (diseño Subframe «Revisar turno», páginas 21cb6b16 / 2390fb30; observaciones 31 a 43): dos pestañas,
 * Resumen (alertas, cifras de la línea, balance, producción por extrusora, OEE y firmas) y Lo registrado. Una sola duración
 * (apertura a cierre). Con un punto en rojo que bloquea, nadie aprueba; la decisión está en la columna derecha (en el celular,
 * abajo, fija) y no tapa contenido.
 */
export default async function PaginaFichaTurno({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ imprimir?: string; corregir?: string; cancelar?: string; pestana?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data }, { data: ev }, { data: bal }, { data: conf }, his, { data: registro }, { data: porSup }, { data: rend }, { data: alr }, { data: ene }, { data: dur }, { data: quien }, { data: operacion }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle(),
    supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id).order('registrado_en'),
    supabase.rpc('balance_turno', { p_turno: id }),
    supabase.from('configuracion').select('clave, valor').in('clave', [...CLAVES_LIMITES_TURNO, CLAVE_PLAZO_REGISTRO]),
    supabase.from('turnos_historial').select('*, usuario:usuarios(nombre)').eq('turno_id', id).order('creado_en'),
    // Turnos E0: ¿el usuario registró este turno?
    supabase.rpc('registro_turno', { p_turno: id }),
    // J2c: ¿lo registró el supervisor en reemplazo del jefe? (lo aprueba gerencia)
    supabase.rpc('turno_por_supervisor', { p_turno: id }),
    supabase.rpc('rendimiento_turno', { p_turno: id }),
    // Alertas rojas (horómetro mayor que el turno, OEE imposible, balance en rojo) y avisos.
    supabase.rpc('alertas_turno', { p_turno: id }),
    // Energía: el mismo cálculo que la pantalla de cierre (obs. 40).
    supabase.rpc('energia_turno', { p_turno: id }),
    // La duración que calcula la base (turnos anteriores a la duración única conservan su plantilla).
    supabase.rpc('duracion_turno', { p_turno: id }),
    supabase.rpc('turno_quien_registro', { p_turnos: [id] }),
    supabase.rpc('control_activo', { p_clave: 'operacion_turno_v2' }),
  ]);
  if (!data) notFound();
  const rendimiento = rend as Rendimiento | null;
  const alertas = (alr as AlertasTurno | null) ?? null;
  const energia = (ene as EnergiaTurno | null) ?? null;
  const jefesAnula = permisos.operaPlanta ? await jefesParaAnular(supabase) : null;
  // IA1 · Revisor del cierre de turno: diferencias con el ESP32 (con el motivo del jefe) y la nota de la IA.
  const { data: revisionDatos } = await supabase.from('revision_turno').select('estado, nota, diferencias').eq('turno_id', id).maybeSingle();
  const revision = revisionDatos as { estado: string; nota: string | null; diferencias: { clave: string; ok: boolean; texto: string; detalle: string }[] | null } | null;
  const revisionFueraMargen = (revision?.diferencias ?? []).filter((d) => !d.ok);
  const costo = permisos.veCostoPlanta ? (await supabase.rpc('turno_datos_costo', { p_turno: id })).data as DatosCosto | null : null;
  const limites = limitesTurno(conf as { clave: string; valor: unknown }[] | null);
  const historial = (his.error ? [] : his.data ?? []) as unknown as Historial[];
  const balance = bal as Balance | null;
  const oee = (bal as { oee?: (Oee & { imposible?: boolean }) | null } | null)?.oee ?? null;
  const t = data as unknown as TurnoPlanta & { motivo_aprobacion?: string | null; aprobado_fuera_tolerancia?: boolean | null; marcha_desde?: string | null };
  const cancelar = await cargarCancelar(supabase, id, t.estado, permisos);
  const plazoConf = (conf as { clave: string; valor: unknown }[] | null)?.find((c) => c.clave === CLAVE_PLAZO_REGISTRO)?.valor;
  t.plazo_h = plazoTurnoH({ plazo_h: typeof plazoConf === 'number' ? plazoConf : null });
  const venc = vencimientoTurno(t);
  const vencido = venc.estado === 'vencido';
  const correccion = enCorreccion(t);
  const dentroPlazo = venc.fin != null && Date.now() <= venc.fin + plazoTurnoH(t) * 3_600_000;
  const puedeCorregir = permisos.reabreTurnos || (permisos.corrigeTurnosEnPlazo && t.estado === 'cerrado' && dentroPlazo);
  const est = vencido ? { texto: 'Sin cerrar', clase: 'rojo' }
    : correccion ? { texto: `En corrección hasta ${horaBolivia(t.correccion_hasta)}`, clase: 'oro' } : ESTADO_TURNO[t.estado];
  const eventos = (ev ?? []) as unknown as (EventoTurno & { equipo_id?: string | null })[];
  const r = resumenEventos(eventos);
  const tolPct = toleranciaTurno(t, limites);
  const lineaEstimada = turnoEstimado(t);
  const dif = diferenciaTurno(r, tolPct, lineaEstimada);
  const merma = mermaPct(r);
  const mermaAlta = merma != null && merma > limites.mermaAlertaPct;
  const conMotivo = t.estado === 'aprobado' && !!t.motivo_aprobacion;
  const propio = registro === true;
  const { data: lineaDia } = await supabase.from('lineas_planta').select('registro_consumo, cierre_dia_desde').eq('id', t.linea_id).maybeSingle();
  const porDia = cierraPorDia(lineaDia as LineaCierre | null, t.fecha);
  const { data: est3 } = await supabase.rpc('estimado_turno', { p_turno: t.id });
  const estimado = (est3 as EstimadoTurno | null)?.aplica ? (est3 as EstimadoTurno) : null;
  const silosProducto = estimado ? ((await supabase.rpc('silos_producto_linea', { p_linea: t.linea_id })).data as SiloProducto[] | null) : null;
  // Auditoría de turnos · Fase A: lo que falta anotar (bloquea «Aprobar» en pantalla, como en la base) y las horas
  // de marcha que midió el sensor (ESP32) en el horario del turno, para compararlas con las anotadas.
  const [{ data: falt }, { data: sens }] = estimado
    ? await Promise.all([supabase.rpc('faltantes_cierre_turno', { p_turno: t.id }), supabase.rpc('marcha_sensor_turno', { p_turno: t.id })])
    : [{ data: null }, { data: null }];
  // Extrusión continua: balance y trazabilidad de la línea. Turno histórico sin horas: aprobación excepcional.
  const [{ data: bl }, { data: exc }] = estimado
    ? await Promise.all([supabase.rpc('turno_balance_extrusion', { p_turno: t.id }), supabase.rpc('turno_excepcion_ver', { p_turno: t.id })])
    : [{ data: null }, { data: null }];
  // Origen de las horas (medidas, declaradas, estimadas) y si la producción tiene un control físico posterior.
  const { data: ori } = estimado ? await supabase.rpc('turno_origen_produccion', { p_turno: t.id }) : { data: null };
  const origen = (ori as OrigenTurno | null)?.aplica ? (ori as OrigenTurno) : null;
  const categoria = new Map((origen?.horas ?? []).map((h) => [h.id, CATEGORIA_HORAS[h.categoria]]));
  const linea = (bl as BalanceExtrusion | null)?.activo ? (bl as BalanceExtrusion) : null;
  const traza = linea ? ((await supabase.rpc('turno_trazabilidad_mezcla', { p_turno: t.id })).data as TrazaMezcla | null) : null;
  const excepcion = (exc as ExcepcionTurno | null)?.susceptible ? (exc as ExcepcionTurno) : null;
  // Harina integral (HISE): consumos con su método, HIS-EXT, silos, lotes y avances. Sin la migración, sigue la pantalla anterior.
  const [{ data: rh }, { data: comp }] = estimado && !linea
    ? await Promise.all([supabase.rpc('turno_revision_ver', { p_turno: t.id }), supabase.rpc('produccion_calculada_comprobada')])
    : [{ data: null }, { data: null }];
  const hise = (rh as RevisionHise | null)?.aplica ? (rh as RevisionHise) : null;
  // Quien trabajó en un lote de HIS-EXT no lo dictamina: se avisa antes de pulsar.
  const propiosHis = await lotesPropios(supabase, hise ? lotesPorDictaminar(hise).map((l) => l.lote_id!) : [], 'dictaminar');
  // Origen de la soya por silo y lote. Sin la migración, no se muestra el bloque.
  // Tiempo posible de cada extrusora. Sin la migración, la tarjeta sigue como estaba y no se ofrece la vista previa.
  const [{ data: osoya }, { data: abast }, { data: maxi }] = hise
    ? await Promise.all([supabase.rpc('turno_origen_soya_ver', { p_turno: t.id }), supabase.rpc('turno_abastecimiento_ver', { p_turno: t.id }), supabase.rpc('turno_horas_maximas', { p_turno: t.id })])
    : [{ data: null }, { data: null }, { data: null }];
  const maximos = (maxi as MaximosTurno | null)?.equipos?.length ? (maxi as MaximosTurno) : null;
  const origenSoya = (osoya as OrigenSoya | null)?.aplica ? (osoya as OrigenSoya) : null;
  const provisional = !!hise && (pendienteHis(hise) > 0 || (!!origenSoya?.activo && Number(origenSoya.reparto?.sin_silo_kg ?? 0) > 0));
  // Fase B: los controles del cierre (equipo, paradas del sensor, borrador de mermas) también se piden para aprobar.
  const { data: ctrl } = t.estado === 'cerrado' ? await supabase.rpc('controles_pendientes_turno', { p_turno: t.id }) : { data: null };
  const faltanDatos = unirFaltantes(textoFaltantes(falt as Faltantes | null), textoControles(ctrl));
  const sensor = new Map(((sens as SensorTurno[] | null) ?? []).map((x) => [x.equipo_id, x]));
  const hrefDia = `/produccion/turnos/cierre?linea=${t.linea_id}&fecha=${t.fecha}`;
  const cerrado = t.estado !== 'abierto';
  const rendRevisar = cerrado && !provisional && !!rendimiento?.pide_motivo;
  const admite = turnoAdmiteEventos(t);

  // Una sola duración (obs. 31): de la apertura (o «la línea corrió desde») al cierre.
  const durBase = (dur as DuracionBase | null) ?? null;
  const periodo = periodoTurno(t, Date.now(), durBase);
  const horario = horarioReal(t, durBase);
  const duracion = duracionCorta(periodo.minutos);
  const paradas = paradasEnTurno(eventos, periodo);
  const producido = producidoTurno(r, lineaEstimada);
  const siloLlenado = eventos.find((e) => e.tipo === 'llenado' && !e.anulado_en)?.silo?.codigo ?? estimado?.asiento?.silo ?? null;
  const entraKg = r.soyaKg + r.subproductoKg + r.aditivosKg;
  const silosEntrada = [...new Set(eventos.filter((e) => e.tipo === 'consumo' && !e.anulado_en && e.silo?.codigo).map((e) => e.silo!.codigo))];
  const mermaTotal = r.mermaKg + r.mermaEstimadaKg;
  const bal2 = balanceSimple({ entraKg, salidaKg: producido.kg + r.transferidoKg, mermaKg: mermaTotal, toleranciaPct: tolPct });
  const rendimientoSilo = rendimientoPct(producido.kg, entraKg);

  const { rojas, avisos, bloquean } = separarAlertas(cerrado ? alertas?.alertas : []);
  const horometroRojo = rojas.some((a) => a.clave === 'aprobar_horometro_imposible');
  const extrusoras = estimado?.extrusoras ?? [];
  const horasRojas = new Set(!horometroRojo ? [] : horometroImposible(extrusoras.map((x) => ({ nombre: x.nombre, apertura: x.horometro_apertura ?? null, cierre: x.horometro_cierre ?? null })), periodo.minutos).map((x) => x.nombre));
  const alertaRevisar = cerrado && !!alertas?.pide_motivo;
  const decision = decisionAprobar({
    cerrado: t.estado === 'cerrado', correccion, porDia, apruebaTurnos: permisos.apruebaTurnos, esAdmin: permisos.reabreTurnos, propio,
    rojas, propiaSinRojas: !!alertas?.propia_sin_rojas, otrosMotivos: dif.fuera || rendRevisar || alertaRevisar,
    porSupervisor: porSup === true, esGerencia: permisos.perfiles.includes('gerencia'), faltanDatos,
  });
  const limite = t.estado === 'cerrado' && t.cerrado_en ? Date.parse(t.cerrado_en) + 2 * 3_600_000 : null;

  const nombreLinea = t.linea?.nombre ?? '';
  const nombreTurno = t.turno?.nombre?.split(' - ')[0] ?? '';
  const pestana = sp.pestana === 'registrado' ? 'registrado' : 'resumen';
  const urlPestana = (p: string) => `/produccion/turnos/${t.id}${p === 'resumen' ? '' : `?pestana=${p}`}`;
  const oculta = (p: string) => (pestana === p ? 'rv-pestana' : 'rv-pestana rv-pestana-oculta');
  const tol = tolPct.toLocaleString('es-BO');

  // Avisos de estado (uno a la vez): sin cerrar, en corrección, aprobado (en verde, obs. 43), cierre del día.
  const aviso = vencido && venc.fin != null ? (
    <div role="alert" className="rv-alerta rojo">
      <strong>Sin cerrar: terminó a las {finTexto(venc.fin, t.fecha)} ({haceTexto(venc.pasadoMin)})</strong>
      <p>El turno ya no acepta registros y la línea no puede abrir el siguiente. El jefe debe cerrarlo con su PIN.</p>
      <Link href={`/planta/${t.id}/cerrar`} className="boton peligro boton-chico">Cerrar turno</Link>
    </div>
  ) : correccion ? (
    <div role="status" className="rv-alerta ambar">
      <strong>En corrección{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}{t.motivo_reapertura ? ` · «${t.motivo_reapertura}»` : ''}</strong>
      <p>El turno sigue cerrado y la línea trabaja con normalidad. Hasta las {horaBolivia(t.correccion_hasta)} se pueden agregar o anular registros{permisos.operaPlanta ? <> en <Link href={`/planta/${t.id}`}>el registro del turno</Link></> : null}; después vuelve a «Por aprobar».</p>
    </div>
  ) : t.estado === 'aprobado' ? (
    <div role="status" className="rv-alerta verde" id="aprobacion">
      <strong>Aprobado{conMotivo ? ' con motivo' : ''} · {t.aprobador?.nombre ?? 'Producción'}{t.aprobado_en ? ` · ${horaConDia(t.aprobado_en, t.fecha)}` : ''}</strong>
      {conMotivo && <p>«{t.motivo_aprobacion}»</p>}
    </div>
  ) : t.estado === 'cerrado' && porDia ? (
    <div role="status" className="rv-alerta neutro">
      <strong>Se aprueba con el Cierre del día.</strong> La salida y las mermas vienen del cierre del día, repartidas según lo envasado. <Link href={hrefDia}>Ir al cierre del día ›</Link>
    </div>
  ) : null;

  // Cifras de la línea (obs. 33 y 39): en harina, al silo, materia prima, rendimiento al silo, merma y paradas.
  const cifraParadas = (
    <div className="rv-cifra"><small>Paradas</small><strong className={paradas.minutos >= limites.paradaAmbarMin ? 'ambar' : undefined}>{paradas.minutos} min</strong>
      <span>{paradas.cantidad === 0 ? 'Sin paradas' : paradas.recortadas ? `${paradas.minutos} de ${paradas.registrados} min registrados: el resto cae fuera del turno` : `${paradas.cantidad} parada${paradas.cantidad === 1 ? '' : 's'}`}</span></div>
  );
  const cifraMp = (
    <div className="rv-cifra"><small>Materia prima</small><strong>{lineaEstimada ? '≈ ' : ''}{kgTexto(entraKg)}</strong>
      <span>{porDia ? 'Repartida del Cierre del día' : [silosEntrada.length ? `Silo ${silosEntrada.join(', ')}` : null, lineaEstimada ? (linea ? 'soya estimada, resto registrado' : 'por receta') : null].filter(Boolean).join(' · ') || 'Sin consumos'}</span></div>
  );
  const cifraMerma = (
    <div className="rv-cifra"><small>Merma</small><strong className={mermaAlta ? 'rojo' : undefined}>{kgTexto(r.descarteKg)}</strong>
      <span>{merma != null ? `${pct1(merma)} de la materia prima` : 'Descarte'}{mermaAlta ? ` · más de ${limites.mermaAlertaPct.toLocaleString('es-BO')} %: revisar` : ''}</span></div>
  );
  const cifras = lineaEstimada ? (
    <div className="rv-cifras">
      <div className="rv-cifra"><small>Al silo</small><strong className={horometroRojo ? 'rojo' : 'verde'}>{kgTexto(producido.kg)}</strong>
        <span>{horometroRojo ? 'Depende del horómetro en rojo' : siloLlenado ? `Silo ${siloLlenado} · por horas de extrusora` : 'Por horas de extrusora'}</span></div>
      {cifraMp}
      <div className="rv-cifra"><small>Rendimiento al silo</small><strong>{pct1(rendimientoSilo)}</strong><span>Al silo ÷ materia prima</span></div>
      {cifraMerma}
      {cifraParadas}
    </div>
  ) : (
    <div className="rv-cifras">
      <div className="rv-cifra"><small>Envasado</small><strong className="verde">{kgTexto(r.envasadoKg)}</strong>
        <span>{[unidadesTexto(r), rendimientoSilo != null ? `${pct1(rendimientoSilo)} de la materia prima` : null, r.transferidoKg ? `a silo ${kgTexto(r.transferidoKg)}` : null].filter(Boolean).join(' · ') || 'Sin envasado'}</span></div>
      {cifraMp}
      {cifraMerma}
      <div className="rv-cifra"><small>HIS-EXT</small><strong>{kgTexto(r.hisExtKg)}</strong><span>Aprovechable al silo HIS, no es pérdida</span></div>
      {cifraParadas}
    </div>
  );

  // Balance del turno (obs. 32): entró = salida + merma + diferencia, con semáforo de la tolerancia de la línea.
  // Harina integral: una sola lista de observaciones y un balance que no se da por definitivo con consumos por declarar.
  const jefe = t.jefe_cierre?.nombre ?? t.jefe_apertura?.nombre ?? null;
  const comprobados = Array.isArray(comp) ? (comp as SiloComprobado[]) : [];
  const conControl = !!origen?.silos?.length && origen.silos.every((x) => x.control);
  const fisica = hise && conControl ? diferenciaFisica(hise, comprobados) : null;
  // Comprobada: el silo tiene control antes y después, y lo contado confirma lo calculado.
  const comprobada = conControl && fisica != null && Math.abs(fisica.pct) <= tolPct;
  const equiposHise = hise ? filasEquipos(hise, estimado, energia, origen, (eid) => eventos.filter((e) => e.tipo === 'parada' && !e.anulado_en && e.equipo_id === eid).reduce((s, e) => s + minutosParadaEnTurno(e, periodo), 0)) : [];
  // Aprobado el turno, solo queda el registro de lo resuelto.
  const obsHise = (hise ? observacionesHise({ v: hise, alertas: cerrado ? alertas?.alertas ?? [] : [], faltanDatos: cerrado ? faltanDatos : null, jefe, equipos: equiposHise, fisica, toleranciaPct: tolPct }) : [])
    .filter((o) => t.estado !== 'aprobado' || o.estado === 'resuelto');
  const masa = hise ? balanceHise({ v: hise, estimado, produccionKg: producido.kg, mermaKg: mermaTotal, toleranciaPct: tolPct, comprobada, abierto: !cerrado }) : null;
  const pideDevolver = puedeCorregir && cerrado && !correccion;
  const hrefDevolver = `/produccion/turnos/${t.id}?corregir=1#corregir`;
  const avisoHise = hise && cerrado && t.estado !== 'aprobado' ? avisoPrincipal({ v: hise, obs: obsHise, puedeDevolver: pideDevolver, jefe }) : null;
  const mermasHise = eventos.filter((e) => e.tipo === 'merma' && !e.anulado_en).map((e) => `${e.motivo?.nombre ?? 'Merma'} ${kgTexto(Number(e.kg ?? 0))}`).join(' · ');

  const tarjetaBalance = (
    <div className="rv-tarjeta">
      <div className="rv-tarjeta-cabeza">
        <h3>Balance del turno</h3>
        {cerrado && !porDia && <span className={`rv-insignia ${bal2.semaforo}`}>{SEMAFORO_TEXTO[bal2.semaforo]}{bal2.diferenciaPct != null ? ` · ${pctSigno(bal2.diferenciaPct)}` : ''}</span>}
      </div>
      {porDia ? <p className="rv-nota">En esta línea el balance es el del Cierre del día: <Link href={hrefDia}>ir al cierre del día ›</Link></p> : (<>
        <div className="rv-ecuacion">
          <div><small>Entró</small><strong>{n0(entraKg)}</strong><span>Materia prima</span></div>
          <b aria-hidden="true">=</b>
          <div><small>{producido.alSilo ? 'Al silo' : 'Envasado'}</small><strong>{n0(producido.kg + r.transferidoKg)}</strong><span>{producido.alSilo ? siloLlenado ?? 'Silo de producto' : r.transferidoKg ? 'con lo pasado a silo' : 'Producto'}</span></div>
          <b aria-hidden="true">+</b>
          <div><small>{r.hisExtKg > 0 ? 'Merma y HIS-EXT' : 'Merma'}</small><strong>{n0(mermaTotal)}</strong><span>{r.hisExtKg > 0 ? `HIS-EXT ${n0(r.hisExtKg)}` : 'Descarte'}</span></div>
          <b aria-hidden="true">+</b>
          <div className={`rv-ec-dif ${t.estado === 'abierto' ? 'gris' : bal2.semaforo}`}><small>Diferencia</small><strong>{t.estado === 'abierto' ? '—' : n0(bal2.diferenciaKg)}</strong>
            <span>{t.estado === 'abierto' ? 'Al cerrar' : pct1(bal2.diferenciaPct)}</span></div>
        </div>
        <p className="rv-nota">Verde hasta ±{tol} % (tolerancia de la línea), ámbar hasta ±{bal2.rojoDesdePct.toLocaleString('es-BO')} %, rojo por encima.{lineaEstimada ? ' En harina la salida del turno es el silo; el envasado se mide en su propia pantalla.' : ''}</p>
      </>)}
    </div>
  );

  // Producción por extrusora (obs. 35): tabla compacta; el cálculo completo, plegado.
  const energiaDe = (eid: string) => energia?.equipos.find((x) => x.id === eid)?.kwh ?? null;
  const paradasDe = (eid: string) => {
    const suyas = eventos.filter((e) => e.tipo === 'parada' && !e.anulado_en && e.equipo_id === eid);
    return { dentro: suyas.reduce((s, e) => s + minutosParadaEnTurno(e, periodo), 0), registrados: suyas.reduce((s, e) => s + Number(e.minutos ?? 0), 0) };
  };
  const tablaExtrusoras = estimado && extrusoras.length > 0 ? (
    <div className="rv-tarjeta">
      <div className="rv-tarjeta-cabeza"><h3>Producción por extrusora</h3><span className="rv-nota">Turno de {duracion}</span></div>
      <div className="rv-tabla-envoltura"><table className="rv-tabla">
        <thead><tr><th>Extrusora</th><th className="num">Horas anotadas</th><th className="num">Sensor</th><th className="num">Horómetro</th><th className="num">Paradas</th><th className="num">Al silo (estimado)</th><th className="num">Energía</th></tr></thead>
        <tbody>{extrusoras.map((x) => {
          const p = paradasDe(x.id);
          const kwh = energiaDe(x.id);
          const rojo = horometroRojo && horasRojas.has(x.nombre);
          const sen = sensor.get(x.id);
          const comp = compararSensor(x.horas_efectivas ?? null, sen ?? null);
          return (
            <tr key={x.id}>
              <td><strong>{x.nombre}</strong>{x.fuente && <small className={categoria.get(x.id)?.clase === 'oro' ? 'oro' : undefined}>{categoria.has(x.id) ? `Horas ${categoria.get(x.id)!.texto.toLowerCase()}` : ORIGEN_HORAS[x.fuente]?.texto}</small>}</td>
              <td data-etiqueta="Horas anotadas" className={`num${x.horas_efectivas == null && x.fuente !== 'desconocido' ? ' rojo' : ''}`}>{x.horas_efectivas != null ? horasTexto(Number(x.horas_efectivas)) : x.fuente === 'desconocido' ? 'Sin registro histórico' : 'Sin anotar'}
                {x.arranque && x.parada && <small>{horaBolivia(x.arranque)} a {horaBolivia(x.parada)}{x.registrado_por ? ` · ${x.registrado_por}` : ''}</small>}</td>
              <td data-etiqueta="Sensor" className={`num${comp.aviso ? ' oro' : ''}`}>{sen ? horasTexto(sen.marcha_h) : '—'}
                {comp.texto && <small>{comp.texto}</small>}</td>
              <td data-etiqueta="Horómetro" className={`num${rojo ? ' rojo' : ''}`}>{x.horometro_h != null ? `${Number(x.horometro_h).toLocaleString('es-BO', { maximumFractionDigits: 2 })} h` : x.horometro ? 'Sin lectura' : '—'}
                {rojo && <small>más que el turno ({duracion})</small>}</td>
              <td data-etiqueta="Paradas" className="num">{p.registrados ? (p.dentro === p.registrados ? `${p.dentro} min` : `${p.dentro} de ${p.registrados} min`) : '—'}</td>
              <td data-etiqueta="Al silo" className="num">{kgTexto(Number(x.kg))}</td>
              <td data-etiqueta="Energía" className="num">{kwh != null ? `${Number(kwh).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kWh` : '—'}</td>
            </tr>
          );
        })}</tbody>
      </table></div>
      <details className="rv-ayuda">
        <summary>Cómo se calculó y silos de producto</summary>
        <div className="rv-detalle-calculo">
          <TarjetaEstimado e={estimado} turnoId={t.id} opera={permisos.operaPlanta} />
          {silosProducto && <TarjetaSilosProducto silos={silosProducto} />}
        </div>
      </details>
    </div>
  ) : null;

  // Línea de tiempo de firmas (obs. 42): Abrió, Cerró, Recibió (pendiente aparte, obs. 43) y Aprobó.
  const pasos = [
    { titulo: 'Abrió', hecho: true, texto: `${t.jefe_apertura?.nombre ?? ''} · ${horaConDia(t.abierto_en, t.fecha)}` },
    { titulo: 'Cerró y entregó', hecho: !!t.cerrado_en, texto: t.jefe_cierre ? `${t.jefe_cierre.nombre} · ${horaConDia(t.cerrado_en, t.fecha)}` : 'Sigue abierto' },
    ...(cerrado ? [{ titulo: 'Recibió', hecho: !!t.jefe_recibio, texto: t.jefe_recibio ? `${t.jefe_recibio.nombre}${t.recibido_en ? ` · ${horaConDia(t.recibido_en, t.fecha)}` : ''}` : 'Pendiente: el jefe del turno siguiente' }] : []),
    { titulo: 'Aprobó', hecho: !!t.aprobado_en, texto: t.aprobado_en ? `${t.aprobador?.nombre ?? 'Producción'} · ${horaConDia(t.aprobado_en, t.fecha)}${conMotivo ? ' · con motivo' : ''}` : 'Pendiente' },
  ];
  const firmas = (
    <div className="rv-tarjeta">
      <div className="rv-tarjeta-cabeza"><h3>Firmas</h3>{t.registro_tardio && <span className="rv-insignia ambar">Registro tardío</span>}</div>
      <ol className="rv-tiempo">
        {pasos.map((p) => <li key={p.titulo} className={p.hecho ? 'hecho' : 'pendiente'}><strong>{p.titulo}</strong><span>{p.texto}</span></li>)}
      </ol>
    </div>
  );

  const decisionTarjeta = decision.muestra ? (
    <div className={`rv-tarjeta rv-decision${decision.puede ? '' : ' bloqueada'} no-imprimir`} id="aprobar">
      <h3>Decisión</h3>
      {decision.razon ? <p className={`rv-alerta-linea ${bloquean.length ? 'rojo' : 'ambar'}`}>{decision.razon}</p>
        : decision.pideMotivo ? <p className="rv-alerta-linea ambar">{rojas.length ? 'Hay alertas en rojo: para aprobar, escriba el motivo.' : propio ? 'Usted registró este turno: como administrador puede aprobarlo con motivo («Aprobación propia»).' : dif.fuera ? `Diferencia fuera de ±${tol} %: escriba el motivo.` : 'Para aprobar, escriba el motivo. Quedará con su nombre en el historial.'}</p>
          : <p className="rv-nota">{limite != null && limite > Date.now() ? `La línea puede corregirlo hasta las ${horaBolivia(new Date(limite).toISOString())}. Si aprueba ahora, ya no podrá corregirse.` : 'Después de aprobar, solo el administrador puede corregirlo, con motivo.'}</p>}
      {decision.puede ? (
        <FormularioAccion accion={aprobarTurno.bind(null, t.id)} boton={decision.pideMotivo ? 'Aprobar con motivo' : 'Aprobar turno'} clase="rv-decision-form" claseBoton="boton">
          {decision.pideMotivo ? <label><span className="solo-lector">Motivo</span><input name="motivo" required minLength={5} maxLength={300} placeholder="Motivo (obligatorio)" autoComplete="off" /></label> : null}
        </FormularioAccion>
      ) : <button type="button" className="boton" disabled aria-disabled="true">🔒 Aprobar turno</button>}
      {puedeCorregir && !correccion && <Link href={`/produccion/turnos/${t.id}?corregir=1#corregir`} className="boton secundario">Devolver al jefe para corregir</Link>}
      {cerrado && !t.jefe_recibio && <p className="rv-nota">La recepción del turno siguiente sigue pendiente; no frena la aprobación.</p>}
      {!decision.puede && bloquean.length > 0 && <p className="rv-nota">Aprobar se habilita cuando no quedan puntos en rojo.</p>}
    </div>
  ) : null;

  // Parte impreso (diseño Subframe «Parte del turno - impresión A4 (hoja 1)», 14-dic-2026): una hoja A4 que solo
  // aparece al imprimir; la pantalla no cambia. Ronald eligió solo la hoja 1 (sin el anexo de registros).
  const { data: claims } = await supabase.auth.getClaims();
  const imprime = claims?.claims?.sub ? (await supabase.from('usuarios').select('nombre').eq('id', claims.claims.sub).maybeSingle()).data?.nombre ?? null : null;
  const ahora = new Date().toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false });
  const fechaCorta = `${t.fecha.slice(8, 10)}/${t.fecha.slice(5, 7)}/${t.fecha.slice(0, 4)}`;
  const estadoImpreso = t.estado === 'aprobado' && conMotivo ? 'Aprobado con motivo' : est.texto;
  const kgN = (n: number) => `${n0(n)} kg`;
  const cifrasImpresas: { etiqueta: string; valor: string; detalle: string; clase?: string }[] = lineaEstimada ? [
    { etiqueta: 'Al silo', valor: kgN(producido.kg), detalle: siloLlenado ? `Silo ${siloLlenado} · por horas` : 'Por horas de extrusora', clase: horometroRojo ? 'rojo' : 'verde' },
    { etiqueta: 'Materia prima', valor: `≈ ${kgN(entraKg)}`, detalle: silosEntrada.length ? `Por receta · ${silosEntrada.length} silo${silosEntrada.length === 1 ? '' : 's'}` : 'Por receta' },
    provisional ? { etiqueta: 'Rendimiento', valor: 'Provisional', detalle: 'Falta declarar HIS-EXT', clase: 'ambar' } : { etiqueta: 'Rendimiento', valor: pct1(rendimientoSilo), detalle: 'Al silo ÷ materia prima' },
    { etiqueta: 'Merma', valor: kgN(r.descarteKg), detalle: merma != null ? `${pct1(merma)} de la materia prima` : 'Descarte', clase: mermaAlta ? 'rojo' : undefined },
    { etiqueta: 'Paradas', valor: `${paradas.minutos} min`, detalle: paradas.cantidad === 0 ? 'Sin paradas' : `${paradas.cantidad} parada${paradas.cantidad === 1 ? '' : 's'}`, clase: paradas.minutos >= limites.paradaAmbarMin ? 'ambar' : undefined },
  ] : [
    { etiqueta: 'Envasado', valor: kgN(r.envasadoKg), detalle: unidadesTexto(r) || 'Sin envasado', clase: 'verde' },
    { etiqueta: 'Materia prima', valor: kgN(entraKg), detalle: porDia ? 'Repartida del cierre del día' : silosEntrada.length ? `Silo ${silosEntrada.join(', ')}` : 'Sin consumos' },
    { etiqueta: 'Merma', valor: kgN(r.descarteKg), detalle: merma != null ? `${pct1(merma)} de la materia prima` : 'Descarte', clase: mermaAlta ? 'rojo' : undefined },
    { etiqueta: 'HIS-EXT', valor: kgN(r.hisExtKg), detalle: 'Aprovechable, no es pérdida' },
    { etiqueta: 'Paradas', valor: `${paradas.minutos} min`, detalle: paradas.cantidad === 0 ? 'Sin paradas' : `${paradas.cantidad} parada${paradas.cantidad === 1 ? '' : 's'}`, clase: paradas.minutos >= limites.paradaAmbarMin ? 'ambar' : undefined },
  ];
  const seccionesImpresas = seccionesEntroSalio({ eventos, r, abierto: t.estado === 'abierto', porDia, estimado: lineaEstimada, linea: !!linea,
    nombres: hise ? new Map(hise.consumos.flatMap((c) => (c.producto ? [[c.id, c.producto] as const] : []))) : undefined });
  const difImpresa = { ...diferenciaEs(r, lineaEstimada, t.estado === 'abierto', porDia, bal2.diferenciaKg, bal2.diferenciaPct, !!linea),
    ...(provisional ? { valor: 'Provisional: faltan consumos por declarar' } : {}) };
  const observaciones: { etiqueta: string; texto: string; clase?: string }[] = [
    ...rojas.map((a) => ({ etiqueta: 'En rojo', texto: `${a.texto}${a.bloquea ? '' : ' (pide motivo)'}`, clase: 'rojo' })),
    ...avisos.map((a) => ({ etiqueta: 'Aviso', texto: a.texto, clase: 'ambar' })),
    ...(hise?.avances ?? []).filter((a) => a.estado === 'justificado').map((a) => ({ etiqueta: 'Silo', texto: `${a.clave.replace('silo:', '')} sobre su capacidad, justificado por ${a.por ?? 'Producción'}: «${a.nota}»` })),
    ...(rendRevisar ? [{ etiqueta: 'Rendimiento', texto: `Rendimiento de ${rendimiento?.rendimiento_pct == null ? '—' : pct1(Number(rendimiento.rendimiento_pct))}: revisar consumo y mermas${rendimiento?.sin_merma ? ' (sin mermas registradas)' : ''}.`, clase: 'ambar' }] : []),
    ...(vencido && venc.fin != null ? [{ etiqueta: 'Estado', texto: `Sin cerrar: terminó a las ${finTexto(venc.fin, t.fecha)}.`, clase: 'rojo' }] : []),
    ...(correccion ? [{ etiqueta: 'Estado', texto: `En corrección hasta las ${horaBolivia(t.correccion_hasta)}${t.motivo_reapertura ? ` · «${t.motivo_reapertura}»` : ''}.`, clase: 'ambar' }] : []),
    ...(t.estado === 'cerrado' && porDia ? [{ etiqueta: 'Estado', texto: 'Se aprueba con el Cierre del día.' }] : []),
    { etiqueta: 'Novedades', texto: t.novedades ?? 'Sin novedades.' },
    { etiqueta: 'Aprobación', texto: t.aprobado_en ? `${conMotivo ? 'Aprobado con motivo' : 'Aprobado'} por ${t.aprobador?.nombre ?? 'Producción'} · ${horaConDia(t.aprobado_en, t.fecha)}${conMotivo ? ` · «${t.motivo_aprobacion}»` : ''}` : 'Pendiente' },
  ];
  const firmasImpresas = [
    { titulo: 'Entregó (jefe de turno)', nombre: t.jefe_cierre?.nombre ?? t.jefe_apertura?.nombre ?? '—',
      detalle: `Abrió ${horaConDia(t.abierto_en, t.fecha)}${t.cerrado_en ? ` · Cerró ${horaConDia(t.cerrado_en, t.fecha)}` : ' · sigue abierto'}` },
    { titulo: 'Recibió (turno siguiente)', nombre: t.jefe_recibio?.nombre ?? 'Pendiente',
      detalle: t.jefe_recibio ? (t.recibido_en ? horaConDia(t.recibido_en, t.fecha) : '') : 'Nombre y hora a mano' },
    { titulo: 'Aprobó (producción)', nombre: t.aprobado_en ? t.aprobador?.nombre ?? 'Producción' : 'Pendiente',
      detalle: t.aprobado_en ? `${horaConDia(t.aprobado_en, t.fecha)}${conMotivo ? ' · con motivo' : ''}` : 'Nombre y fecha a mano' },
  ];
  const empresa = await empresaPublica();
  const datosParte: DatosParte = {
    empresa: { nombre: empresa.nombre_corto, logo: empresa.logo_url },
    estado: { texto: estadoImpreso, clase: t.estado === 'aprobado' ? 'verde' : est.clase },
    linea: nombreLinea, fechaCorta, fechaLarga: fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase()),
    turno: nombreTurno, horario: `${horario} (${duracion})`, jefe: t.jefe_apertura?.nombre ?? '—',
    cifras: cifrasImpresas,
    balance: porDia || linea ? null : {
      sello: masa ? { texto: TEXTO_BALANCE[masa.estado].sello, clase: TEXTO_BALANCE[masa.estado].clase } : cerrado ? { texto: `${SEMAFORO_TEXTO[bal2.semaforo]}${bal2.diferenciaPct != null ? ` · ${pctSigno(bal2.diferenciaPct)}` : ''}`, clase: bal2.semaforo } : null,
      partes: [
        { etiqueta: 'Entró', valor: n0(entraKg), detalle: 'Materia prima' },
        { etiqueta: producido.alSilo ? 'Al silo' : 'Envasado', valor: n0(producido.kg + r.transferidoKg),
          detalle: producido.alSilo ? siloLlenado ?? 'Silo de producto' : r.transferidoKg ? 'con lo pasado a silo' : 'Producto' },
        { etiqueta: r.hisExtKg > 0 ? 'Merma y HIS-EXT' : 'Merma', valor: n0(mermaTotal), detalle: r.hisExtKg > 0 ? `HIS-EXT ${n0(r.hisExtKg)}` : 'Descarte' },
        ...(masa?.diferenciaKg != null ? [{ etiqueta: 'Pérdida prevista', valor: n0(masa.perdidaPrevistaKg), detalle: 'No medida' }] : []),
      ],
      diferencia: t.estado === 'abierto' || provisional ? { etiqueta: 'Diferencia', valor: '—', detalle: provisional ? 'Balance provisional' : 'Al cerrar', clase: 'gris' }
        : masa ? { etiqueta: 'Diferencia', valor: n0(masa.diferenciaKg ?? 0), detalle: pct1(masa.diferenciaPct), clase: masa.semaforo }
        : { etiqueta: 'Diferencia', valor: n0(bal2.diferenciaKg), detalle: pct1(bal2.diferenciaPct), clase: bal2.semaforo },
      nota: `Verde hasta ±${tol} % (tolerancia de la línea), ámbar hasta ±${bal2.rojoDesdePct.toLocaleString('es-BO')} %, rojo por encima.${lineaEstimada ? ' En harina la salida del turno es el silo; el envasado se mide en su propia pantalla.' : ''}`,
    },
    secciones: seccionesImpresas.map((sec) => ({
      titulo: sec.titulo, total: n0(sec.kg), clase: sec.clase, vacio: sec.vacio,
      filas: sec.filas.map((f) => ({ clave: f.clave, texto: [f.titulo, f.detalle, f.n > 1 ? `${f.n} registros` : ''].filter(Boolean).join(' · '), kg: n0(f.kg) })),
    })),
    diferencia: difImpresa,
    equipos: extrusoras.map((x) => {
      const p = paradasDe(x.id);
      const kwh = energiaDe(x.id);
      return {
        id: x.id, nombre: x.nombre, horasRojo: horometroRojo && horasRojas.has(x.nombre),
        horas: x.horometro_h != null ? `${Number(x.horometro_h).toLocaleString('es-BO', { maximumFractionDigits: 1 })} h`
          : hise && x.horas_efectivas != null ? `${Number(x.horas_efectivas).toLocaleString('es-BO', { maximumFractionDigits: 2 })} h decl.` : '—',
        paradas: p.registrados ? `${p.dentro} min` : '—', kg: n0(Number(x.kg)),
        kwh: kwh != null ? Number(kwh).toLocaleString('es-BO', { maximumFractionDigits: 0 }) : '—',
      };
    }),
    oee: oee ? { oee: oeeImposible(oee) ? 'No se calcula' : `${pctOee(oee.oee)}${hise && motivosOeeProvisional(hise, equiposHise, comprobada).length ? ' (prov.)' : ''}`, disponibilidad: pctOee(oee.disponibilidad_pct), desempeno: pctOee(oee.desempeno_pct), calidad: pctOee(oee.calidad_pct) } : null,
    observaciones, firmas: firmasImpresas,
    pie: `Impreso el ${ahora}${imprime ? ` por ${imprime}` : ''} · ${empresa.nombre_corto}`,
  };

  return (
    <>
    <AvisoLectura />
    <section className={`rp-pagina rv-pagina${decision.muestra ? ' con-decision' : ''}`}>
      <header className="rv-cabecera">
        <div>
          <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/turnos">Turnos</Link> › <span>{nombreLinea} {t.fecha.slice(8, 10)}/{t.fecha.slice(5, 7)}</span></p>
          <h1>Revisar turno · {nombreLinea} <span className={`rp-pildora ${est.clase}`}>{est.texto}</span></h1>
          {!hise && <p className="rv-bajada">{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())} · {nombreTurno} · {horario} ({duracion}){t.jefe_apertura ? ` · Jefe ${t.jefe_apertura.nombre}` : ''}{t.cerrado_en ? ` · Cerrado ${horaBolivia(t.cerrado_en)}` : ''}</p>}
        </div>
        <div className="rv-acciones no-imprimir">
          <BotonImprimir texto="Imprimir parte" />
          <Link href={`/calidad/proceso?turno=${t.id}`} className="boton secundario">Calidad</Link>
          {operacion === true && <Link href={`/produccion/operacion/${t.id}`} className="boton secundario">Ver operación</Link>}
          {correccion && permisos.operaPlanta && <Link href={`/planta/${t.id}`} className="boton">Registrar corrección</Link>}
          {correccion && <FormularioAccion accion={terminarCorreccion.bind(null, t.id)} boton="Terminar corrección" claseBoton="boton secundario">{null}</FormularioAccion>}
          {ofreceCancelar(t.estado, cancelar) && sp.cancelar !== '1' && <Link href={`/produccion/turnos/${t.id}?cancelar=1#cancelar`} className="boton secundario">Cancelar turno</Link>}
          {t.estado === 'abierto' && permisos.operaPlanta && <Link href={`/planta/${t.id}`} className="boton">Registrar</Link>}
        </div>
      </header>
      {sp.imprimir === '1' && <AutoImprimir />}
      {hise && <EncabezadoHise aviso={avisoHise} pendientes={obsHise.filter((o) => o.estado !== 'resuelto').length} datos={[
        { etiqueta: 'Fecha', valor: `${fechaCorta} · ${nombreTurno}` }, { etiqueta: 'Línea', valor: nombreLinea }, { etiqueta: 'Responsable', valor: jefe ?? 'Sin asignar' },
        { etiqueta: 'Apertura y cierre', valor: `${horaConDia(t.abierto_en, t.fecha)} a ${t.cerrado_en ? horaConDia(t.cerrado_en, t.fecha) : 'abierto'}` }, { etiqueta: 'Duración', valor: duracion }, { etiqueta: 'Aprobación', valor: est.texto },
      ]} enlace={avisoHise?.tono !== 'rojo' ? null : provisional && hise.opera && !hise.rechaza ? { href: '#his-ext', texto: 'Declarar HIS-EXT' } : pideDevolver ? { href: hrefDevolver, texto: 'Devolver al jefe' } : null} />}

      {ofreceCancelar(t.estado, cancelar) && sp.cancelar === '1' && <TarjetaCancelar turnoId={t.id} nombre={`${nombreLinea} · ${nombreTurno}`} fecha={t.fecha} v={cancelar} volver={`/produccion/turnos/${t.id}`} registrado={urlPestana('registrado')} abierto={t.estado === 'abierto'} />}
      {puedeCorregir && cerrado && !correccion && sp.corregir === '1' && (
        <div className="rv-tarjeta rv-corregir no-imprimir" id="corregir">
          <h3>Devolver al jefe para corregir</h3>
          <p className="rv-nota">{t.estado === 'cerrado'
            ? 'El turno sigue cerrado, con su firma. El jefe tiene 12 horas para corregirlo, sin parar la línea.'
            : permisos.reabreTurnos
            ? 'El turno sigue cerrado (con su firma y su lectura final) y acepta registros 2 horas, sin parar la línea. Si estaba aprobado, vuelve a «Por aprobar» al terminar la corrección.'
            : `Producción puede corregirlo hasta ${plazoTurnoH(t)} horas después del fin del turno (${venc.fin != null ? horaConDia(new Date(venc.fin + plazoTurnoH(t) * 3_600_000).toISOString(), t.fecha) : ''}). El turno sigue cerrado y acepta registros 2 horas, sin parar la línea.`}</p>
          {t.estado === 'cerrado' ? (
            /* J2c: el supervisor no cambia datos; devuelve con la observación y el jefe corrige en 12 h. */
            <FormularioAccion accion={devolverTurno.bind(null, t.id)} boton="Devolver al jefe (12 h para corregir)" claseBoton="boton secundario">
              <label>Observación para el jefe <Req /><textarea name="observacion" required minLength={10} rows={2} maxLength={500} defaultValue={hise ? textoDevolucion(hise, obsHise) : undefined} placeholder="Ej.: falta registrar una salida" /></label>
            </FormularioAccion>
          ) : (
            <FormularioAccion accion={reabrirTurno.bind(null, t.id)} boton="Corregir (reabrir)" claseBoton="boton secundario">
              <label>Motivo <Req /><textarea name="motivo" required rows={2} maxLength={300} placeholder="Ej. El horómetro de la extrusora 1 está mal" /></label>
            </FormularioAccion>
          )}
          <Link href={`/produccion/turnos/${t.id}`} className="rv-cancelar">Cancelar</Link>
        </div>
      )}

      <nav className="rv-tabs no-imprimir" aria-label="Secciones del turno">
        <Link href={urlPestana('resumen')} aria-current={pestana === 'resumen' ? 'page' : undefined}>Resumen</Link>
        <Link href={urlPestana('registrado')} aria-current={pestana === 'registrado' ? 'page' : undefined}>Lo registrado <span>{r.eventos}</span></Link>
      </nav>

      <div className={oculta('resumen')}>
        {!hise && rojas.length > 0 && (
          <div role="alert" className="rv-alerta rojo">
            <strong>{bloquean.length ? `No se puede aprobar: ${bloquean.length === 1 ? '1 punto en rojo' : `${bloquean.length} puntos en rojo`}` : `${rojas.length === 1 ? '1 alerta en rojo' : `${rojas.length} alertas en rojo`}: se aprueba con motivo`}</strong>
            <ul>{rojas.map((a) => <li key={a.clave}>{a.texto}{a.bloquea ? '' : ' (pide motivo)'}</li>)}</ul>
          </div>
        )}
        {aviso}
        {rendRevisar && <div role="status" className="rv-alerta ambar"><strong>Rendimiento de {rendimiento?.rendimiento_pct == null ? '—' : pct1(Number(rendimiento.rendimiento_pct))}</strong>: revise consumo y mermas antes de aprobar{rendimiento?.sin_merma ? ' (el turno no tiene mermas registradas)' : ''}.</div>}
        {!hise && avisos.length > 0 && (
          <details className="rv-avisos">
            <summary>{avisos.length === 1 ? '1 aviso' : `${avisos.length} avisos`}{alertas?.pide_motivo && rojas.length === 0 ? ' · se aprueba con motivo' : ''}</summary>
            <ul>{avisos.map((a) => <li key={a.clave}>{a.texto}</li>)}</ul>
          </details>
        )}

        {!hise && cifras}

        <div className="rv-dos">
          <div className="rv-col">
            {hise && masa ? (<>
              <ExtrusorasHise equipos={equiposHise} fecha={t.fecha} duracion={duracion} maximos={maximos} turnoId={t.id} edita={hise.opera && !hise.rechaza} />
              {oee && <TarjetaOee o={oee} horario={horario} alSilo provisional={motivosOeeProvisional(hise, equiposHise, comprobada)} />}
              <ConsumosHise v={hise} turnoId={t.id} fecha={t.fecha} />
              {origenSoya && <AbastecimientoHise turnoId={t.id} v={origenSoya} ab={abast as Abastecimiento | null} pendienteHisKg={pendienteHis(hise)} produccionKg={producido.kg}
                comprobadaKg={comprobada && fisica ? producido.kg : null} rendimiento={masa.rendimientoPct} balance={{ texto: TEXTO_BALANCE[masa.estado].sello, clase: TEXTO_BALANCE[masa.estado].clase }} />}
              <HisExtHise v={hise} turnoId={t.id} propios={propiosHis} jefe={jefe} devolver={pideDevolver ? { href: hrefDevolver } : null} />
              {maximos && t.estado === 'cerrado' && permisos.operaPlanta && <VistaPreviaCorreccion key={`${t.correccion_hasta}`} turnoId={t.id} equipos={maximos.equipos} hisPendiente={pendienteHis(hise) > 0} enCorreccion={correccion} soya={tramoUnico(origenSoya)} />}
              <ExistenciasHise v={hise} turnoId={t.id} puedeEnvasar={permisos.operaPlanta} pasos={existenciasHise(hise, producido.kg, comprobados, conControl)} />
              <BalanceMasaHise b={masa} estimado={estimado} tolerancia={tolPct} mermas={mermasHise} />
              <ObservacionesHise obs={obsHise} turnoId={t.id} avanza={hise.avanza} historial={hise.avances} />
              {estimado && <details className="rv-plegable"><summary>Más detalle: cálculo por horas, controles del silo y cierres rechazados</summary>
                <div className="rv-detalle-calculo"><TarjetaEstimado e={estimado} turnoId={t.id} opera={permisos.operaPlanta} />{origen && <TarjetaOrigen o={origen} />}{silosProducto && <TarjetaSilosProducto silos={silosProducto} />}</div></details>}
            </>) : (<>
            {linea ? <><TarjetaBalanceLinea b={linea} /><TarjetaPeriodos b={linea} />{traza && <TarjetaTrazaMezcla z={traza} />}</> : tarjetaBalance}
            <EntroSalio eventos={eventos} r={r} abierto={t.estado === 'abierto'} porDia={porDia} estimado={lineaEstimada} linea={!!linea}
              diferencia={bal2.diferenciaKg} diferenciaPct={bal2.diferenciaPct} />
            {tablaExtrusoras}
            {origen && <TarjetaOrigen o={origen} />}
            {oee && <TarjetaOee o={oee} horario={horario} alSilo={lineaEstimada} />}
            </>)}
            {balance && cerrado && !porDia && !linea && !provisional && (
              <details className="rv-plegable">
                <summary>Balance por punto de control</summary>
                <TarjetaBalance b={balance} referencia="El balance oficial es el del día." eventos={r.eventos} soloTabla
                  salidaSilo={lineaEstimada ? { kg: producido.kg, silo: siloLlenado } : null}
                  sinTolerancia={`La tolerancia del turno es la de la línea: ±${tol} %.`} />
              </details>
            )}
            {permisos.veCostoPlanta && (
              <div className="rv-tarjeta rv-costo">
                <div>
                  <h3>Datos para el costo</h3>
                  <span className="rv-nota">{costo
                    ? [costo.horas_turno != null ? `${Number(costo.horas_turno).toLocaleString('es-BO')} h de turno` : `${Number(costo.horas_programadas).toLocaleString('es-BO')} h programadas`,
                      costo.horas_horometro != null ? `${Number(costo.horas_horometro).toLocaleString('es-BO')} h de horómetro` : null,
                      costo.kg_h_efectivo != null ? `${Number(costo.kg_h_efectivo).toLocaleString('es-BO')} kg por hora efectiva` : null,
                      costo.kwh != null ? `${Number(costo.kwh).toLocaleString('es-BO')} kWh ${costo.energia.some((e) => e.cierre != null) ? 'medidos' : 'calculados por potencia y horas'}` : null].filter(Boolean).join(' · ')
                    : 'Horas, energía, consumo, mermas y salida del turno.'}</span>
                </div>
                <a className="boton secundario boton-chico" href={`/produccion/turnos/${t.id}/costo`}>Descargar CSV</a>
              </div>
            )}
          </div>
          <aside className="rv-lado">
            {pestana === 'resumen' && decisionTarjeta}
            {pestana === 'resumen' && excepcion && <TarjetaExcepcion turnoId={t.id} e={excepcion} />}
            {firmas}
            <div className="rv-tarjeta"><h3>Novedades</h3><p className="rv-nota">{t.novedades ?? 'Sin novedades.'}</p></div>
            {revision && (revision.nota || revisionFueraMargen.length > 0) && (
              <div className="rv-tarjeta" id="revisor">
                <div className="rv-tarjeta-cabeza"><h3>Revisión del cierre</h3><span className="rv-nota">Frente al ESP32</span></div>
                {revisionFueraMargen.length > 0 && (
                  <ul className="rv-revisor-lista">
                    {revisionFueraMargen.map((d) => <li key={d.clave}><b>{d.texto}</b>{d.detalle ? <small> · {d.detalle}</small> : null}</li>)}
                  </ul>
                )}
                {revision.nota
                  ? <p className="rv-nota" style={{ whiteSpace: 'pre-line' }}>{revision.nota}</p>
                  : revision.estado === 'pendiente' ? <p className="rv-nota">La nota de la IA se está preparando.</p> : null}
                {revision.nota && <small className="rv-nota">Nota escrita por IA a partir de los datos del turno; no cambia ningún dato.</small>}
              </div>
            )}
          </aside>
        </div>
      </div>

      <div className={oculta('registrado')}>
        <div className="rv-dos">
          <div className="rv-col">
            <div className="rv-tarjeta">
              <div className="rv-tarjeta-cabeza"><h3>Lo registrado</h3><span className="rv-nota">{r.eventos} registro{r.eventos === 1 ? '' : 's'}{r.anulados ? ` · ${r.anulados} anulado${r.anulados === 1 ? '' : 's'}` : ''}</span></div>
              <RegistrosTurno eventos={eventos} turnoId={t.id} anula={admite && permisos.operaPlanta} fecha={t.fecha} jefesAnula={jefesAnula} quien={(quien ?? []) as QuienRegistro[]} />
            </div>
          </div>
          <aside className="rv-lado">
            {pestana === 'registrado' && decisionTarjeta}
            <div className="rv-tarjeta" id="historial">
              <h3>Cambios y aprobaciones</h3>
              <ol className="rv-tiempo">
                {historial.map((hh) => (
                  <li key={hh.id} className="hecho">
                    <strong>{ACCION_HISTORIAL[hh.accion] ?? hh.accion}{hh.diferencia_pct != null ? ` · diferencia ${pctSigno(Number(hh.diferencia_pct))}` : ''}</strong>
                    <span>{hh.usuario?.nombre ?? 'Sistema'} · {horaConDia(hh.creado_en, t.fecha)}</span>
                    {hh.datos?.resumen && <span>{hh.datos.resumen}</span>}
                    {(hh.datos?.completo ?? hh.motivo) && <span>«{hh.datos?.completo ?? hh.motivo}»</span>}
                    {hh.datos?.por_que && <span>Motivo: «{hh.datos.por_que}»</span>}
                  </li>
                ))}
                {historial.length === 0 && <li className="pendiente"><span>Sin cambios después del cierre.</span></li>}
              </ol>
            </div>
          </aside>
        </div>
      </div>
      <ParteImpreso d={datosParte} />
    </section>
    </>
  );
}

type FilaEs = { clave: string; titulo: string; detalle: string; kg: number; n: number };
interface SeccionEs { titulo: string; kg: number; clase?: string; filas: FilaEs[]; vacio?: string }

/** Secciones de «Qué entró y qué salió» (sin anulados): las usan la pantalla y el parte impreso. */
function seccionesEntroSalio({ eventos, r, abierto, porDia, estimado, linea, nombres }: {
  eventos: EventoTurno[]; r: ReturnType<typeof resumenEventos>; abierto: boolean; porDia: boolean; estimado: boolean; linea: boolean;
  /** Nombre real de cada ingrediente (harina integral). */ nombres?: Map<string, string>;
}): SeccionEs[] {
  const vivos = eventos.filter((e) => !e.anulado_en);
  type Fila = FilaEs;
  const agrupar = (lista: EventoTurno[], clave: (e: EventoTurno) => string, titulo: (e: EventoTurno) => string, detalle: (e: EventoTurno) => string) => {
    const m = new Map<string, Fila>();
    for (const e of lista) {
      const k = clave(e);
      const f = m.get(k) ?? { clave: k, titulo: titulo(e), detalle: detalle(e), kg: 0, n: 0 };
      f.kg += Number(e.kg ?? 0); f.n += 1; m.set(k, f);
    }
    return [...m.values()];
  };
  const lotes = (e: EventoTurno) => (e.detalle ?? []).map((d) => d.codigo).filter(Boolean).join(' y ');
  const consumos = agrupar(vivos.filter((e) => e.tipo === 'consumo'),
    (e) => `${e.clase}|${e.silo?.codigo}|${lotes(e)}`,
    (e) => nombres?.get(e.id) ?? (e.clase === 'aditivo' ? 'Aditivo' : e.clase === 'subproducto' ? 'Materia prima' : 'Soya'),
    (e) => [e.silo?.codigo ? `Silo ${e.silo.codigo}` : null, lotes(e) ? `lote ${lotes(e)}` : null, e.asiento_estimado ? (linea ? 'estimada' : 'por receta') : null].filter(Boolean).join(' · '));
  const envasados = agrupar(vivos.filter((e) => e.tipo === 'envasado'),
    (e) => `${e.detalle?.[0]?.producto}|${e.detalle?.[0]?.codigo}|${e.presentacion}`,
    (e) => e.detalle?.[0]?.producto ?? 'Producto',
    (e) => [presentacionTexto(e.presentacion), e.detalle?.[0]?.codigo ? `lote ${e.detalle[0].codigo}` : null].filter(Boolean).join(' · '));
  const llenados = agrupar(vivos.filter((e) => e.tipo === 'llenado'), (e) => `${e.silo?.codigo}|${lotes(e)}`,
    (e) => (e.silo?.codigo ? `Silo ${e.silo.codigo}` : 'Silo de producto'), (e) => [lotes(e) ? `lote ${lotes(e)}` : null, 'por horas de extrusora'].filter(Boolean).join(' · '));
  const transferidos = agrupar(vivos.filter((e) => e.tipo === 'transferencia'), (e) => `${e.silo?.codigo}|${lotes(e)}`,
    (e) => e.detalle?.[0]?.producto ?? 'Subproducto', (e) => [e.silo?.codigo ? `a ${e.silo.codigo}` : null, lotes(e) ? `lote ${lotes(e)}` : null].filter(Boolean).join(' · '));
  const grupo = (e: EventoTurno) => (e.destino === 'reproceso' ? 'reproceso' : e.destino === 'his_ext' || e.destino === 'partido' || e.destino === 'harina' || e.destino === 'alimento_animal' ? 'his' : 'descarte');
  const mermas = (g: string) => agrupar(vivos.filter((e) => e.tipo === 'merma' && grupo(e) === g), (e) => `${e.motivo?.nombre}|${lotes(e)}`,
    (e) => e.motivo?.nombre ?? 'Merma', (e) => [e.silo?.codigo, lotes(e) ? `lote ${lotes(e)}` : null, e.estimada ? 'estimada' : null].filter(Boolean).join(' · '));
  const descarte = mermas('descarte'), his = mermas('his'), reproceso = mermas('reproceso');
  const entra = r.soyaKg + r.subproductoKg + r.aditivosKg;
  const secciones: (SeccionEs | false)[] = [
    { titulo: `Entró${linea ? ' · soya estimada, resto registrado' : estimado ? ' · por receta' : porDia ? ' · repartido del cierre del día' : ''}`, kg: entra, filas: consumos,
      vacio: abierto ? 'Se registra durante el turno' : porDia ? 'Llega con el Cierre del día' : estimado ? 'Se calcula al cerrar el turno' : 'Sin consumos registrados' },
    estimado && { titulo: 'Al silo', kg: r.llenadoKg, clase: 'verde', filas: llenados, vacio: abierto ? 'Al cerrar el turno' : 'Sin llenado' },
    (!estimado || r.envasadoKg > 0) && { titulo: `Envasado${unidadesTexto(r) ? ` · ${unidadesTexto(r)}` : ''}`, kg: r.envasadoKg, clase: 'verde', filas: envasados },
    transferidos.length > 0 && { titulo: 'A silo (subproducto)', kg: r.transferidoKg, filas: transferidos },
    { titulo: 'Descarte', kg: r.descarteKg, clase: 'rojo', filas: descarte, vacio: porDia && !abierto ? 'Llega con el Cierre del día' : 'Sin mermas' },
    (!estimado || r.hisExtKg > 0) && { titulo: 'HIS-EXT (aprovechable)', kg: r.hisExtKg, filas: his, vacio: porDia && !abierto ? 'Llega con el Cierre del día' : 'Sin HIS-EXT' },
    reproceso.length > 0 && { titulo: 'Reproceso (vuelve a la línea, no suma)', kg: r.reprocesoKg, filas: reproceso },
  ];
  return secciones.filter((x): x is SeccionEs => !!x);
}

/** Texto de la fórmula y valor de la diferencia, igual en pantalla y en el parte impreso. */
function diferenciaEs(r: ReturnType<typeof resumenEventos>, estimado: boolean, abierto: boolean, porDia: boolean, diferencia: number, diferenciaPct: number | null, linea = false) {
  if (linea) return { formula: 'Humedad y pérdidas previstas por el rendimiento (no es una medición)', valor: abierto ? 'Al cerrar' : `${n0(diferencia)} kg` };
  return {
    formula: `Diferencia = entró − (${estimado ? 'al silo' : 'envasado'} + merma${r.hisExtKg ? ' + HIS-EXT' : ''}${r.transferidoKg ? ' + a silo' : ''})`,
    valor: abierto ? 'Al cerrar' : porDia ? 'Ver el cierre del día' : `${n0(diferencia)} kg${diferenciaPct != null ? ` · ${pctSigno(diferenciaPct)}` : ''}`,
  };
}

/** «Qué entró y qué salió»: una tabla que explica el turno, sin los anulados; en harina, con la salida al silo (obs. 43). */
function EntroSalio({ eventos, r, abierto, porDia, estimado, linea, diferencia, diferenciaPct }: {
  eventos: EventoTurno[]; r: ReturnType<typeof resumenEventos>; abierto: boolean; porDia: boolean; estimado: boolean; linea: boolean;
  diferencia: number; diferenciaPct: number | null;
}) {
  const secciones = seccionesEntroSalio({ eventos, r, abierto, porDia, estimado, linea });
  const dif = diferenciaEs(r, estimado, abierto, porDia, diferencia, diferenciaPct, linea);
  return (
    <div className="rv-tarjeta rv-entro-salio">
      <div className="rv-tarjeta-cabeza"><h3>Qué entró y qué salió</h3><span className="rv-nota">kg</span></div>
      {secciones.map((sec) => (
        <Fragment key={sec.titulo}>
          <div className={`rv-es-grupo ${sec.clase ?? ''}`}><span>{sec.titulo}</span><span>{n0(sec.kg)}</span></div>
          {sec.filas.map((f) => <div key={f.clave} className="rv-es-fila"><strong>{f.titulo}</strong><span>{f.detalle}{f.n > 1 ? ` · ${f.n} registros` : ''}</span><span>{n0(f.kg)}</span></div>)}
          {sec.filas.length === 0 && <div className="rv-es-fila rv-es-vacio"><span>{sec.vacio ?? 'Nada registrado'}</span></div>}
        </Fragment>
      ))}
      <div className="rv-es-total">
        <span>{dif.formula}</span>
        <span>{dif.valor}</span>
      </div>
    </div>
  );
}
