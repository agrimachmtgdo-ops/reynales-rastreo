import { cierraPorDia, type LineaCierre } from '@/lib/cierreDia';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import BotonImprimir from '@/componentes/BotonImprimir';
import AutoImprimir from './AutoImprimir';
import {
  CLAVES_LIMITES_TURNO, CLAVE_PLAZO_REGISTRO, plazoTurnoH, diferenciaTurno, limitesTurno, toleranciaTurno, turnoEstimado, mermaPct, hisExtPct, pctSigno,
  SELECT_EVENTO, SELECT_TURNO, ESTADO_TURNO, enCorreccion, horarioTurno, fechaLarga, finTexto, haceTexto, horaBolivia, horaConDia, kgTexto, kwh, limiteRegistros,
  presentacionTexto, resumenEventos, turnoAdmiteEventos, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta,
} from '@/lib/turnos';
import ListaEventos from '@/app/planta/ListaEventos';
import { aprobarTurno, reabrirTurno, terminarCorreccion } from '@/app/planta/acciones';
import type { Balance } from '@/lib/balance';
import TarjetaBalance from '../TarjetaBalance';
import TarjetaOee from '../TarjetaOee';
import type { Oee } from '@/lib/oee';
import DatosCostoBloque from '@/componentes/DatosCosto';
import type { DatosCosto } from '@/lib/datosCosto';
import type { EstimadoTurno, SiloProducto } from '@/lib/estimado';
import TarjetaEstimado from './TarjetaEstimado';
import TarjetaSilosProducto from './TarjetaSilosProducto';
import { jefesParaAnular } from '@/lib/anulacionFirma';

export const dynamic = 'force-dynamic';

/** Etapa 2: rendimiento del turno (rendimiento_turno en la base). */
interface Rendimiento { rendimiento_pct: number | null; con_rango: boolean; min_pct: number | null; max_pct: number | null; pide_motivo: boolean; sin_merma: boolean; aviso: string | null }

/** Producción · Fase 2: alertas_turno en la base. Con el control de una alerta encendido, pide motivo para aprobar. */
interface AlertasTurno { alertas: { clave: string; texto: string }[]; pide_motivo: boolean; texto: string | null }
interface Historial { id: string; accion: string; motivo: string | null; diferencia_pct: number | null; creado_en: string; usuario: { nombre: string } | null }
const ACCION_HISTORIAL: Record<string, string> = {
  aprobado: 'Aprobado', aprobado_con_motivo: 'Aprobado con motivo', corregir: 'Corregir (reabierto)', terminar_correccion: 'Corrección terminada',
};

/**
 * Ficha de un turno (diseño Subframe «Turnos v4 - ficha del turno (resumen primero)», aprobado 13-dic-2026):
 * 5 cifras con una sola tolerancia (la de la línea, Turnos · E2), un solo aviso a la vez y 4 pestañas (Resumen, Lo registrado,
 * Balance y OEE, Firmas e historial). Al imprimir salen todas. «Aprobar» es una barra fija abajo.
 */
