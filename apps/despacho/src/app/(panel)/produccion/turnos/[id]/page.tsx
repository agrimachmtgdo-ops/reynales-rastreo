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
  CLAVES_LIMITES_TURNO, CLAVE_PLAZO_REGISTRO, plazoTurnoH, diferenciaTurno, limitesTurno, mermaPct, hisExtPct, pctSigno,
  SELECT_EVENTO, SELECT_TURNO, ESTADO_TURNO, enCorreccion, horarioTurno, fechaLarga, finTexto, haceTexto, horaBolivia, horaConDia, kgTexto, kwh, limiteRegistros,
  resumenEventos, tituloTurno, turnoAdmiteEventos, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta,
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

export const dynamic = 'force-dynamic';

/** Etapa 2: rendimiento del turno (rendimiento_turno en la base). */
interface Rendimiento { rendimiento_pct: number | null; con_rango: boolean; min_pct: number | null; max_pct: number | null; pide_motivo: boolean; sin_merma: boolean; aviso: string | null }

interface Historial { id: string; accion: string; motivo: string | null; diferencia_pct: number | null; creado_en: string; usuario: { nombre: string } | null }
const ACCION_HISTORIAL: Record<string, string> = {
  aprobado: 'Aprobado', aprobado_con_motivo: 'Aprobado con motivo', corregir: 'Corregir (reabierto)', terminar_correccion: 'Corrección terminada',
};

