import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { horaCorta } from '@/lib/inspeccion';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import {
  bs, lunesDe, PRESENTACIONES_ESTIBA, resumenSemana, semanaTerminada, sumarDias, sumarUnidades, textoSemana, textoTrabajos, textoUnidades,
  type Liquidacion, TEXTO_TIPO, TEXTO_UNIDAD_TRABAJO, type TarifasEn, type TipoCuadrilla, type UnidadTrabajo,
} from '@/lib/estiba';
import {
  agregarAjusteEstiba, asignarCuadrillaVarios, fijarEstibaObligatoria, fijarTarifaDesde, guardarCuadrilla, guardarTrabajoEstiba, pagarEstiba,
  quitarAjusteEstiba, quitarTarifaEstiba,
} from '../acciones';

export const dynamic = 'force-dynamic';

interface Cuadrilla { id: string; nombre: string; jefe: string; telefono: string | null; activa: boolean; tipo: TipoCuadrilla }
interface Trabajo { id: string; nombre: string; unidad: UnidadTrabajo; activo: boolean }
interface Vigencia { id: string; presentacion: string | null; trabajo_id: string | null; monto_bs: number; vigente_desde: string }

/** «02/12/2026». */
const textoFecha = (f: string) => f.split('-').reverse().join('/');

const valida = (f: unknown) => (typeof f === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(f) && !Number.isNaN(Date.parse(f)) ? f : null);