export default async function PaginaFichaTurno({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ imprimir?: string; corregir?: string; pestana?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data }, { data: lect }, { data: ev }, { data: bal }, { data: conf }, his, { data: registro }, { data: rend }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle(),
    supabase.from('lecturas_energia_turno').select('equipo_id, lectura, momento, equipo:equipos_planta(nombre)').eq('turno_id', id),
    supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id).order('registrado_en'),
    supabase.rpc('balance_turno', { p_turno: id }),
    supabase.from('configuracion').select('clave, valor').in('clave', [...CLAVES_LIMITES_TURNO, CLAVE_PLAZO_REGISTRO]),
    // Sin la migración 20270630000100 la tabla no existe: el historial muestra solo apertura y cierre.
    supabase.from('turnos_historial').select('id, accion, motivo, diferencia_pct, creado_en, usuario:usuarios(nombre)').eq('turno_id', id).order('creado_en'),
    // Turnos E0: ¿el usuario registró este turno? Producción no lo aprueba; el administrador sí, con motivo.
    supabase.rpc('registro_turno', { p_turno: id }),
    // Etapa 2: rendimiento = envasado ÷ consumo; con rango en la línea, fuera de él o sin mermas pide motivo.
    supabase.rpc('rendimiento_turno', { p_turno: id }),
  ]);
  const rendimiento = rend as Rendimiento | null;
  // Producción · Fase 2: alertas del turno (duración, capacidad, registros tardíos). Sin la migración
  // 20280211000100 la función no existe y no se muestran.
  const { data: alr } = await supabase.rpc('alertas_turno', { p_turno: id });
  const alertas = (alr as AlertasTurno | null) ?? null;
  // Producción · Fase 3: con «Anular con la firma del jefe» encendido, la anulación pide jefe y PIN.
  const jefesAnula = permisos.operaPlanta ? await jefesParaAnular(supabase) : null;
  // Etapa 2: datos para el costo, solo administración y gerencia (puede_ver_costo_planta en la base).
  const costo = permisos.veCostoPlanta ? (await supabase.rpc('turno_datos_costo', { p_turno: id })).data as DatosCosto | null : null;
  const limites = limitesTurno(conf as { clave: string; valor: unknown }[] | null);
  const historial = (his.error ? [] : his.data ?? []) as unknown as Historial[];
  // Si no es administrador, producción o gerencia, la base no devuelve el balance (T1a): no se muestra.
  const balance = bal as Balance | null;
  const oee = (bal as { oee?: Oee | null } | null)?.oee ?? null;
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta & { motivo_aprobacion?: string | null; aprobado_fuera_tolerancia?: boolean | null };
  const plazoConf = (conf as { clave: string; valor: unknown }[] | null)?.find((c) => c.clave === CLAVE_PLAZO_REGISTRO)?.valor;
  t.plazo_h = plazoTurnoH({ plazo_h: typeof plazoConf === 'number' ? plazoConf : null });
  const venc = vencimientoTurno(t);
  const vencido = venc.estado === 'vencido';
  const correccion = enCorreccion(t);
  // Corregir: el administrador siempre; producción dentro del plazo, si el turno no está aprobado.
  const dentroPlazo = venc.fin != null && Date.now() <= venc.fin + plazoTurnoH(t) * 3_600_000;
  const puedeCorregir = permisos.reabreTurnos || (permisos.corrigeTurnosEnPlazo && t.estado === 'cerrado' && dentroPlazo);
  const est = vencido ? { texto: 'Sin cerrar', clase: 'rojo' }
    : correccion ? { texto: `En corrección hasta ${horaBolivia(t.correccion_hasta)}`, clase: 'oro' } : ESTADO_TURNO[t.estado];
  const eventos = (ev ?? []) as unknown as EventoTurno[];
  const r = resumenEventos(eventos);
  const tolPct = toleranciaTurno(t, limites);
  const dif = diferenciaTurno(r, tolPct, turnoEstimado(t));
  const merma = mermaPct(r);
  const hisExt = hisExtPct(r);
  const mermaAlta = merma != null && merma > limites.mermaAlertaPct;
  const conMotivo = t.estado === 'aprobado' && !!t.motivo_aprobacion;
  const propio = registro === true;
  // Turnos · E1: en una línea con cierre del día, el turno se aprueba con el día.
  const { data: lineaDia } = await supabase.from('lineas_planta').select('registro_consumo, cierre_dia_desde').eq('id', t.linea_id).maybeSingle();
  const porDia = cierraPorDia(lineaDia as LineaCierre | null, t.fecha);
  // Turnos · E3a: en una línea estimada (harina integral), la producción del turno por horas de extrusora.
  // Sin la migración 20271211000100 la función no existe: el bloque no se muestra.
  const { data: est3 } = await supabase.rpc('estimado_turno', { p_turno: t.id });
  const estimado = (est3 as EstimadoTurno | null)?.aplica ? (est3 as EstimadoTurno) : null;
  // Turnos · E3b: silos de producto de la línea (sin la migración 20271212000100 no se muestran).
  const silosProducto = estimado ? ((await supabase.rpc('silos_producto_linea', { p_linea: t.linea_id })).data as SiloProducto[] | null) : null;
  const hrefDia = `/produccion/turnos/cierre?linea=${t.linea_id}&fecha=${t.fecha}`;
  const rendRevisar = t.estado !== 'abierto' && !!rendimiento?.pide_motivo;
  const alertaRevisar = t.estado !== 'abierto' && !!alertas?.pide_motivo;
  const pideMotivo = dif.fuera || propio || rendRevisar || alertaRevisar;
  const admite = turnoAdmiteEventos(t);
  // Hasta cuándo la tableta puede corregir un turno cerrado (para confirmar la aprobación).
  const limite = limiteRegistros(t);
  const corrigeHasta = t.estado === 'cerrado' && t.cerrado_en && limite != null
    ? Math.min(Date.parse(t.cerrado_en) + 2 * 3_600_000, limite) : null;
  const lecturas = (lect ?? []) as unknown as { equipo_id: string; lectura: number; momento: string; equipo: { nombre: string } | null }[];
  const porEquipo = [...new Set(lecturas.map((l) => l.equipo_id))].map((eq) => {
    const a = lecturas.find((l) => l.equipo_id === eq && l.momento === 'apertura');
    const c = lecturas.find((l) => l.equipo_id === eq && l.momento === 'cierre');
    return { nombre: (a ?? c)?.equipo?.nombre ?? '', inicio: a ? Number(a.lectura) : null, fin: c ? Number(c.lectura) : null };
  });

  const nombre = `${t.linea?.nombre ?? ''} · ${t.turno?.nombre?.split(' - ')[0] ?? ''}`;
  const h = horarioTurno(t);
  const entraKg = r.soyaKg + r.subproductoKg + r.aditivosKg;
  const pctEntro = (kg: number) => (entraKg > 0 ? `${(Math.round((kg / entraKg) * 1000) / 10).toLocaleString('es-BO')} %` : null);
  const lineaEstimada = !!estimado;
  const pestana = ['registrado', 'balance', 'firmas'].includes(sp.pestana ?? '') ? sp.pestana as string : 'resumen';
  const urlPestana = (p: string) => `/produccion/turnos/${t.id}${p === 'resumen' ? '' : `?pestana=${p}`}`;
  const oculta = (p: string) => (pestana === p ? 't4-pestana' : 't4-pestana t4-pestana-oculta');
  const tol = tolPct.toLocaleString('es-BO');
  const puedeAprobar = t.estado === 'cerrado' && !correccion && !porDia && permisos.apruebaTurnos && (!propio || permisos.reabreTurnos);

  // Un solo aviso a la vez (diseño «Turnos v4 - ficha»), el más urgente primero.
  const aviso = vencido && venc.fin != null ? (
    <div role="alert" className="tr-sin-cerrar">
      <span className="tr-sin-cerrar-icono" aria-hidden="true">!</span>
      <div>
        <strong>Sin cerrar: terminó a las {finTexto(venc.fin, t.fecha)} ({haceTexto(venc.pasadoMin)})</strong>
        <p>El turno ya no acepta registros y la línea no puede abrir el siguiente. El jefe debe cerrarlo con su PIN.</p>
      </div>
      <Link href={`/planta/${t.id}/cerrar`} className="boton peligro">Cerrar turno</Link>
    </div>
  ) : correccion ? (
    <div role="status" className="tn-correccion">
      <div>
        <strong>En corrección{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}{t.motivo_reapertura ? ` · «${t.motivo_reapertura}»` : ''}</strong>
        <p>El turno sigue cerrado y la línea trabaja con normalidad. Hasta las {horaBolivia(t.correccion_hasta)} se pueden agregar o anular registros{permisos.operaPlanta ? <> en <Link href={`/planta/${t.id}`}>el registro del turno</Link></> : null}; después vuelve a «Por aprobar».</p>
      </div>
    </div>
  ) : rendRevisar ? (
    <div role="alert" className="mensaje-aviso">Rendimiento de {rendimiento?.rendimiento_pct == null ? '—' : `${Number(rendimiento.rendimiento_pct).toLocaleString('es-BO')} %`}: revise consumo y mermas antes de aprobar{rendimiento?.sin_merma ? ' (el turno no tiene mermas registradas)' : ''}.</div>
  ) : conMotivo ? (
    <div role="status" className="t3-con-motivo t4-aviso-motivo" id="aprobacion">
      <strong>Aprobado con motivo · {t.aprobador?.nombre ?? 'Producción'}{t.aprobado_en ? ` · ${horaConDia(t.aprobado_en, t.fecha)}` : ''}</strong>
      <p>«{t.motivo_aprobacion}»</p>
    </div>
  ) : t.estado === 'cerrado' && porDia ? (
    <div role="status" className="t4-aviso-info no-imprimir" id="aprobar">
      <strong>Se aprueba con el Cierre del día.</strong> La salida de soya y las mermas vienen del cierre del día, repartidas según lo envasado. <Link href={hrefDia}>Ir al cierre del día ›</Link>
    </div>
  ) : t.estado === 'cerrado' && permisos.apruebaTurnos && propio && !permisos.reabreTurnos ? (
    <div role="status" className="t4-aviso-info no-imprimir" id="aprobar">
      <strong>Usted registró este turno.</strong> Lo aprueba otra persona de producción o el administrador.
    </div>
  ) : null;

  const firmas = (
    <dl className="t4-firmas">
      <div><dt>Abrió</dt><dd>{t.jefe_apertura?.nombre} · {horaConDia(t.abierto_en, t.fecha)}</dd></div>
      <div><dt>Cerró y entregó</dt><dd>{t.jefe_cierre ? `${t.jefe_cierre.nombre} · ${horaConDia(t.cerrado_en, t.fecha)}` : 'Sigue abierto'}</dd></div>
      {t.estado !== 'abierto' && <div><dt>Recibió</dt><dd>{t.jefe_recibio ? `${t.jefe_recibio.nombre}${t.recibido_en ? ` · ${horaConDia(t.recibido_en, t.fecha)}` : ''}` : 'Todavía nadie'}</dd></div>}
      {t.registro_tardio && <div><dt>Registro tardío</dt><dd>Sí</dd></div>}
      <div><dt>Aprobó</dt><dd>{t.aprobado_en ? `${t.aprobador?.nombre ?? 'Producción'} · ${horaConDia(t.aprobado_en, t.fecha)}${conMotivo ? ' · con motivo' : ''}` : '—'}</dd></div>
      {t.motivo_reapertura && <div><dt>Reabierto</dt><dd>{t.motivo_reapertura}{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}</dd></div>}
    </dl>
  );

  return (
    <section className={`rp-pagina t4-ficha${puedeAprobar ? ' con-barra' : ''}`}>
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/turnos">Turnos</Link> › <span>{nombre} {t.fecha.slice(8, 10)}/{t.fecha.slice(5, 7)}</span></p>
          <h1>{nombre} <span className={`rp-pildora ${est.clase}`}>{est.texto}</span>{t.registro_tardio && <span className="rp-pildora oro">Registro tardío</span>}</h1>
          <p className="rp-bajada">{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())}{h ? ` · ${h.hora_inicio.slice(0, 5)} a ${venc.fin != null ? finTexto(venc.fin, t.fecha) : h.hora_fin.slice(0, 5)}` : ''}{t.jefe_apertura ? ` · Jefe de turno ${t.jefe_apertura.nombre}` : ''}</p>
        </div>
        <div className="t3-ficha-acciones no-imprimir">
          <BotonImprimir texto="Imprimir parte" />
          {puedeCorregir && t.estado !== 'abierto' && !correccion && <Link href={`/produccion/turnos/${t.id}?corregir=1#corregir`} className="boton secundario">Corregir…</Link>}
          {correccion && permisos.operaPlanta && <Link href={`/planta/${t.id}`} className="boton">Registrar corrección</Link>}
          {correccion && (
            <FormularioAccion accion={terminarCorreccion.bind(null, t.id)} boton="Terminar corrección" claseBoton="boton secundario">{null}</FormularioAccion>
          )}
          {t.estado === 'abierto' && permisos.operaPlanta && <Link href={`/planta/${t.id}`} className="boton">Registrar</Link>}
        </div>
      </div>
      {sp.imprimir === '1' && <AutoImprimir />}

      {alertas && alertas.alertas.length > 0 && (
        <div role="status" className="t3-con-motivo t4-aviso-motivo">
          <strong>{alertas.pide_motivo ? 'Alertas del turno: se aprueba con motivo' : 'Alertas del turno (solo aviso)'}</strong>
          <ul>{alertas.alertas.map((a) => <li key={a.clave}>{a.texto}</li>)}</ul>
        </div>
      )}

      {puedeCorregir && t.estado !== 'abierto' && !correccion && sp.corregir === '1' && (
        <div className="panel-nuevo t4-corregir no-imprimir" id="corregir">
          <strong>Corregir el turno</strong>
          <p className="ayuda">{permisos.reabreTurnos
            ? 'El turno sigue cerrado (con su firma y su lectura final) y acepta registros 2 horas, sin parar la línea. Si estaba aprobado, vuelve a «Por aprobar» al terminar la corrección.'
            : `Producción puede corregirlo hasta ${plazoTurnoH(t)} horas después del fin del turno (${venc.fin != null ? horaConDia(new Date(venc.fin + plazoTurnoH(t) * 3_600_000).toISOString(), t.fecha) : ''}). El turno sigue cerrado y acepta registros 2 horas, sin parar la línea.`}</p>
          <FormularioAccion accion={reabrirTurno.bind(null, t.id)} boton="Corregir (reabrir)" claseBoton="boton secundario">
            <label>Motivo <Req /><textarea name="motivo" required rows={2} maxLength={300} placeholder="Ej. Faltó registrar una merma" /></label>
          </FormularioAccion>
          <Link href={`/produccion/turnos/${t.id}`} className="t4-cancelar">Cancelar</Link>
        </div>
      )}

      {aviso}

      <div className="t4-indicadores t4-cifras">
        <div className="t4-indicador"><small>Envasado</small><strong className="verde">{kgTexto(r.envasadoKg)}</strong>
          <span className={rendRevisar ? 'rojo' : undefined}>{[unidadesTexto(r), pctEntro(r.envasadoKg) ? `${pctEntro(r.envasadoKg)} de lo que entró` : null, r.transferidoKg ? `a silo ${kgTexto(r.transferidoKg)}` : null].filter(Boolean).join(' · ') || 'Sin envasado'}</span></div>
        <div className="t4-indicador"><small>Merma (pérdida)</small><strong className={mermaAlta ? 'rojo' : 'rojo-suave'}>{r.descarteKg === 0 && lineaEstimada ? '—' : kgTexto(r.descarteKg)}</strong>
          <span>{merma != null ? `${merma.toLocaleString('es-BO')} % de lo que entró` : 'Descarte'}{mermaAlta ? ` · más de ${limites.mermaAlertaPct.toLocaleString('es-BO')} %: revisar` : ''}</span></div>
        <div className="t4-indicador"><small>HIS-EXT (aprovechado)</small><strong className="oro">{r.hisExtKg === 0 && lineaEstimada ? '—' : kgTexto(r.hisExtKg)}</strong>
          <span>{hisExt != null ? `${hisExt.toLocaleString('es-BO')} % · al silo HIS` : 'Al silo HIS'}{r.reprocesoKg > 0 ? ` · reproceso ${kgTexto(r.reprocesoKg)} (no suma)` : ''}</span></div>
        <div className="t4-indicador">
          {t.estado === 'abierto' ? <><small>Diferencia</small><strong>Al cerrar</strong><span>Entró hasta ahora {kgTexto(entraKg)}</span></>
            : porDia ? <><small>Materia prima</small><strong>{kgTexto(entraKg)}</strong><span>Repartida del Cierre del día</span></>
              : lineaEstimada ? <><small>Materia prima</small><strong>≈ {kgTexto(entraKg)}</strong><span>Estimada por receta</span></>
                : <><small>Diferencia</small><strong className={dif.fuera ? 'rojo' : undefined}>{dif.diferenciaPct == null ? 'Sin datos' : pctSigno(dif.diferenciaPct)}</strong>
                  <span>Entró {kgTexto(entraKg)} · tolerancia ±{tol} %</span></>}
        </div>
        <div className="t4-indicador"><small>Paradas</small><strong className={r.paradaMin >= limites.paradaAmbarMin ? 'oro' : undefined}>{r.paradaMin} min</strong>
          <span>{r.paradas ? `${r.paradas} parada${r.paradas === 1 ? '' : 's'}` : 'Sin paradas'}</span></div>
      </div>

      <nav className="t4-tabs no-imprimir" aria-label="Secciones del turno">
        <Link href={urlPestana('resumen')} aria-current={pestana === 'resumen' ? 'page' : undefined}>Resumen</Link>
        <Link href={urlPestana('registrado')} aria-current={pestana === 'registrado' ? 'page' : undefined}>Lo registrado <span>{r.eventos}</span></Link>
        <Link href={urlPestana('balance')} aria-current={pestana === 'balance' ? 'page' : undefined}>Balance y OEE</Link>
        <Link href={urlPestana('firmas')} aria-current={pestana === 'firmas' ? 'page' : undefined}>Firmas e historial</Link>
      </nav>

      <div className={oculta('resumen')}>
        <div className="t4-dos">
          <div className="t4-col">
            <EntroSalio eventos={eventos} r={r} abierto={t.estado === 'abierto'} porDia={porDia} estimado={lineaEstimada}
              diferencia={dif.diferenciaKg} diferenciaPct={dif.diferenciaPct} />
            {estimado && (
              <div className="he-dos">
                <TarjetaEstimado e={estimado} turnoId={t.id} opera={permisos.operaPlanta} />
                {silosProducto && <TarjetaSilosProducto silos={silosProducto} />}
              </div>
            )}
          </div>
          <aside className="t4-lado">
            <div className="tarjeta"><h2>Firmas</h2>{firmas}<Link href={urlPestana('firmas')} className="t4-ver-mas no-imprimir">Ver historial completo ›</Link></div>
            <div className="tarjeta"><h2>Novedades</h2><p>{t.novedades ?? 'Sin novedades.'}</p></div>
          </aside>
        </div>
      </div>

      <div className={oculta('registrado')}>
        <div className="pl-panel t4-registrado">
          <div className="pl-panel-cabeza pl-panel-cabeza-clara"><strong>Lo registrado</strong><small>{r.eventos} registro{r.eventos === 1 ? '' : 's'}{r.anulados ? ` · ${r.anulados} anulado${r.anulados === 1 ? '' : 's'}` : ''}</small></div>
          <ListaEventos eventos={eventos} turnoId={t.id} anula={admite && permisos.operaPlanta} fecha={t.fecha} jefesAnula={jefesAnula} />
        </div>
      </div>

      <div className={oculta('balance')}>
        {balance ? <TarjetaBalance b={balance} referencia="El balance oficial es el del día." enCurso={t.estado === 'abierto'} eventos={r.eventos} sinTolerancia={`La tolerancia del turno es la de la línea: ±${tol} % (cifra «Diferencia» arriba).`} />
          : <p className="ayuda">El balance por punto de control lo ven administración, producción y gerencia.</p>}
        {rendimiento?.con_rango && t.estado !== 'abierto' && (
          <p className={`ayuda${rendRevisar ? ' rojo' : ''}`}>Rendimiento del turno (envasado ÷ consumo): {rendimiento.rendimiento_pct == null ? 'sin datos' : `${Number(rendimiento.rendimiento_pct).toLocaleString('es-BO')} %`} · rango de la línea {rendimiento.min_pct ?? 0} a {rendimiento.max_pct ?? 100} %.</p>
        )}
        {oee && <TarjetaOee o={oee} desde={t.abierto_en} hasta={t.cerrado_en} />}
        {porEquipo.length > 0 && (
          <div className="tarjeta">
            <h2>Energía</h2>
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
              <thead><tr><th>Equipo</th><th>Inicio</th><th>Final</th><th>Consumo del turno</th></tr></thead>
              <tbody>{porEquipo.map((e) => (
                <tr key={e.nombre}><td><strong>{e.nombre}</strong></td><td data-etiqueta="Inicio">{kwh(e.inicio)}</td><td data-etiqueta="Final">{kwh(e.fin)}</td>
                  <td data-etiqueta="Consumo del turno">{e.inicio != null && e.fin != null ? kwh(e.fin - e.inicio) : '—'}</td></tr>
              ))}</tbody>
            </table></div>
          </div>
        )}
        {costo && <DatosCostoBloque d={costo} hrefCsv={`/produccion/turnos/${t.id}/costo`} />}
      </div>

      <div className={oculta('firmas')}>
        <div className="t4-dos">
          <div className="tarjeta"><h2>Firmas</h2>{firmas}</div>
          <div className="tarjeta" id="historial">
            <h2>Historial de cambios</h2>
            <ol className="t3-historial">
              <li><strong>Abierto</strong><span>{t.jefe_apertura?.nombre} · {horaConDia(t.abierto_en, t.fecha)}</span></li>
              {t.cerrado_en && <li><strong>Cerrado</strong><span>{t.jefe_cierre?.nombre} · {horaConDia(t.cerrado_en, t.fecha)}</span></li>}
              {historial.map((hh) => (
                <li key={hh.id} className={hh.accion === 'aprobado_con_motivo' || hh.accion === 'corregir' ? 'con-motivo' : undefined}>
                  <strong>{ACCION_HISTORIAL[hh.accion] ?? hh.accion}{hh.diferencia_pct != null ? ` · diferencia ${pctSigno(Number(hh.diferencia_pct))}` : ''}</strong>
                  <span>{hh.usuario?.nombre ?? 'Sistema'} · {horaConDia(hh.creado_en, t.fecha)}</span>
                  {hh.motivo && <p>«{hh.motivo}»</p>}
                </li>
              ))}
              {historial.length === 0 && t.aprobado_en && <li><strong>Aprobado</strong><span>{t.aprobador?.nombre ?? 'Producción'} · {horaConDia(t.aprobado_en, t.fecha)}</span></li>}
            </ol>
          </div>
        </div>
      </div>

      {puedeAprobar && (
        <div className={`t4-barra-aprobar${pideMotivo ? ' fuera' : ''} no-imprimir`} id="aprobar">
          <div className="t4-barra-texto">
            <strong>{dif.fuera ? `Diferencia ${dif.diferenciaPct == null ? 'sin materia prima registrada' : pctSigno(dif.diferenciaPct)}: fuera de la tolerancia de ±${tol} %`
              : rendRevisar ? 'Rendimiento por revisar' : alertaRevisar ? 'Alertas por revisar' : propio ? 'Usted registró este turno' : 'Turno por aprobar'}</strong>
            <span>{pideMotivo
              ? (propio && !dif.fuera && !rendRevisar && !alertaRevisar ? 'Como administrador puede aprobarlo: escriba el motivo, quedará en el historial como «Aprobación propia».' : 'Para aprobar, escriba el motivo. Quedará con su nombre en el historial.')
              : corrigeHasta != null && corrigeHasta > Date.now()
                ? `La línea puede corregirlo hasta las ${horaBolivia(new Date(corrigeHasta).toISOString())}. Si aprueba ahora, ya no podrá corregirse.`
                : 'Después de aprobar, solo el administrador puede corregirlo, con motivo.'}</span>
          </div>
          <FormularioAccion accion={aprobarTurno.bind(null, t.id)} boton={pideMotivo ? 'Aprobar con motivo' : 'Aprobar turno'} clase="t4-barra-form">
            {pideMotivo ? <label><span className="solo-lector">Motivo</span><input name="motivo" required minLength={5} maxLength={300} placeholder="Motivo (obligatorio)" autoComplete="off" /></label> : null}
          </FormularioAccion>
        </div>
      )}
    </section>
  );
}