/** Ficha de un turno: diferencia, balance, firmas, energía, novedades, aprobación, corrección e historial (Turnos v3). */
export default async function PaginaFichaTurno({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ imprimir?: string; corregir?: string }> }) {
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
  const dif = diferenciaTurno(r, limites.toleranciaPct);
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
  const pideMotivo = dif.fuera || propio || rendRevisar;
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

  return (
    <section className="rp-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/turnos">Turnos</Link> › <span>{tituloTurno(t)}</span></p>
          <h1>{tituloTurno(t)} <span className={`rp-pildora ${est.clase}`}>{est.texto}</span>{t.registro_tardio && <span className="rp-pildora oro">Registro tardío</span>}</h1>
          <p className="rp-bajada">{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())} · {horarioTurno(t)?.hora_inicio.slice(0, 5)} a {venc.fin != null ? finTexto(venc.fin, t.fecha) : horarioTurno(t)?.hora_fin.slice(0, 5)}</p>
        </div>
        <div className="t3-ficha-acciones no-imprimir">
          <BotonImprimir texto="Imprimir parte del turno" />
          {correccion && permisos.operaPlanta && <Link href={`/planta/${t.id}`} className="boton">Registrar corrección</Link>}
          {correccion && (
            <FormularioAccion accion={terminarCorreccion.bind(null, t.id)} boton="Terminar corrección" claseBoton="boton secundario">{null}</FormularioAccion>
          )}
        </div>
      </div>
      {sp.imprimir === '1' && <AutoImprimir />}

      {t.estado === 'cerrado' && !correccion && porDia && (
        <div role="status" className="t3-con-motivo no-imprimir" id="aprobar">
          <strong>Se aprueba con el Cierre del día</strong>
          <p>La salida de soya y las mermas de este turno vienen del cierre del día, repartidas según lo envasado. <Link href={hrefDia}>Ir al cierre del día</Link></p>
        </div>
      )}
      {t.estado === 'cerrado' && !correccion && !porDia && permisos.apruebaTurnos && propio && !permisos.reabreTurnos && (
        <div role="status" className="t3-con-motivo no-imprimir" id="aprobar">
          <strong>Usted registró este turno</strong>
          <p>Lo aprueba otra persona de producción o el administrador.</p>
        </div>
      )}
      {t.estado === 'cerrado' && !correccion && !porDia && permisos.apruebaTurnos && (!propio || permisos.reabreTurnos) && (
        <details className={`agregar panel-nuevo tr-aprobar t3-aprobar${pideMotivo ? ' fuera' : ''} no-imprimir`} id="aprobar" open={pideMotivo}>
          <summary><span className="si-cerrado">Aprobar turno</span><span className="si-abierto"><strong>{dif.fuera ? 'Aprobar fuera de la tolerancia' : rendRevisar ? 'Aprobar con el rendimiento por revisar' : propio ? 'Aprobar un turno que usted registró' : '¿Aprobar el turno?'}</strong>
            <span>{dif.fuera
              ? `La diferencia (${dif.diferenciaPct == null ? 'sin materia prima registrada' : pctSigno(dif.diferenciaPct)}) está fuera de la tolerancia de ±${limites.toleranciaPct.toLocaleString('es-BO')} %. Revise lo registrado y, para aprobar, escriba el motivo: quedará con su nombre.`
              : rendRevisar
                ? `${rendimiento?.aviso}. Para aprobar, escriba el motivo: quedará con su nombre.`
              : propio
                ? 'Usted abrió este turno o anotó registros en él. Como administrador puede aprobarlo: escriba el motivo, quedará en el historial como «Aprobación propia».'
                : corrigeHasta != null && corrigeHasta > Date.now()
                  ? `La línea puede corregir este turno hasta las ${horaBolivia(new Date(corrigeHasta).toISOString())}. Si aprueba ahora, ya no podrá corregirse.`
                  : 'La línea ya no puede corregir este turno. Después de aprobar, solo el administrador puede corregirlo, con motivo.'}</span></span></summary>
          <FormularioAccion accion={aprobarTurno.bind(null, t.id)} boton={pideMotivo ? 'Aprobar con motivo' : 'Sí, aprobar'} cancelar>
            {pideMotivo ? <label>Motivo <Req /><textarea name="motivo" required minLength={5} rows={3} maxLength={300} placeholder={rendRevisar && !dif.fuera ? 'Ej. Consumo confirmado con el parte escrito; merma registrada en el turno siguiente' : propio && !dif.fuera ? 'Ej. Jefe de turno ausente: registré el turno con sus datos' : 'Ej. Merma de limpieza de silo registrada en el turno siguiente'} /></label> : null}
          </FormularioAccion>
        </details>
      )}

      {vencido && venc.fin != null && (
        <div role="alert" className="tr-sin-cerrar">
          <span className="tr-sin-cerrar-icono" aria-hidden="true">!</span>
          <div>
            <strong>Sin cerrar: terminó a las {finTexto(venc.fin, t.fecha)} ({haceTexto(venc.pasadoMin)})</strong>
            <p>El turno ya no acepta registros y la línea no puede abrir el siguiente. El jefe debe cerrarlo con su PIN.</p>
          </div>
          <Link href={`/planta/${t.id}/cerrar`} className="boton peligro">Cerrar turno</Link>
        </div>
      )}

      {correccion && (
        <div role="status" className="tn-correccion">
          <div>
            <strong>En corrección{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}{t.motivo_reapertura ? ` · «${t.motivo_reapertura}»` : ''}</strong>
            <p>El turno sigue cerrado y la línea trabaja con normalidad. Hasta las {horaBolivia(t.correccion_hasta)} se pueden agregar o anular registros{permisos.operaPlanta ? <> en <Link href={`/planta/${t.id}`}>el registro del turno</Link></> : null}; después vuelve a «Por aprobar».</p>
          </div>
        </div>
      )}

      {conMotivo && (
        <div role="status" className="t3-con-motivo" id="aprobacion">
          <strong>Aprobado con motivo · {t.aprobador?.nombre ?? 'Producción'}{t.aprobado_en ? ` · ${horaConDia(t.aprobado_en, t.fecha)}` : ''}</strong>
          <p>«{t.motivo_aprobacion}»</p>
        </div>
      )}

      {rendRevisar && (
        <div role="alert" className="mensaje-aviso">Rendimiento de {rendimiento?.rendimiento_pct == null ? '—' : `${Number(rendimiento.rendimiento_pct).toLocaleString('es-BO')} %`}: revise consumo y mermas antes de aprobar{rendimiento?.sin_merma ? ' (el turno no tiene mermas registradas)' : ''}.</div>
      )}

      <div className="rp-cifras t3-cifras-ficha">
        <div><small>Diferencia</small>
          <strong className={t.estado === 'abierto' ? undefined : dif.fuera ? 'rojo' : undefined}>{t.estado === 'abierto' ? 'Al cerrar' : dif.diferenciaPct == null ? 'Sin datos' : pctSigno(dif.diferenciaPct)}</strong>
          <span>{t.estado === 'abierto' ? 'Se calcula al cerrar el turno' : `${kgTexto(dif.diferenciaKg)} · tolerancia ±${limites.toleranciaPct.toLocaleString('es-BO')} %`}</span></div>
        <div><small>Entró</small><strong>{kgTexto(r.soyaKg + r.subproductoKg + r.aditivosKg)}</strong><span>Soya {kgTexto(r.soyaKg + r.subproductoKg)} · aditivos {kgTexto(r.aditivosKg)}</span></div>
        <div><small>Envasado</small><strong>{kgTexto(r.envasadoKg)}</strong><span>{[unidadesTexto(r), r.transferidoKg ? `subproducto a silo ${kgTexto(r.transferidoKg)}` : ''].filter(Boolean).join(' · ') || 'Sin envasado'}</span></div>
        {rendimiento?.con_rango && (
          <div><small>Rendimiento</small>
            <strong className={rendRevisar ? 'rojo' : undefined}>{t.estado === 'abierto' ? 'Al cerrar' : rendimiento.rendimiento_pct == null ? 'Sin datos' : `${Number(rendimiento.rendimiento_pct).toLocaleString('es-BO')} %`}</strong>
            <span>Envasado ÷ consumo · rango {rendimiento.min_pct ?? 0} a {rendimiento.max_pct ?? 100} %</span></div>
        )}
        <div><small>Merma (pérdida)</small><strong className={mermaAlta ? 'rojo' : undefined}>{kgTexto(r.descarteKg)}{merma != null ? ` · ${merma.toLocaleString('es-BO')} %` : ''}</strong>
          <span>{mermaAlta ? `Más de ${limites.mermaAlertaPct.toLocaleString('es-BO')} %: revisar · ` : ''}Descarte, en % de lo que entró</span></div>
        <div><small>HIS-EXT (aprovechado)</small><strong>{kgTexto(r.hisExtKg)}{hisExt != null ? ` · ${hisExt.toLocaleString('es-BO')} %` : ''}</strong>
          <span>Al silo HIS{r.reprocesoKg > 0 ? ` · reproceso ${kgTexto(r.reprocesoKg)} (no suma)` : ''}</span></div>
        <div><small>Paradas</small><strong className={r.paradaMin >= limites.paradaAmbarMin ? 'oro' : undefined}>{r.paradaMin} min</strong><span>{r.paradas} parada{r.paradas === 1 ? '' : 's'}</span></div>
      </div>

      {balance && <TarjetaBalance b={balance} referencia="Referencia: el balance oficial es el del día." enCurso={t.estado === 'abierto'} eventos={r.eventos} />}
      {estimado && (
        <div className="he-dos">
          <TarjetaEstimado e={estimado} turnoId={t.id} opera={permisos.operaPlanta} />
          {silosProducto && <TarjetaSilosProducto silos={silosProducto} lineaId={t.linea_id} turnoId={t.id} opera={permisos.operaPlanta} />}
        </div>
      )}
      {oee && <TarjetaOee o={oee} desde={t.abierto_en} hasta={t.cerrado_en} />}

      <div className="rp-dos">
        <div className="rp-principal">
          <div className="tarjeta">
            <h2>Firmas</h2>
            <dl className="ficha-datos">
              <div><dt>Abrió</dt><dd>{t.jefe_apertura?.nombre} · {horaConDia(t.abierto_en, t.fecha)}</dd></div>
              <div><dt>Cerró y entregó</dt><dd>{t.jefe_cierre ? `${t.jefe_cierre.nombre} · ${horaConDia(t.cerrado_en, t.fecha)}` : 'Sigue abierto'}</dd></div>
              {t.estado !== 'abierto' && <div><dt>Recibió</dt><dd>{t.jefe_recibio ? `${t.jefe_recibio.nombre}${t.recibido_en ? ` · ${horaConDia(t.recibido_en, t.fecha)}` : ''}` : 'Todavía nadie'}</dd></div>}
              <div><dt>Aprobó</dt><dd>{t.aprobado_en ? `${t.aprobador?.nombre ?? 'Producción'} · ${horaConDia(t.aprobado_en, t.fecha)}${conMotivo ? ' · con motivo' : ''}` : '—'}</dd></div>
              {t.motivo_reapertura && <div><dt>Reabierto</dt><dd>{t.motivo_reapertura}{t.reabierto_en ? ` · ${horaConDia(t.reabierto_en, t.fecha)}` : ''}</dd></div>}
            </dl>
          </div>
          <div className="tarjeta">
            <h2>Novedades</h2>
            <p>{t.novedades ?? 'Sin novedades.'}</p>
          </div>
          <div className="tarjeta" id="historial">
            <h2>Historial de cambios</h2>
            <ol className="t3-historial">
              <li><strong>Abierto</strong><span>{t.jefe_apertura?.nombre} · {horaConDia(t.abierto_en, t.fecha)}</span></li>
              {t.cerrado_en && <li><strong>Cerrado</strong><span>{t.jefe_cierre?.nombre} · {horaConDia(t.cerrado_en, t.fecha)}</span></li>}
              {historial.map((h) => (
                <li key={h.id} className={h.accion === 'aprobado_con_motivo' || h.accion === 'corregir' ? 'con-motivo' : undefined}>
                  <strong>{ACCION_HISTORIAL[h.accion] ?? h.accion}{h.diferencia_pct != null ? ` · diferencia ${pctSigno(Number(h.diferencia_pct))}` : ''}</strong>
                  <span>{h.usuario?.nombre ?? 'Sistema'} · {horaConDia(h.creado_en, t.fecha)}</span>
                  {h.motivo && <p>«{h.motivo}»</p>}
                </li>
              ))}
              {historial.length === 0 && t.aprobado_en && <li><strong>Aprobado</strong><span>{t.aprobador?.nombre ?? 'Producción'} · {horaConDia(t.aprobado_en, t.fecha)}</span></li>}
            </ol>
          </div>
          <div className="tarjeta">
            <h2>Energía</h2>
            {porEquipo.length === 0 ? <p className="ayuda">La línea no tiene equipos con medidor.</p> : (
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
                <thead><tr><th>Equipo</th><th>Inicio</th><th>Final</th><th>Consumo del turno</th></tr></thead>
                <tbody>{porEquipo.map((e) => (
                  <tr key={e.nombre}><td><strong>{e.nombre}</strong></td><td data-etiqueta="Inicio">{kwh(e.inicio)}</td><td data-etiqueta="Final">{kwh(e.fin)}</td>
                    <td data-etiqueta="Consumo del turno">{e.inicio != null && e.fin != null ? kwh(e.fin - e.inicio) : '—'}</td></tr>
                ))}</tbody>
              </table></div>
            )}
          </div>
          {costo && <DatosCostoBloque d={costo} hrefCsv={`/produccion/turnos/${t.id}/costo`} />}
        </div>
        <aside className="rp-lateral">
          {puedeCorregir && t.estado !== 'abierto' && !correccion && (
            <details className="agregar panel-nuevo no-imprimir" id="corregir" open={sp.corregir === '1'}>
              <summary><span className="si-cerrado">Corregir</span><span className="si-abierto"><strong>Corregir el turno</strong><span>{permisos.reabreTurnos
                ? 'El turno sigue cerrado (con su firma y su lectura final) y acepta registros 2 horas, sin parar la línea. Si estaba aprobado, vuelve a «Por aprobar» al terminar la corrección.'
                : `Producción puede corregirlo hasta ${plazoTurnoH(t)} horas después del fin del turno (${venc.fin != null ? horaConDia(new Date(venc.fin + plazoTurnoH(t) * 3_600_000).toISOString(), t.fecha) : ''}). El turno sigue cerrado y acepta registros 2 horas, sin parar la línea.`}</span></span></summary>
              <FormularioAccion accion={reabrirTurno.bind(null, t.id)} boton="Corregir (reabrir)" claseBoton="boton secundario" cancelar>
                <label>Motivo <Req /><textarea name="motivo" required rows={3} maxLength={300} placeholder="Ej. Faltó registrar una merma" /></label>
              </FormularioAccion>
            </details>
          )}
          <div className="pl-panel">
            <div className="pl-panel-cabeza pl-panel-cabeza-clara"><strong>Lo registrado</strong><small>{r.eventos} evento{r.eventos === 1 ? '' : 's'}{r.anulados ? ` · ${r.anulados} anulado${r.anulados === 1 ? '' : 's'}` : ''}</small></div>
            <ListaEventos eventos={eventos} turnoId={t.id} anula={admite && permisos.operaPlanta} fecha={t.fecha} />
          </div>
        </aside>
      </div>
    </section>
  );
}
