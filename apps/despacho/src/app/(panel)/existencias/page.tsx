import { Fragment } from 'react';
import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { nombrePresentacion } from '@/lib/lotes';
import { agrupar, CAMPOS, cantidad, contiene, enUnidades, kgTexto, nombreUnidad, type Existencia, type Politica, type Retencion } from '@/lib/existencias';
import SelectorCalidad from '@/componentes/SelectorCalidad';
import { textoPropio, type Activacion } from '@/lib/calidadSalidas';
import { candidatosCalidad, lotesPropios } from '@/lib/calidadSalidasServidor';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado } from '../erp/Pestanas';
import { Chip, Menu } from '../erp/Controles';
import Confirmar from '../erp/Confirmar';
import { decidirRetencion, guardarControl, liberarParte, retenerParte } from './acciones';

export const dynamic = 'force-dynamic';
const TITULO = 'Existencias por estado';

/** Calidad y Almacenes › Existencias: cada kilo de producto terminado en un solo estado. */
export default async function PaginaExistencias({ searchParams }: { searchParams: Promise<{ q?: string; ok?: string; error?: string }> }) {
  const sinAcceso = await avisoSinAcceso('/existencias');
  if (sinAcceso) return sinAcceso;
  const enConteo = await avisoConteoAbierto(TITULO);
  if (enConteo) return enConteo;
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data, error }, ret, { data: permisos }, pol, act] = await Promise.all([supabase.rpc('exi_existencias'), supabase.rpc('exi_retenciones_lista'), consultarPermisos(supabase), supabase.rpc('exi_politica_ver'), supabase.rpc('calidad_activacion')]);
  if (error) return <><AvisoLectura /><AvisoSaldoProvisional /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const filas = ((data ?? []) as Existencia[]).filter((f) => contiene(q.q, f.codigo, f.producto, f.nave));
  const grupos = agrupar(filas);
  const retenciones = ((ret.data ?? []) as Retencion[]).filter((r) => contiene(q.q, r.lote, r.producto, r.nota));
  const volver = q.q ? `/existencias?q=${encodeURIComponent(q.q)}` : '/existencias';
  const decide = permisos.registraLotes;
  const politica = pol.data as Politica | null;
  const obligatoria = politica?.calidad_obligatoria === true;
  // Solo administrador y Gerencia; sin la migración 20280820000100 no viene y todo queda como antes.
  const activacion = act.error ? null : act.data as Activacion | null;
  // Quien trabajó en un lote no lo libera, ni una parte: se dice antes de pulsar.
  const parcial = (i: string | null) => i === 'Retenido' || i === 'En análisis';
  const [propios, candidatos] = await Promise.all([
    decide ? lotesPropios(supabase, [...new Set([...retenciones.filter((r) => r.puede && !r.por_aprobar).map((r) => r.lote_id), ...filas.filter((f) => parcial(f.impedimento)).map((f) => f.lote_id)])]) : new Map<string, never>(),
    activacion && !activacion.puede_encender ? candidatosCalidad(supabase) : null,
  ]);
  return (
    <>
      <AvisoLectura /><AvisoSaldoProvisional />
      <Encabezado titulo={TITULO} ayuda="Producto terminado en planta: retenido, reservado, disponible o en carga.">
        <Link className="boton secundario erp-boton-link" href="/existencias/compromisos">Compromisos por fecha</Link>
        <Link className="boton secundario erp-boton-link" href="/lotes">Lotes</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Cada kilo está en un solo estado. Físico es la suma de los otros cuatro.</p>
        <p>Retenido: falta que Calidad lo libere, está vencido o lo devolvió un cliente. Reservado: liberado y apartado para una venta. En carga: ya subió al camión y todavía no salió.</p>
        <p>Al cargar, la reserva de esa venta se convierte en salida. Si la carga se quita, vuelve a su reserva.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      {politica && (
        <div className="erp-aviso exi-proteccion" role="status">
          <span>{obligatoria ? 'Lo que Calidad no liberó no se carga ni sale de planta.' : 'Lo que Calidad no liberó todavía se puede cargar: el sistema solo deja un aviso.'}</span>
          {politica.puede && !obligatoria && activacion && !activacion.puede_encender ? <span>Para encender el control faltan el titular o el suplente de Calidad.</span> : politica.puede ? (
            <form action={guardarControl}><input type="hidden" name="control" value="calidad" /><input type="hidden" name="valor" value={obligatoria ? 'no' : 'si'} /><input type="hidden" name="volver" value="/existencias" />
              <Confirmar texto={obligatoria ? 'Quitar el bloqueo' : 'Bloquear lo no liberado'} titulo={obligatoria ? 'Quitar el bloqueo de Calidad' : 'Bloquear lo no liberado por Calidad'} confirmar={obligatoria ? 'Quitar' : 'Bloquear'}
                detalle={obligatoria ? 'Se podrá cargar producto sin liberar y quedará un aviso.' : 'Los lotes retenidos, en análisis, en producción o vencidos no se cargarán. Si un lote se retiene con el camión cargado, Portería no podrá marcar su salida. Ninguna autorización comercial, financiera o documental lo salta.'} /></form>) : null}
        </div>
      )}
      {activacion && (
        <section className="erp-tarjeta">
          <div className="erp-tarjeta-cabeza"><h2>{obligatoria ? 'Calidad obligatoria: cómo está hoy' : 'Calidad obligatoria: antes de encender'}</h2>
            <span className="erp-acciones-fila"><Link href="/existencias/excepciones">Excepciones</Link>{permisos.esAdmin ? <Link href="/produccion/controles#calidad">Titular y suplente</Link> : null}</span></div>
          <ul className="exi-revisiones">{activacion.revisiones.map((r) => (
            <li key={r.texto}><Chip tono={r.ok ? 'ok' : r.exige ? 'error' : 'espera'}>{r.ok ? 'Listo' : r.exige ? 'Falta' : 'Revisar'}</Chip> <span>{r.texto}</span></li>))}</ul>
          {candidatos && (
            <details className="agregar"><summary>Revisar a una persona antes de designarla</summary>
              <SelectorCalidad etiqueta="Persona" personas={candidatos.filter((c) => !c.cargo)} candidatos={candidatos} />
              <p className="ayuda">Solo informa: no designa ni cambia permisos. El titular y el suplente deben ser dos personas distintas.</p></details>
          )}
          {activacion.detenidos.length > 0 && (
            <details className="agregar"><summary>{obligatoria ? 'Camiones detenidos' : 'Camiones que quedarían detenidos'} ({activacion.detenidos.length})</summary>
              <ul className="erp-lista-simple">{activacion.detenidos.map((d) => (
                <li key={d.asignacion_id}><Link href={`/almacen/${d.asignacion_id}`}>{d.placa ?? 'Sin placa'} · {d.mision}</Link><span className="ayuda">{d.cerrada ? 'Carga cerrada' : 'En carga'} · {d.lotes.join(' · ')}</span></li>))}</ul></details>
          )}
        </section>
      )}
      <form className="erp-filtros-cartera" action="/existencias" role="search">
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Producto, lote o nave" aria-label="Producto, lote o nave" />
        <button className="boton secundario boton-chico">Buscar</button>
      </form>
      {retenciones.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Partes retenidas por decidir</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Lote</th><th>Motivo</th><th className="num">Retenido</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>{retenciones.map((r) => (
              <tr key={r.id}>
                <td><Link href={`/lotes/${r.lote_id}`}>{r.lote}</Link><span className="erp-secundario">{r.producto}</span></td>
                <td>{r.origen === 'devolucion' ? <Chip tono="espera">Devolución</Chip> : null} {r.motivo}<span className="erp-secundario">{fechaHoraBo(r.registrado_en)}{r.registro ? ` · ${r.registro}` : ''}</span>
                  {r.puede && !r.por_aprobar && propios.has(r.lote_id) ? <span className="exi-propio">{textoPropio(propios.get(r.lote_id)!)}</span> : null}</td>
                <td className="num"><strong>{cantidad(r.presentacion, r.pendiente_kg)}</strong><span className="erp-secundario">{kgTexto(r.pendiente_kg)}</span></td>
                <td>{r.por_aprobar ? <Link href="/lotes/ajustes">Baja por aprobar</Link> : r.puede ? (
                  <div className="erp-acciones-fila">
                    {(propios.has(r.lote_id) ? ['baja'] as const : ['liberar', 'baja'] as const).map((d) => (
                      <form key={d} action={decidirRetencion}><input type="hidden" name="id" value={r.id} /><input type="hidden" name="decision" value={d} /><input type="hidden" name="volver" value={volver} />
                        <Confirmar texto={d === 'liberar' ? 'Liberar' : 'Dar de baja'} peligro={d === 'baja'} motivo titulo={`${d === 'liberar' ? 'Liberar' : 'Dar de baja'} del lote ${r.lote}`} confirmar={d === 'liberar' ? 'Liberar' : 'Dar de baja'}
                          detalle={d === 'liberar' ? 'Vuelve a disponible para la venta.' : 'Sale del saldo del lote como merma.'}>
                          <label className="erp-campo">Cantidad ({nombreUnidad(r.presentacion)})<input name="cantidad" inputMode="decimal" required defaultValue={enUnidades(r.presentacion, r.pendiente_kg)} /></label></Confirmar></form>
                    ))}
                  </div>) : null}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </section>
      )}
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {grupos.length === 0 ? <p className="erp-vacio">{q.q ? 'No hay lotes con esa búsqueda.' : 'No hay producto terminado en planta.'}</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Producto y lote</th><th className="num">Físico</th><th className="num">Retenido</th><th className="num">Reservado</th><th className="num">Disponible</th><th className="num">En carga</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>{grupos.map((g) => (
              <Fragment key={g.clave}>
                <tr className="exi-grupo"><td><strong>{g.producto}</strong><span className="erp-secundario">{nombrePresentacion(g.presentacion)}</span></td>
                  {CAMPOS.map((c) => <td key={c} className="num"><strong>{cantidad(g.presentacion, g.total[c])}</strong>{g.presentacion === 'granel' ? null : <span className="erp-secundario">{kgTexto(g.total[c])}</span>}</td>)}<td /></tr>
                {g.lotes.map((l) => (
                  <tr key={l.lote_id}>
                    <td className="exi-lote"><Link href={`/lotes/${l.lote_id}`}>{l.codigo}</Link>{l.impedimento ? <> <Chip tono={l.impedimento === 'Vencido' ? 'error' : 'espera'}>{l.impedimento}</Chip></> : null}{l.sin_respaldo_kg > 0 ? <> <Chip tono="error">Faltan {cantidad(l.presentacion, l.sin_respaldo_kg)} para sus reservas</Chip></> : null}
                      <span className="erp-secundario">{l.vence ? `Vence ${fechaBo(l.vence)}` : 'Sin vencimiento'}{l.nave ? ` · ${l.nave}` : ''}</span></td>
                    {CAMPOS.map((c) => <td key={c} className="num">{Number(l[c]) ? cantidad(l.presentacion, l[c]) : '—'}</td>)}
                    <td><div className="erp-acciones-fila"><Menu>
                      <Link href={`/produccion/trazabilidad?lote=${l.lote_id}`}>Trazabilidad</Link>
                      {decide && !l.impedimento && l.fisico_kg - l.en_carga_kg > l.retenido_kg ? (
                        <form action={retenerParte}><input type="hidden" name="id" value={l.lote_id} /><input type="hidden" name="volver" value={volver} />
                          <Confirmar texto="Retener una parte" motivo titulo={`Retener una parte de ${l.codigo}`} confirmar="Retener" detalle="Deja de ofrecerse hasta que Calidad decida.">
                            <label className="erp-campo">Cantidad ({nombreUnidad(l.presentacion)})<input name="cantidad" inputMode="decimal" required /></label></Confirmar></form>) : null}
                      {decide && parcial(l.impedimento) && propios.has(l.lote_id) ? <span className="exi-propio">{textoPropio(propios.get(l.lote_id)!)}</span> : decide && parcial(l.impedimento) ? (
                        <form action={liberarParte}><input type="hidden" name="id" value={l.lote_id} /><input type="hidden" name="volver" value={volver} />
                          <Confirmar texto="Liberar una parte" motivo titulo={`Liberar una parte de ${l.codigo}`} confirmar="Liberar la parte" detalle="Pide los mismos análisis que liberar el lote completo. El resto sigue retenido.">
                            <label className="erp-campo">Cantidad que se libera ({nombreUnidad(l.presentacion)})<input name="cantidad" inputMode="decimal" required /></label>
                            {l.presentacion === 'granel' ? null : <label className="erp-campo">Nave<input name="nave" required maxLength={40} defaultValue={l.nave ?? ''} /></label>}</Confirmar></form>) : null}
                    </Menu></div></td>
                  </tr>
                ))}
              </Fragment>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
