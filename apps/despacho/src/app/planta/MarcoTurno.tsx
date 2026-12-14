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
import { horasTexto, metaTurno, turnosDeLinea, type PlantillaTurno } from '@/lib/turnosLinea';
import { terminarCorreccion } from './acciones';
import ListaEventos from './ListaEventos';
import { jefesParaAnular } from '@/lib/anulacionFirma';
import { PendientesTurno } from './PendientesTurno';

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
  const [{ data: mv }, { data: pd }, jefesAnula] = await Promise.all([
    supabase.rpc('mantenimiento_vencido_linea', { p_linea: t.linea_id }),
    // T3c: sin la migración, no hay aviso.
    supabase.rpc('pin_desbloqueado_turno', { p_turno: t.id }),
    jefesParaAnular(supabase),
  ]);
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
    pinDesbloqueado: pd && typeof pd === 'object' && 'jefe' in pd ? pd as DatosTurno['pinDesbloqueado'] : null, jefesAnula };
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
export default function MarcoTurno({ datos, activo, ok, soloPlanta, veBalance = false, extra, children }: {
  datos: DatosTurno; activo: Activo; ok?: string; soloPlanta: boolean;
  /** Administrador, producción o gerencia: enlace al balance (T1a). */
  veBalance?: boolean;
  /** Debajo de las cifras (p. ej. producto en proceso al abrir, T1b). */
  extra?: React.ReactNode;
  children?: React.ReactNode;
}) {
  const { t, eventos, meta, metaKg, metaParte, mantVencido = [], pinDesbloqueado, jefesAnula = null } = datos;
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
    // Harina: se envasa del silo de producto, con o sin turno abierto (sale el lote más antiguo primero).
    { id: 'envasado', href: estimada ? `/planta/envasar-silo?linea=${t.linea_id}` : `${base}/envasar` },
    ...BOTONES_EVENTO.map((b) => ({ id: b.id as string, href: `${base}/registrar?tipo=${b.id}` })),
  ].filter((x) => !(porDia && delDia.has(x.id)));
  // Botones grandes solo para lo que la línea registra por turno; lo demás, en «Más».
  // Harina: los aditivos (expeller de maní, poroto, sésamo…) se pesan en cada turno y van a la vista.
  const visibles = new Set(['envasado', 'parada', 'nota', ...(!porDia && !estimada ? ['soya', 'aditivo', 'merma'] : []), ...(estimada ? ['aditivo'] : [])]);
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
  if (correccion) avisos.push(
    <div key="correccion" role="status" className="tn-correccion">
      <div>
        <strong>Reabierto para corregir{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}{t.motivo_reapertura ? ` · «${t.motivo_reapertura}»` : ''}</strong>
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

  return (
    <div className={`tn-turno${conForm ? ' con-form' : ''}`}>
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
          <p className="rp-bajada">{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())}{horarioTurnoTexto(t) ? ` · ${horarioTurnoTexto(t)}` : ''} · Jefe de turno {t.jefe_apertura?.nombre}</p>
        </div>
        <div className="rp-acciones">
          {!soloPlanta && veBalance && <Link href={`/produccion/turnos/${t.id}`} className="boton secundario">Ver ficha</Link>}
          {abierto && <Link href={`${base}/cerrar`} className={vencido ? 'boton peligro' : 'boton'}>Cerrar y entregar</Link>}
        </div>
      </div>

      {ok && <div role="status" className="mensaje-ok">Registrado: {ok}.</div>}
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

      {extra}

      <div className="tn-cuerpo">
        <section className="tarjeta tn-registrar" aria-labelledby="tn-registrar-titulo">
          <div className="tn-tarjeta-cabeza">
            <h2 id="tn-registrar-titulo">{vencido ? 'Registro bloqueado: cierre el turno vencido' : '¿Qué pasó?'}</h2>
            {admite && <small>Elija qué pasó y anote el número</small>}
          </div>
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
          {porDia && (
            <p className="t4-cierre-dia-nota">La salida de soya y las mermas se registran una vez al día, en el{' '}
              <Link href={`/produccion/turnos/cierre?linea=${t.linea_id}&fecha=${t.fecha}`}>Cierre del día</Link>.</p>
          )}
          {conForm ? <div className="tn-form">{children}</div>
            : admite && <p className="ayuda tn-elija">Elija arriba qué pasó. El formulario se abre aquí mismo; lo registrado aparece a la derecha.</p>}
        </section>

        <aside className="tarjeta tn-registrado" aria-labelledby="tn-registrado-titulo">
          <div className="tn-tarjeta-cabeza">
            <h2 id="tn-registrado-titulo">Lo registrado</h2>
            <small>{r.eventos} evento{r.eventos === 1 ? '' : 's'}{r.anulados ? ` · ${r.anulados} anulado${r.anulados === 1 ? '' : 's'}` : ''}</small>
          </div>
          <PendientesTurno turnoId={t.id} />
          <ListaEventos eventos={eventos} turnoId={t.id} anula={admite} fecha={t.fecha} jefesAnula={jefesAnula} />
        </aside>
      </div>
      {abierto && <Link href={`${base}/cerrar`} className={`boton ${vencido ? 'peligro' : ''} tn-cerrar-movil`}>Cerrar y entregar</Link>}
    </div>
  );
}
