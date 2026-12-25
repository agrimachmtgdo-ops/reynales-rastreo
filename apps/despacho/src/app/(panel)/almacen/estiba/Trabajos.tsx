import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeLectura } from '@/lib/errores';
import { cuantos } from '@/lib/cargaLocal';
import { bs, cifra, fechaBolivia, sumarDias } from '@/lib/estiba';
import { PRESENTACIONES } from '@/lib/ventaLocal';
import {
  enlaceOrigen, ESTADOS_TRABAJO, nombreModalidad, nombreOrigen, ORIGENES, textoLabores, type EstibaNota, type OpcionesEstiba, type TrabajoEstiba,
} from '@/lib/estibaLocal';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { decidirCorreccionEstiba, proponerCorreccionEstiba, registrarTrabajoInterno } from '../acciones';
import Identificar from './Identificar';

const dia = (f: string) => f.split('-').reverse().join('/');
const esFecha = (f: unknown): f is string => typeof f === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(f) && !Number.isNaN(Date.parse(f));
const TONO = { neutral: '', espera: ' envio-planificado', error: ' solicitud-rechazado', ok: ' solicitud-confirmado' };

/** Estiba › Trabajos: todo lo que hicieron las cuadrillas (exportación, ventas nacionales y locales, trabajos internos) con su estado. */
export default async function Trabajos({ sp, hoy, registra, regulariza }: {
  sp: Record<string, string | string[] | undefined>; hoy: string; /** Almacén. */ registra: boolean; /** Administración o Gerencia. */ regulariza: boolean;
}) {
  const hasta = esFecha(sp.hasta) ? sp.hasta : hoy;
  const desde = esFecha(sp.desde) && sp.desde <= hasta ? sp.desde : sumarDias(hasta, -30);
  const origen = ORIGENES.some((o) => o.id === sp.origen) ? String(sp.origen) : '';
  const estado = typeof sp.estado === 'string' && sp.estado in ESTADOS_TRABAJO ? sp.estado : '';
  const cuadrilla = typeof sp.cuadrilla === 'string' ? sp.cuadrilla : '';
  const supabase = await crearClienteServidor();
  const { data: plantas } = await supabase.rpc('vl_plantas_lista');
  const [{ data, error }, { data: opData, error: eOp }, notas] = await Promise.all([
    supabase.rpc('estiba_trabajos_lista', { p_desde: desde, p_hasta: hasta }),
    supabase.rpc('estiba_opciones'),
    Promise.all(((plantas ?? []) as { unidad_id: string; activa: boolean }[]).filter((p) => p.activa).map((p) => supabase.rpc('vl_estiba_notas', { p_unidad: p.unidad_id }))),
  ]);
  const opciones = opData as OpcionesEstiba | null;
  const todos = (data ?? []) as TrabajoEstiba[];
  const lista = todos.filter((t) => (!origen || t.origen === origen) && (!estado || t.estado === estado) && (!cuadrilla || t.cuadrilla_id === cuadrilla));
  const ve = opciones?.ve_montos ?? false;
  const locales = notas.flatMap((n) => (n.data ?? []) as EstibaNota[]);
  const eNotas = notas.find((n) => n.error)?.error ?? null;
  const porIdentificar = locales.filter((n) => n.faltan);
  const completas = locales.filter((n) => !n.faltan && fechaBolivia(n.cargada_en) >= sumarDias(hoy, -31)).slice(0, 30);
  const porCuadrilla = [...new Map(todos.filter((t) => t.cuadrilla_id).map((t) => [t.cuadrilla_id!, t.cuadrilla!])).entries()].sort((a, b) => a[1].localeCompare(b[1]));
  const total = lista.reduce((s, t) => s + Number(t.importe ?? 0), 0);
  const correcciones = todos.filter((t) => t.correccion);
  const puede = (n: EstibaNota) => opciones && (regulariza || (registra && fechaBolivia(n.cargada_en) === hoy));

  return (
    <>
      <section id="por-identificar" className="tarjeta-estiba" aria-labelledby="t-identificar">
        <header className="cabeza-tarjeta-estiba"><h2 id="t-identificar">Ventas locales por identificar ({porIdentificar.length})</h2></header>
        {eNotas ? <p className="mensaje-error">{mensajeLectura('las ventas locales cargadas', eNotas)}</p>
          : porIdentificar.length === 0 ? <p className="nota-estimado">Todas las ventas locales cargadas tienen anotado quién las cargó.</p> : (
            <>
              <p className="detalle">El sistema no supone quién cargó ni si ya se pagó. Las de hoy las completa Almacén; las anteriores, Administración o Gerencia.</p>
              <ul className="lista-cuadrillas">
                {porIdentificar.map((n) => (
                  <li key={n.nota_id}>
                    <div><strong>{n.codigo} · {n.cliente}</strong>
                      <span className="detalle">Cargada el {dia(fechaBolivia(n.cargada_en))} · {n.faltan!.map((f) => `${f.producto}: ${f.faltan === f.cargados ? '' : 'faltan '}${cuantos(Number(f.faltan), f.presentacion)}`).join(' · ')}{n.estado === 'anulada' ? ' · nota anulada después de cargar' : ''}</span>
                      {n.labores ? <span className="detalle">Ya anotado: {textoLabores(n.labores)}</span> : null}</div>
                    {puede(n) && n.faltan!.every((f) => Number(f.faltan) > 0) ? (
                      <details className="agregar no-imprimir">
                        <summary>Identificar</summary>
                        <Identificar nota={n.nota_id} opciones={opciones!} anterior={fechaBolivia(n.cargada_en) !== hoy}
                          grupos={n.faltan!.map((f) => ({ clave: `${f.producto_id}|${f.presentacion}`, producto_id: f.producto_id, producto: f.producto, presentacion: f.presentacion, sacos: Number(f.faltan) }))} />
                      </details>
                    ) : null}
                  </li>
                ))}
              </ul>
            </>
          )}
      </section>

      {correcciones.length > 0 ? (
        <section className="tarjeta-estiba" aria-labelledby="t-correcciones">
          <header className="cabeza-tarjeta-estiba"><h2 id="t-correcciones">Correcciones por aprobar ({correcciones.length})</h2></header>
          <ul className="lista-cuadrillas">
            {correcciones.map((t) => (
              <li key={t.clave}>
                <div><strong>{t.documento} · {t.cuadrilla ?? nombreModalidad(t.modalidad)}</strong>
                  <span className="detalle">{t.concepto}: de {cifra(Number(t.cantidad))} a {cifra(t.correccion!.cantidad)}{t.correccion!.cantidad === 0 ? ' (no hubo trabajo)' : ''} · {t.correccion!.motivo}{t.correccion!.quien ? ` · la propuso ${t.correccion!.quien}` : ''}</span></div>
                {t.correccion!.puedo_aprobar ? (
                  <div className="acciones-recibo-pendiente">
                    <FormularioAccion accion={decidirCorreccionEstiba.bind(null, t.correccion!.id, true)} boton="Aprobar" claseBoton="boton boton-chico"
                      confirmar={`¿Aprobar la corrección de ${t.documento} a ${cifra(t.correccion!.cantidad)}? Si ya estaba liquidado, la diferencia entra como descuento o extra de la cuadrilla.`}><></></FormularioAccion>
                    <details className="accion-plegada">
                      <summary className="boton boton-chico secundario">Rechazar</summary>
                      <FormularioAccion accion={decidirCorreccionEstiba.bind(null, t.correccion!.id, false)} boton="Rechazar" claseBoton="boton boton-chico secundario" clase="form-ajuste">
                        <label>Motivo <Req /><input name="motivo" required minLength={3} maxLength={300} /></label>
                      </FormularioAccion>
                    </details>
                  </div>
                ) : <small className="motivo-paso">La aprueba el Jefe administrativo financiero o el Gerente General, no quien la propuso</small>}
              </li>
            ))}
          </ul>
        </section>
      ) : null}

      <section className="tarjeta-estiba" aria-labelledby="t-trabajos">
        <header className="cabeza-tarjeta-estiba"><h2 id="t-trabajos">Trabajos realizados</h2>
          <span>{cifra(lista.length)} {lista.length === 1 ? 'trabajo' : 'trabajos'}{ve ? ` · ${bs(total)}` : ''}</span></header>
        <form method="get" className="rejilla rejilla-3 no-imprimir filtros-trabajos-estiba">
          <input type="hidden" name="vista" value="trabajos" />
          <label>Desde <input type="date" name="desde" defaultValue={desde} max={hoy} /></label>
          <label>Hasta <input type="date" name="hasta" defaultValue={hasta} max={hoy} /></label>
          <label>Origen <select name="origen" defaultValue={origen}><option value="">Todos</option>{ORIGENES.filter((o) => ve || o.id !== 'ajuste').map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}</select></label>
          <label>Cuadrilla <select name="cuadrilla" defaultValue={cuadrilla}><option value="">Todas</option>{porCuadrilla.map(([id, nombre]) => <option key={id} value={id}>{nombre}</option>)}</select></label>
          <label>Estado <select name="estado" defaultValue={estado}><option value="">Todos</option>{Object.entries(ESTADOS_TRABAJO).map(([id, e]) => <option key={id} value={id}>{e.texto}</option>)}</select></label>
          <div><button className="boton secundario">Filtrar</button></div>
        </form>
        {error ? <p className="mensaje-error">{mensajeLectura('los trabajos de estiba', error)}</p>
          : lista.length === 0 ? <p className="nota-estimado">Ningún trabajo con esos filtros.</p> : (
            <div className="tabla-desplazable">
              <table className="tabla-tarjetas">
                <thead><tr><th>Documento</th><th>Fecha</th><th>Origen</th><th>Trabajo</th><th className="numero">Cantidad</th><th>Cuadrilla</th>{ve ? <><th className="numero">Tarifa</th><th className="numero">Importe</th></> : null}<th>Estado</th></tr></thead>
                <tbody>
                  {lista.map((t) => {
                    const e = ESTADOS_TRABAJO[t.estado] ?? { texto: t.estado, tono: 'neutral' as const };
                    const enlace = t.asignacion_id || ve ? enlaceOrigen(t) : null;
                    const nombre = t.documento ?? '—';
                    return (
                      <tr key={t.clave}>
                        <td>{enlace ? <Link href={enlace}>{nombre}</Link> : nombre}{t.cliente ? <span className="detalle-celda">{t.cliente}</span> : null}</td>
                        <td data-etiqueta="Fecha">{dia(t.fecha)}</td>
                        <td data-etiqueta="Origen">{nombreOrigen(t.origen)}</td>
                        <td data-etiqueta="Trabajo"><span>{t.concepto}{t.producto ? ` · ${t.producto}` : ''}{t.presentacion ? <span className="detalle-celda">{PRESENTACIONES[t.presentacion] ?? t.presentacion}</span> : null}{t.observaciones ? <span className="detalle-celda">{t.observaciones}</span> : null}</span></td>
                        <td data-etiqueta="Cantidad" className="numero">{t.cantidad == null ? '—' : `${cifra(Number(t.cantidad), Number(t.cantidad) % 1 ? 2 : 0)} ${t.unidad === 'saco' && Number(t.cantidad) !== 1 ? 'sacos' : t.unidad ?? ''}`}</td>
                        <td data-etiqueta="Cuadrilla"><span>{t.cuadrilla ?? (t.modalidad ? nombreModalidad(t.modalidad) : 'Sin cuadrilla')}{t.responsable ? <span className="detalle-celda">Responsable: {t.responsable}</span> : null}</span></td>
                        {ve ? <><td data-etiqueta="Tarifa" className="numero">{t.tarifa == null ? '—' : bs(Number(t.tarifa))}</td><td data-etiqueta="Importe" className="numero">{t.importe == null ? '—' : bs(Number(t.importe))}</td></> : null}
                        <td data-etiqueta="Estado"><span><span className={`etiqueta${TONO[e.tono]}`}>{e.texto}</span>{t.liquidacion && ve ? <span className="detalle-celda">Liquidación E-{t.liquidacion}</span> : null}
                          {t.labor_id && !t.correccion && (registra || regulariza) ? (
                            <details className="agregar no-imprimir">
                              <summary>Corregir</summary>
                              <FormularioAccion accion={proponerCorreccionEstiba.bind(null, t.labor_id)} boton="Proponer" cancelar clase="form-ajuste">
                                <label>Cantidad correcta <Req /><input name="cantidad" inputMode="numeric" required defaultValue={String(Number(t.cantidad ?? 0))} autoComplete="off" /></label>
                                <label>Motivo <Req /><input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. el conteo final fue otro" /></label>
                                <p className="ayuda-campo">Con 0 se anula: no hubo trabajo. La aprueba otra persona.</p>
                              </FormularioAccion>
                            </details>
                          ) : null}</span></td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
      </section>

      {(registra || regulariza) && (
        <section className="tarjeta-estiba no-imprimir" aria-labelledby="t-adicional">
          <header className="cabeza-tarjeta-estiba"><h2 id="t-adicional">Registrar un trabajo adicional</h2></header>
          {eOp || !opciones ? <p className="mensaje-error">{mensajeLectura('las cuadrillas y los trabajos de estiba', eOp)}</p>
            : opciones.trabajos.length === 0 ? <p className="nota-estimado">Todavía no hay trabajos adicionales en el catálogo. El administrador los crea, con su precio, en «Tarifas y trabajos».</p> : (
              <>
                <details className="agregar">
                  <summary>Trabajo interno (traslado, apilado, reclasificación…)</summary>
                  <FormularioAccion accion={registrarTrabajoInterno} boton="Registrar" cancelar clase="form-ajuste">
                    <div className="rejilla rejilla-3">
                      <label>Trabajo <Req /><select name="trabajo" required defaultValue=""><option value="" disabled>Elegir</option>{opciones.trabajos.map((t) => <option key={t.id} value={t.id}>{t.nombre} ({t.unidad === 'saco' ? 'por saco' : 'por servicio'})</option>)}</select></label>
                      <label>Cuadrilla <Req /><select name="cuadrilla" required defaultValue=""><option value="" disabled>Elegir</option>{opciones.cuadrillas.map((q) => <option key={q.id} value={q.id}>{q.nombre}{q.tipo === 'planta' ? ' (planta, no cobra)' : ''}</option>)}</select></label>
                      <label>Sacos <input name="cantidad" inputMode="numeric" autoComplete="off" /><span className="ayuda-campo">Solo si se cobra por saco.</span></label>
                      <label>A qué corresponde <Req /><input name="referencia" required minLength={3} maxLength={120} placeholder="Ej. lote, nave o turno" /></label>
                      <label>Fecha y hora <input name="efectiva" type="datetime-local" /><span className="ayuda-campo">Vacía: ahora.</span></label>
                      <label>Observaciones <input name="observaciones" maxLength={300} /></label>
                    </div>
                  </FormularioAccion>
                </details>
                {completas.filter(puede).map((n) => (
                  <details key={n.nota_id} className="agregar">
                    <summary>{n.codigo} · {n.cliente}: trabajo hecho en esta venta</summary>
                    <Identificar nota={n.nota_id} opciones={opciones} anterior={fechaBolivia(n.cargada_en) !== hoy} grupos={[]} />
                  </details>
                ))}
              </>
            )}
        </section>
      )}
    </>
  );
}