/** Almacén → Estiba (Fase D2): cuadrillas, tarifas y liquidación semanal por saco. */
export default async function PaginaEstiba({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const semana = lunesDe(valida(sp.semana) ?? hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.registraCarga && !permisos.veCostos) notFound();
  const ve = permisos.veCostos;
  const edita = permisos.registraCarga;
  const [{ data: liqData, error }, { data: cuadData }, { data: tarData }, { data: trabData }, { data: vigData }, { data: pagoData }] = await Promise.all([
    supabase.rpc('liquidacion_estiba', { p_semana: semana }),
    supabase.from('cuadrillas').select('id, nombre, jefe, telefono, activa, tipo').order('activa', { ascending: false }).order('nombre'),
    ve ? supabase.rpc('tarifas_estiba_en', { p_fecha: hoy }) : Promise.resolve({ data: null }),
    supabase.from('trabajos_estiba').select('id, nombre, unidad, activo').order('activo', { ascending: false }).order('nombre'),
    ve ? supabase.from('tarifas_estiba_vigencia').select('id, presentacion, trabajo_id, monto_bs, vigente_desde').order('vigente_desde', { ascending: false })
      : Promise.resolve({ data: [] }),
    ve ? supabase.from('pagos_estiba').select('semana').order('semana', { ascending: false }).limit(1) : Promise.resolve({ data: [] }),
  ]);
  const liq = liqData as Liquidacion | null;
  const cuadrillas = (cuadData ?? []) as Cuadrilla[];
  const activas = cuadrillas.filter((c) => c.activa);
  const vigentes = (tarData as TarifasEn | null) ?? { presentaciones: {}, trabajos: {} };
  const tarifas = vigentes.presentaciones;
  const trabajos = (trabData ?? []) as Trabajo[];
  const historial = ((vigData ?? []) as Vigencia[]).map((v) => ({ ...v, monto_bs: Number(v.monto_bs) }));
  const ultimaPagada = ((pagoData ?? []) as { semana: string }[])[0]?.semana;
  // Una tarifa no se quita si rige en una semana ya pagada (hasta el domingo de la última pagada).
  const ultimoDiaPagado = ultimaPagada ? sumarDias(ultimaPagada, 6) : null;
  const nombreTarifa = (v: Vigencia) => (v.presentacion
    ? PRESENTACIONES_ESTIBA.find((p) => p.id === v.presentacion)?.nombre ?? v.presentacion
    : trabajos.find((t) => t.id === v.trabajo_id)?.nombre ?? 'Trabajo');
  const unidadTarifa = (v: Vigencia) => (v.presentacion
    ? PRESENTACIONES_ESTIBA.find((p) => p.id === v.presentacion)?.tarifa ?? ''
    : trabajos.find((t) => t.id === v.trabajo_id)?.unidad === 'camion' ? 'Bs por camión' : 'Bs por saco');
  const precioTrabajo = (t: Trabajo) => vigentes.trabajos[t.id];
  const filas = liq?.cuadrillas ?? [];
  const sinCuadrilla = liq?.sin_cuadrilla ?? [];
  const terminada = semanaTerminada(semana, hoy);
  const enCurso = semana <= hoy && !terminada;
  const r = resumenSemana(filas, sinCuadrilla, tarifas);
  const { unidades, camiones, total, porPagar, pagado } = r;
  const sinTarifa = filas.some((f) => f.sin_tarifa && !f.pagada_en);
  const totalAjustes = filas.reduce((s, f) => s + (f.ajustes ?? []).reduce((x, a) => x + Number(a.monto), 0), 0);
  const signo = (n: number) => `${n > 0 ? '+' : '−'} ${bs(Math.abs(n))}`;

  return (
    <section className="pagina-almacen pagina-estiba">
      <div className="cabecera-estiba">
        <div>
          <nav className="migas-ficha" aria-label="Ruta"><Link href="/almacen">Almacén</Link><span aria-hidden="true">›</span><span>Estiba</span></nav>
          <h1>Estiba por saco</h1>
          <p>Liquidación semanal de las cuadrillas (lunes a domingo) según los sacos contados al cerrar cada camión.
            {!ve && ' Los montos los ven administración, gerencia y logística.'}</p>
        </div>
        <div className="acciones-estiba no-imprimir">
          <nav className="selector-semana" aria-label="Semana">
            <Link href={`/almacen/estiba?semana=${sumarDias(semana, -7)}`} aria-label="Semana anterior">‹</Link>
            <strong>{textoSemana(semana)}{enCurso ? ' (en curso)' : ''}</strong>
            {sumarDias(semana, 7) <= hoy
              ? <Link href={`/almacen/estiba?semana=${sumarDias(semana, 7)}`} aria-label="Semana siguiente">›</Link>
              : <span aria-hidden="true" className="inactivo">›</span>}
          </nav>
          {ve && <a className="boton secundario" href={`/almacen/estiba/exportar?semana=${semana}`}>Excel</a>}
        </div>
      </div>

      {error ? <p className="mensaje-error">No se pudo armar la liquidación: {error.message}</p> : (
        <>
          <div className="cifras-estiba">
            {ve && (
              <div className="cifra-estiba principal"><span>Total {terminada ? 'a pagar' : 'acumulado'}</span><strong>{bs(total)}</strong>
                <small>{r.externas} {r.externas === 1 ? 'cuadrilla externa' : 'cuadrillas externas'} · {terminada ? 'semana terminada' : enCurso ? 'semana en curso' : 'semana futura'}</small></div>
            )}
            <div className="cifra-estiba"><span>Camiones cargados</span><strong>{camiones}</strong>
              <small>{textoUnidades(unidades)}{filas.some((f) => f.detalle.some((d) => d.compartido_con)) ? ' · un camión con relevo cuenta 1 vez' : ''}</small></div>
            {ve && (
              <div className="cifra-estiba"><span>Pagadas</span><strong>{r.pagadas} de {r.externas}</strong>
                <small>{pagado ? `${bs(pagado)} ya pagados` : porPagar ? `${bs(porPagar)} por pagar` : 'Sin pagos'}</small></div>
            )}
            <div className={`cifra-estiba${sinCuadrilla.length ? ' aviso' : ''}`}><span>Sin cuadrilla</span>
              <strong>{sinCuadrilla.length} {sinCuadrilla.length === 1 ? 'camión' : 'camiones'}</strong>
              <small>{sinCuadrilla.length
                ? `${textoUnidades(r.unidadesSinCuadrilla)}${ve && r.estimadoSinCuadrilla != null ? ` · ≈ ${bs(r.estimadoSinCuadrilla)} sin liquidar` : ''}`
                : 'Todos con cuadrilla'}</small></div>
          </div>
          {ve && sinTarifa && (
            <p className="clave-aviso">Falta la tarifa de alguna presentación o trabajo de esta semana: {permisos.esAdmin ? 'cárguela en «Tarifas»' : 'el administrador debe cargarla'} antes de pagar.</p>
          )}
          {ve && liq?.tarifa_cambia && (
            <p className="nota-estimado">Una tarifa cambió a mitad de esta semana: cada camión se paga con la tarifa vigente el día de su cierre de carga.</p>
          )}
        </>
      )}

      <div className="cuerpo-estiba">
        <div className="columna-estiba">
          {!error && (
            <section className="tarjeta-estiba" aria-labelledby="titulo-liquidacion">
              <header className="cabeza-tarjeta-estiba">
                <h2 id="titulo-liquidacion">Liquidación por cuadrilla</h2>
                {ve && <span>Montos visibles solo para admin, gerencia y logística</span>}
              </header>
              {filas.length === 0 ? <p className="nota-estimado relleno-estiba">Ningún camión cargado por una cuadrilla esta semana.</p> : (
                <div className="tabla-desplazable">
                  <table className="tabla-tarjetas tabla-estiba">
                    <thead><tr>
                      <th>Cuadrilla</th><th className="numero">Camiones</th><th className="numero">Unidades</th>
                      {ve && <><th className="numero">Ajustes</th><th className="numero">Total</th></>}
                      <th className="numero">Estado</th>
                    </tr></thead>
                    <tbody>
                      {filas.map((f) => {
                        const ajustes = (f.ajustes ?? []).reduce((s, a) => s + Number(a.monto), 0);
                        return (
                          <tr key={f.cuadrilla_id} className={f.pagada_en ? 'pagada' : undefined}>
                            <td data-etiqueta="Cuadrilla"><strong>{f.nombre}</strong>{f.tipo === 'planta' && <span className="etiqueta etiqueta-planta">Planta</span>}<span className="detalle-celda">Jefe: {f.jefe}{f.tipo === 'planta' ? ' · no cobra estiba' : ''}</span></td>
                            <td data-etiqueta="Camiones" className="numero">{f.camiones}</td>
                            <td data-etiqueta="Unidades" className="numero">{textoUnidades(f.unidades)}</td>
                            {ve && <>
                              <td data-etiqueta="Ajustes" className={`numero ${ajustes > 0 ? 'texto-ok' : ajustes < 0 ? 'texto-descuento' : ''}`}>{ajustes ? signo(ajustes) : '—'}</td>
                              <td data-etiqueta="Total" className="numero"><strong>{f.sin_tarifa && !f.pagada_en ? <span className="texto-alerta">Falta tarifa</span> : bs(f.total)}</strong></td>
                            </>}
                            <td data-etiqueta="Estado" className="numero">{f.tipo === 'planta'
                              ? <span className="etiqueta-estiba">No cobra estiba</span>
                              : f.pagada_en
                              ? <span className="etiqueta-estiba pagada">✓ Pagada<small>{horaCorta(f.pagada_en)}{f.pagada_por ? ` · ${f.pagada_por}` : ''}</small></span>
                              : ve && terminada && !f.sin_tarifa
                                ? <FormularioAccion accion={pagarEstiba.bind(null, semana, f.cuadrilla_id)} boton="✓ Pagar" claseBoton="boton boton-chico"
                                    confirmar={`¿Ya se pagó ${bs(f.total)} a ${f.nombre}? La semana queda cerrada y no cambia más.`}><></></FormularioAccion>
                                : <span className="etiqueta-estiba">{terminada ? 'Por pagar' : 'En curso'}</span>}</td>
                          </tr>
                        );
                      })}
                    </tbody>
                    {filas.length > 1 && (
                      <tfoot><tr>
                        <th>Total semana</th><td className="numero">{camiones - sinCuadrilla.length}</td>
                        <td className="numero">{textoUnidades(sumarUnidades(filas.map((f) => f.unidades)))}</td>
                        {ve && <><td className="numero">{totalAjustes ? signo(totalAjustes) : '—'}</td><td className="numero">{bs(total)}</td></>}
                        <td />
                      </tr></tfoot>
                    )}
                  </table>
                </div>
              )}

              {filas.length > 0 && (
                <div className="detalles-estiba">
                  {filas.map((f) => (
                    <details key={f.cuadrilla_id} className="detalle-estiba">
                      <summary><strong>{f.nombre}</strong><span>{f.camiones} {f.camiones === 1 ? 'camión' : 'camiones'}{ve && f.ajustes?.length ? ` · ${f.ajustes.length} ${f.ajustes.length === 1 ? 'ajuste' : 'ajustes'}` : ''}</span><span className="accion-bloque">Ver detalle{ve && !f.pagada_en ? ' y ajustes' : ''}</span></summary>
                      {f.detalle.length > 0 && (
                        <ul className="lista-simple">
                          {f.detalle.map((c) => (
                            <li key={c.asignacion_id}>{horaCorta(c.fin_carga)} · <Link href={`/almacen/${c.asignacion_id}`}>{c.placa ?? 'Camión'}</Link>
                              {' '}· <Link href={`/misiones/${c.mision_id}`}>{c.mision}</Link> · {textoUnidades(c.unidades)}
                              {c.trabajos?.length ? <> · <span className="trabajos-camion">+ {textoTrabajos(c.trabajos)}</span></> : null}
                              {ve && c.monto != null ? ` · ${c.monto_trabajos ? `${bs(c.base)} + ${bs(c.monto_trabajos)} = ` : ''}${bs(c.monto)}` : ''}
                              {c.compartido_con && <span className="etiqueta etiqueta-compartido" title={`Relevo con ${c.compartido_con}`}>Compartido con {c.compartido_con}</span>}</li>
                          ))}
                        </ul>
                      )}
                      {ve && (f.ajustes ?? []).length > 0 && (
                        <ul className="lista-simple">
                          {(f.ajustes ?? []).map((a) => (
                            <li key={a.id} className="ajuste-estiba">
                              <span>{a.monto > 0 ? 'Extra' : 'Descuento'} {bs(Math.abs(a.monto))}: {a.motivo}</span>
                              {!f.pagada_en && (
                                <FormularioAccion accion={quitarAjusteEstiba.bind(null, a.id)} boton="Quitar" claseBoton="boton boton-chico secundario"
                                  confirmar="¿Quitar este ajuste?"><></></FormularioAccion>
                              )}
                            </li>
                          ))}
                        </ul>
                      )}
                      {ve && !f.pagada_en && (
                        <FormularioAccion accion={agregarAjusteEstiba.bind(null, semana, f.cuadrilla_id)} boton="Agregar ajuste" claseBoton="boton secundario" clase="form-ajuste">
                          <div className="rejilla rejilla-2">
                            <label>Monto (Bs) <Req /><input name="monto" inputMode="decimal" required placeholder="Ej. 50 o -20" autoComplete="off" /></label>
                            <label>Motivo <Req /><input name="motivo" required minLength={3} maxLength={200} placeholder="Ej. descarga de urea, sacos rotos" /></label>
                          </div>
                          <p className="ayuda-campo">Positivo si es un extra; con «-» si es un descuento.</p>
                        </FormularioAccion>
                      )}
                    </details>
                  ))}
                </div>
              )}
            </section>
          )}
        </div>

        <aside className="lateral-estiba">
          {sinCuadrilla.length > 0 && (
            <section className="tarjeta-estiba aviso-estiba" aria-labelledby="titulo-sin-cuadrilla">
              <h2 id="titulo-sin-cuadrilla">⚠ {sinCuadrilla.length === 1 ? 'Camión sin cuadrilla' : `${sinCuadrilla.length} camiones sin cuadrilla`}</h2>
              <p className="detalle">Hasta que la elija, no entran en la liquidación.
                {ve && r.estimadoSinCuadrilla != null ? ` Estimado a la tarifa vigente: ${bs(r.estimadoSinCuadrilla)}.` : ''}</p>
              {edita && activas.length > 0 ? (
                <FormularioAccion accion={asignarCuadrillaVarios} boton={sinCuadrilla.length === 1 ? 'Asignar' : 'Asignar a los marcados'} claseBoton="boton boton-chico" clase="form-cuadrilla-lote">
                  <ul className="lista-sin-cuadrilla">
                    {sinCuadrilla.map((c) => (
                      <li key={c.asignacion_id}>
                        <label className="casilla casilla-camion">
                          <input type="checkbox" name="camion" value={c.asignacion_id} defaultChecked />
                          <span><strong>{c.placa ?? 'Camión'} · {c.mision}</strong>
                            <span className="detalle">Cerrado {horaCorta(c.fin_carga)} · {textoUnidades(c.unidades)}</span></span>
                        </label>
                        <span className="enlaces-camion"><Link href={`/almacen/${c.asignacion_id}`}>Ficha</Link> · <Link href={`/misiones/${c.mision_id}`}>Misión</Link></span>
                      </li>
                    ))}
                  </ul>
                  <label><span className="solo-lector">Cuadrilla</span>
                    <select name="cuadrilla" required defaultValue="" aria-label="Cuadrilla para los camiones marcados">
                      <option value="" disabled>Elegir cuadrilla</option>
                      {activas.map((q) => <option key={q.id} value={q.id}>{q.nombre} ({q.jefe})</option>)}
                    </select>
                  </label>
                </FormularioAccion>
              ) : (
                <ul className="lista-sin-cuadrilla">
                  {sinCuadrilla.map((c) => (
                    <li key={c.asignacion_id}>
                      <strong><Link href={`/almacen/${c.asignacion_id}`}>{c.placa ?? 'Camión'}</Link> · <Link href={`/misiones/${c.mision_id}`}>{c.mision}</Link></strong>
                      <span className="detalle">Cerrado {horaCorta(c.fin_carga)} · {textoUnidades(c.unidades)}</span>
                    </li>
                  ))}
                </ul>
              )}
            </section>
          )}

          {ve && (
            <section className="tarjeta-estiba" aria-labelledby="titulo-tarifas">
              <header className="cabeza-tarjeta-estiba"><h2 id="titulo-tarifas">Tarifas</h2><span>Vigentes hoy</span></header>
              <dl className="lista-tarifas">
                {PRESENTACIONES_ESTIBA.map((p) => <div key={p.id}><dt>{p.nombre}</dt><dd>{tarifas[p.id] != null ? bs(tarifas[p.id]) : <span className="detalle">Sin tarifa</span>}</dd></div>)}
                {trabajos.filter((t) => t.activo).map((t) => (
                  <div key={t.id}><dt>{t.nombre} <span className="detalle">({TEXTO_UNIDAD_TRABAJO[t.unidad]})</span></dt>
                    <dd>{precioTrabajo(t) != null ? bs(precioTrabajo(t)) : <span className="detalle">Sin precio</span>}</dd></div>
                ))}
              </dl>
              <p className="ayuda-campo">Cada camión se paga con la tarifa vigente el día de su cierre de carga.</p>
              {permisos.esAdmin && (
                <details className="agregar no-imprimir">
                  <summary>Cambiar una tarifa</summary>
                  <FormularioAccion accion={fijarTarifaDesde} boton="Guardar tarifa" cancelar clase="form-ajuste">
                    <label>Presentación o trabajo <Req />
                      <select name="que" required defaultValue="">
                        <option value="" disabled>Elegir</option>
                        <optgroup label="Por presentación">
                          {PRESENTACIONES_ESTIBA.map((p) => <option key={p.id} value={p.id}>{p.nombre} ({p.tarifa})</option>)}
                        </optgroup>
                        {trabajos.some((t) => t.activo) && (
                          <optgroup label="Trabajos adicionales">
                            {trabajos.filter((t) => t.activo).map((t) => <option key={t.id} value={`t:${t.id}`}>{t.nombre} (Bs {TEXTO_UNIDAD_TRABAJO[t.unidad]})</option>)}
                          </optgroup>
                        )}
                      </select>
                    </label>
                    <div className="rejilla rejilla-2">
                      <label>Monto (Bs) <Req /><input name="monto" inputMode="decimal" required placeholder="Ej. 0,70" autoComplete="off" /></label>
                      <label>Vigente desde <Req /><input name="desde" type="date" required defaultValue={hoy}
                        min={ultimoDiaPagado ? sumarDias(ultimoDiaPagado, 1) : undefined} /></label>
                    </div>
                    <p className="ayuda-campo">Puede ser una fecha pasada (corrige camiones aún no pagados) o futura (rige desde ese día).
                      {ultimoDiaPagado ? ` Ya está pagado hasta el ${textoFecha(ultimoDiaPagado)}: la tarifa nueva rige desde el día siguiente o después.` : ''}</p>
                  </FormularioAccion>
                </details>
              )}
              {historial.length > 0 && (
                <details className="agregar no-imprimir">
                  <summary>Historial de tarifas ({historial.length})</summary>
                  <ul className="lista-simple historial-tarifas">
                    {historial.map((v) => {
                      const usada = ultimoDiaPagado != null && v.vigente_desde <= ultimoDiaPagado;
                      return (
                        <li key={v.id}>
                          <span><strong>{nombreTarifa(v)}</strong> · {bs(v.monto_bs)} <span className="detalle">{unidadTarifa(v).replace('Bs ', '')}</span>
                            <span className="detalle"> · desde {textoFecha(v.vigente_desde)}{v.vigente_desde > hoy ? ' (próxima)' : ''}{usada ? ' · usada en semanas pagadas' : ''}</span></span>
                          {permisos.esAdmin && !usada && (
                            <FormularioAccion accion={quitarTarifaEstiba.bind(null, v.id)} boton="Quitar" claseBoton="boton boton-chico secundario"
                              confirmar={`¿Quitar la tarifa de ${nombreTarifa(v)} desde el ${textoFecha(v.vigente_desde)}? Vuelve a regir la anterior.`}><></></FormularioAccion>
                          )}
                        </li>
                      );
                    })}
                  </ul>
                </details>
              )}
              {permisos.esAdmin && (
                <div className="obligatoria-estiba">
                  <FormularioAccion accion={fijarEstibaObligatoria} boton="Guardar" claseBoton="boton boton-chico secundario" clase="form-ajuste">
                    <label className="casilla casilla-secundaria">
                      <input type="checkbox" name="obligatoria" defaultChecked={liq?.obligatoria ?? false} />
                      <span>Cuadrilla obligatoria
                        <span className="ayuda-campo">{liq?.obligatoria ? 'Hoy bloquea el cierre sin cuadrilla.' : 'Hoy es opcional: si falta, queda una alerta.'}</span></span>
                    </label>
                  </FormularioAccion>
                </div>
              )}
            </section>
          )}

          <section className="tarjeta-estiba" aria-labelledby="titulo-trabajos">
            <header className="cabeza-tarjeta-estiba"><h2 id="titulo-trabajos">Trabajos adicionales</h2></header>
            <p className="detalle">Lo que se paga aparte de la carga, como etiquetado o cosido. Almacén los marca al cerrar la carga de cada camión.</p>
            {trabajos.length === 0 ? <p className="nota-estimado">Aún no hay trabajos adicionales.</p> : (
              <ul className="lista-cuadrillas">
                {trabajos.map((t) => (
                  <li key={t.id} className={t.activo ? undefined : 'inactivo'}>
                    <div><strong>{t.nombre}</strong><span className="etiqueta">{TEXTO_UNIDAD_TRABAJO[t.unidad]}</span>{!t.activo && <span className="etiqueta">Inactivo</span>}
                      {ve && <span className="detalle">{precioTrabajo(t) != null ? `${bs(precioTrabajo(t))} ${TEXTO_UNIDAD_TRABAJO[t.unidad]}` : 'Sin precio vigente'}</span>}</div>
                    {permisos.esAdmin && (
                      <details className="agregar no-imprimir">
                        <summary>Corregir</summary>
                        <FormularioAccion accion={guardarTrabajoEstiba.bind(null, t.id)} boton="Guardar" cancelar clase="form-ajuste">
                          <label>Nombre <Req /><input name="nombre" required maxLength={60} defaultValue={t.nombre} /></label>
                          <label>Se cobra <select name="unidad" defaultValue={t.unidad}>
                            <option value="saco">Por saco</option><option value="camion">Por camión</option>
                          </select></label>
                          <label className="casilla casilla-secundaria"><input type="checkbox" name="activo" defaultChecked={t.activo} />
                            <span>Activo<span className="ayuda-campo">Un trabajo inactivo no aparece al cerrar la carga.</span></span></label>
                          <p className="ayuda-campo">El precio se cambia en «Tarifas», con su fecha.</p>
                        </FormularioAccion>
                      </details>
                    )}
                  </li>
                ))}
              </ul>
            )}
            {permisos.esAdmin && (
              <details className="agregar no-imprimir">
                <summary>Crear trabajo</summary>
                <FormularioAccion accion={guardarTrabajoEstiba.bind(null, null)} boton="Crear" cancelar clase="form-ajuste">
                  <label>Nombre <Req /><input name="nombre" required maxLength={60} placeholder="Ej. Etiquetado" /></label>
                  <label>Se cobra <Req /><select name="unidad" required defaultValue="saco">
                    <option value="saco">Por saco</option><option value="camion">Por camión</option>
                  </select></label>
                  <div className="rejilla rejilla-2">
                    <label>Precio (Bs) <input name="precio" inputMode="decimal" placeholder="Ej. 0,20" autoComplete="off" /></label>
                    <label>Vigente desde <input name="desde" type="date" defaultValue={hoy} min={ultimoDiaPagado ? sumarDias(ultimoDiaPagado, 1) : undefined} /></label>
                  </div>
                </FormularioAccion>
              </details>
            )}
          </section>

          <section className="tarjeta-estiba" aria-labelledby="titulo-cuadrillas">
            <header className="cabeza-tarjeta-estiba"><h2 id="titulo-cuadrillas">Cuadrillas ({activas.length} {activas.length === 1 ? 'activa' : 'activas'})</h2></header>
            <p className="detalle">Cada cuadrilla con su jefe, que es a quien se paga. Hasta dos por camión (relevo); las de planta no cobran estiba.</p>
            {cuadrillas.length === 0 ? <p className="nota-estimado">Aún no hay cuadrillas registradas.</p> : (
              <ul className="lista-cuadrillas">
                {cuadrillas.map((q) => (
                  <li key={q.id} className={q.activa ? undefined : 'inactivo'}>
                    <div><strong>{q.nombre}</strong><span className={`etiqueta${q.tipo === 'planta' ? ' etiqueta-planta' : ''}`}>{TEXTO_TIPO[q.tipo]}</span>{!q.activa && <span className="etiqueta">Inactiva</span>}
                      <span className="detalle">Jefe: {q.jefe}{q.telefono ? ` · ${q.telefono}` : ''}</span></div>
                    {edita && (
                      <details className="agregar no-imprimir">
                        <summary>Corregir</summary>
                        <FormularioAccion accion={guardarCuadrilla.bind(null, q.id)} boton="Guardar" cancelar clase="form-ajuste">
                          <label>Nombre <Req /><input name="nombre" required maxLength={80} defaultValue={q.nombre} /></label>
                          <label>Jefe <Req /><input name="jefe" required maxLength={80} defaultValue={q.jefe} /></label>
                          <label>Teléfono <input name="telefono" inputMode="tel" maxLength={20} defaultValue={q.telefono ?? ''} /></label>
                          <label>Tipo <select name="tipo" defaultValue={q.tipo}>
                            <option value="externa">Externa (cobra por saco)</option><option value="planta">Planta (personal propio, no cobra)</option>
                          </select></label>
                          <label className="casilla casilla-secundaria"><input type="checkbox" name="activa" defaultChecked={q.activa} />
                            <span>Activa<span className="ayuda-campo">Una cuadrilla inactiva no aparece al cerrar la carga.</span></span></label>
                        </FormularioAccion>
                      </details>
                    )}
                  </li>
                ))}
              </ul>
            )}
            {edita && (
              <details className="agregar no-imprimir" open={cuadrillas.length === 0}>
                <summary>Registrar cuadrilla</summary>
                <FormularioAccion accion={guardarCuadrilla.bind(null, null)} boton="Registrar" cancelar clase="form-ajuste">
                  <label>Nombre <Req /><input name="nombre" required maxLength={80} placeholder="Ej. Cuadrilla Mamani" /></label>
                  <label>Jefe <Req /><input name="jefe" required maxLength={80} placeholder="Ej. Pedro Mamani" /></label>
                  <label>Teléfono <input name="telefono" inputMode="tel" maxLength={20} placeholder="Ej. 70012345" /></label>
                  <label>Tipo <select name="tipo" defaultValue="externa">
                            <option value="externa">Externa (cobra por saco)</option><option value="planta">Planta (personal propio, no cobra)</option>
                          </select></label>
                </FormularioAccion>
              </details>
            )}
          </section>
        </aside>
      </div>
    </section>
  );
}