/** «Qué entró y qué salió» (pestaña Resumen): una sola tabla que explica el turno, sin los anulados. */
function EntroSalio({ eventos, r, abierto, porDia, estimado, diferencia, diferenciaPct }: {
  eventos: EventoTurno[]; r: ReturnType<typeof resumenEventos>; abierto: boolean; porDia: boolean; estimado: boolean;
  diferencia: number; diferenciaPct: number | null;
}) {
  const vivos = eventos.filter((e) => !e.anulado_en);
  type Fila = { clave: string; titulo: string; detalle: string; kg: number; n: number };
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
    (e) => (e.clase === 'aditivo' ? 'Aditivo' : e.clase === 'subproducto' ? 'Subproducto' : 'Soya'),
    (e) => [e.silo?.codigo ? `Silo ${e.silo.codigo}` : null, lotes(e) ? `lote ${lotes(e)}` : null, e.asiento_estimado ? 'por receta' : null].filter(Boolean).join(' · '));
  const envasados = agrupar(vivos.filter((e) => e.tipo === 'envasado'),
    (e) => `${e.detalle?.[0]?.producto}|${e.detalle?.[0]?.codigo}|${e.presentacion}`,
    (e) => e.detalle?.[0]?.producto ?? 'Producto',
    (e) => [presentacionTexto(e.presentacion), e.detalle?.[0]?.codigo ? `lote ${e.detalle[0].codigo}` : null].filter(Boolean).join(' · '));
  for (const f of envasados) {
    const u = vivos.filter((e) => e.tipo === 'envasado' && `${e.detalle?.[0]?.producto}|${e.detalle?.[0]?.codigo}|${e.presentacion}` === f.clave).reduce((s, e) => s + Number(e.unidades ?? 0), 0);
    if (u) f.detalle = `${u.toLocaleString('es-BO')} × ${f.detalle}`;
  }
  const transferidos = agrupar(vivos.filter((e) => e.tipo === 'transferencia'), (e) => `${e.silo?.codigo}|${lotes(e)}`,
    (e) => e.detalle?.[0]?.producto ?? 'Subproducto', (e) => [e.silo?.codigo ? `a ${e.silo.codigo}` : null, lotes(e) ? `lote ${lotes(e)}` : null].filter(Boolean).join(' · '));
  const grupo = (e: EventoTurno) => (e.destino === 'reproceso' ? 'reproceso' : e.destino === 'his_ext' || e.destino === 'partido' || e.destino === 'harina' || e.destino === 'alimento_animal' ? 'his' : 'descarte');
  const mermas = (g: string) => agrupar(vivos.filter((e) => e.tipo === 'merma' && grupo(e) === g), (e) => `${e.motivo?.nombre}|${lotes(e)}`,
    (e) => e.motivo?.nombre ?? 'Merma', (e) => [e.silo?.codigo, lotes(e) ? `lote ${lotes(e)}` : null, e.estimada ? 'estimada' : null].filter(Boolean).join(' · '));
  const descarte = mermas('descarte'), his = mermas('his'), reproceso = mermas('reproceso');
  const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');
  const Seccion = ({ titulo, kg, clase, filas, vacio }: { titulo: string; kg: number; clase?: string; filas: Fila[]; vacio?: string }) => (
    <>
      <div className={`t4-es-grupo ${clase ?? ''}`}><span>{titulo}</span><span>{n0(kg)}</span></div>
      {filas.map((f) => <div key={f.clave} className="t4-es-fila"><strong>{f.titulo}</strong><span>{f.detalle}{f.n > 1 ? ` · ${f.n} registros` : ''}</span><span>{n0(f.kg)}</span></div>)}
      {filas.length === 0 && <div className="t4-es-fila t4-es-vacio"><span>{vacio ?? 'Nada registrado'}</span></div>}
    </>
  );
  const entra = r.soyaKg + r.subproductoKg + r.aditivosKg;
  return (
    <div className="tarjeta t4-entro-salio">
      <div className="t4-es-cabeza"><h2>Qué entró y qué salió</h2><small>kg</small></div>
      <Seccion titulo={`Entró${estimado ? ' · estimado por receta' : porDia ? ' · repartido del cierre del día' : ''}`} kg={entra} filas={consumos}
        vacio={abierto ? 'Se registra durante el turno' : porDia ? 'Llega con el Cierre del día' : estimado ? 'Se calcula al cerrar el turno' : 'Sin consumos registrados'} />
      <Seccion titulo={`Envasado${unidadesTexto(r) ? ` · ${unidadesTexto(r)}` : ''}`} kg={r.envasadoKg} clase="verde" filas={envasados} />
      {transferidos.length > 0 && <Seccion titulo="A silo (subproducto)" kg={r.transferidoKg} filas={transferidos} />}
      {!(estimado && r.descarteKg === 0) && <Seccion titulo="Merma (pérdida)" kg={r.descarteKg} clase="rojo" filas={descarte} vacio={porDia && !abierto ? 'Llega con el Cierre del día' : 'Sin mermas'} />}
      {!(estimado && r.hisExtKg === 0) && <Seccion titulo="HIS-EXT (aprovechado)" kg={r.hisExtKg} clase="oro" filas={his} vacio={porDia && !abierto ? 'Llega con el Cierre del día' : 'Sin HIS-EXT'} />}
      {reproceso.length > 0 && <Seccion titulo="Reproceso (vuelve a la línea, no suma)" kg={r.reprocesoKg} filas={reproceso} />}
      <div className="t4-es-total">
        <span>Diferencia = entró − (envasado + merma + HIS-EXT{r.transferidoKg ? ' + a silo' : ''})</span>
        <span>{abierto ? 'Al cerrar' : porDia ? 'El día siempre cuadra' : estimado ? 'Estimado' : `${n0(diferencia)} kg${diferenciaPct != null ? ` · ${pctSigno(diferenciaPct)}` : ''}`}</span>
      </div>
    </div>
  );
}
