import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { corteCampo } from '@/lib/inventarioCorte';
import { METODO_ALMACEN } from '@/lib/kardexLotes';
import { NOMBRE_OPERACION, envases, esTardia, kg, textoDiferencia, type PendientesAlmacen, type RespuestaExistencias } from '@/lib/almacenes';
import { falloAlmacen, leerFirmas, leerSectores } from '@/lib/almacenesServidor';
import { anularOperacion, guardarSector } from './acciones';
import { ConfirmarOrigen, Recibir, Transferir } from './Operacion';
import '../almacenes.css';

export const dynamic = 'force-dynamic';
const RUTA = '/almacen/movimientos';
const OPS = [{ id: 'ingreso', nombre: 'Ingreso' }, { id: 'transferencia', nombre: 'Transferencia' }, { id: 'embodegamiento', nombre: 'Embodegamiento' }] as const;
type Nombre = { nombre: string | null } | null;
type Lugar = { nave: string; sector: string } | null;
interface Reciente {
  id: string; tipo: string; documento: string; modalidad: string; metodo: string; estado: string; esperado_unidades: number | null; esperado_kg: number; recibido_unidades: number | null; recibido_kg: number; ocurrido_en: string; registrado_en: string;
  observacion: string | null; motivo_anulacion: string | null; destino_tipo: string; posicion: string | null; entregado_por: string | null; recibido_por: string | null; producto: Nombre; lote: { codigo: string; presentacion: string } | null; origen: Lugar; sector: Lugar; silo: { codigo: string } | null;
}
const SELECT = `id, tipo, documento, modalidad, metodo, estado, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, ocurrido_en, registrado_en, observacion, motivo_anulacion, destino_tipo, posicion, entregado_por, recibido_por,
  producto:productos(nombre), lote:lotes_producidos(codigo, presentacion), origen:alm_sectores!alm_operaciones_origen_sector_id_fkey(nave, sector), sector:alm_sectores!alm_operaciones_sector_id_fkey(nave, sector), silo:silos(codigo)`;
const lugar = (l: Lugar) => (l ? `${l.nave} · ${l.sector}` : null);

/** Almacenes › Movimientos: una sola pantalla para ingresar, trasladar y embodegar. */
export default async function PaginaMovimientosAlmacen({ searchParams }: { searchParams: Promise<{ op?: string; doc?: string; ok?: string }> }) {
  const aviso = (await avisoSinAcceso(RUTA)) ?? (await avisoConteoAbierto('Movimientos'));
  if (aviso) return aviso;
  const p = await searchParams, supabase = await crearClienteServidor();
  const [{ data, error }, sec, { data: permisos }, { data: sesion }, rec, firmas] = await Promise.all([supabase.rpc('alm_pendientes'), leerSectores(supabase), consultarPermisos(supabase), supabase.auth.getClaims(),
    supabase.from('alm_operaciones').select(SELECT).order('registrado_en', { ascending: false }).limit(20), leerFirmas(supabase)]);
  const v = data as PendientesAlmacen | null, yo = sesion?.claims.sub ?? '', activos = sec.sectores.filter((s) => s.activo), ahora = corteCampo(new Date());
  const cuantos = (op: string) => v?.documentos.filter((d) => d.clase === op).length ?? 0;
  const op = OPS.find((o) => o.id === p.op)?.id ?? (cuantos('embodegamiento') || !cuantos('ingreso') ? 'embodegamiento' : 'ingreso');
  const docs = v?.documentos.filter((d) => d.clase === op) ?? [], doc = docs.find((d) => `${d.documento_tipo}:${d.documento_id}` === p.doc) ?? (docs.length === 1 ? docs[0] : undefined);
  const registra = permisos.registraLotes, volver = `${RUTA}?op=${op}`;
  const ex = v && (op === 'transferencia' || v.origenes.length > 0) ? await supabase.rpc('alm_existencias', { p_corte: null }) : null;
  const lotes = (ex?.data as RespuestaExistencias | null)?.lotes ?? [], recientes = (rec.data ?? []) as unknown as Reciente[];

  return (<><AvisoLectura />
    <section className="tarjeta pagina-lotes">
      <div className="almacen-cabecera"><div><h1>Movimientos</h1><p>Elija la operación y el documento pendiente. Solo se piden los datos que faltan.</p></div></div>
      {p.ok && <div role="status" className="mensaje-ok">{p.ok.slice(0, 200)}</div>}
      {error && <div className="mensaje-error" role="alert">{falloAlmacen('pudieron leer los pendientes', error)}</div>}
      {sec.error && <div className="mensaje-error" role="alert">{falloAlmacen('pudieron leer los sectores', sec.error)}</div>}
      {v && (<>
        <nav className="pestanas no-imprimir" aria-label="Operación">{OPS.map((o) => <Link key={o.id} href={`${RUTA}?op=${o.id}`} className={op === o.id ? 'activa' : undefined} aria-current={op === o.id ? 'page' : undefined}>{o.nombre}{cuantos(o.id) ? ` (${cuantos(o.id)})` : ''}</Link>)}</nav>
        {activos.length === 0 ? (
          <p role="status">{permisos.veBalance ? 'Todavía no hay sectores. Registre al menos uno abajo, en «Naves y sectores». Desde ese momento, los envasados nuevos esperarán aquí su recepción.' : 'Todavía no hay naves y sectores registrados. Pida a Producción o Gerencia que los registre.'}</p>
        ) : !registra ? <p role="status">Su perfil consulta los movimientos. Los registran Almacén, Producción y Logística.</p>
          : op === 'transferencia' ? (ex?.error ? <div className="mensaje-error" role="alert">{falloAlmacen('pudieron leer las existencias', ex.error)}</div> : <Transferir lotes={lotes} sectores={activos} ahora={ahora} volver={volver} />)
            : (<>
              {docs.length === 0 && <p role="status">{op === 'embodegamiento' ? 'No hay envasados por recibir.' : 'No hay devoluciones ni inventarios iniciales por ubicar.'}</p>}
              {(docs.length > 1 || (docs.length === 1 && !doc)) && <ul className="alm-docs">{docs.map((d) => { const id = `${d.documento_tipo}:${d.documento_id}`; return (
                <li key={id}><Link href={`${volver}&doc=${id}`} scroll={false} aria-current={doc === d ? 'true' : undefined}><span>{d.documento}<small>{d.producto} · {d.lotes.map((l) => l.codigo).join(', ')}{d.entrego ? ` · ${d.entrego}` : ''}</small></span><strong>{d.presentacion === 'granel' ? kg(d.kg) : envases(d.presentacion, d.unidades)}</strong></Link></li>); })}</ul>}
              {doc && <Recibir key={doc.documento_id} d={doc} sectores={activos} destinos={v.destinos} yo={yo} jefe={permisos.operaPlanta} ahora={ahora} volver={volver} />}
            </>)}
        {op === 'ingreso' && v.basculas.length > 0 && (<section className="alm-seccion"><h2>Ingresos por báscula</h2><p className="kx-gris">Quedan ubicados en el silo al cerrar la recepción. No se registran otra vez aquí.</p>
          <ul className="alm-docs">{v.basculas.map((b) => <li key={b.id}><Link href={`/produccion/recepciones/${b.id}`}><span>{b.ticket ? `Boleta ${b.ticket}` : 'Recepción'} · {b.producto}<small>{fechaHoraBo(b.salida_en ?? b.fecha)} · lote {b.lote}{b.silo ? ` · silo ${b.silo}` : ''}</small></span><strong>{b.neto_kg == null ? 'Sin peso' : kg(b.neto_kg)}</strong></Link></li>)}</ul></section>)}
        {v.origenes.length > 0 && (<section className="alm-seccion"><h2>Salidas sin sector de origen ({v.origenes.length})</h2><p className="kx-gris">El lote estaba en varios lugares. La carga ya se descontó del libro; falta decir de dónde salió.</p>
          <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada"><thead><tr><th>Salida</th><th>Lote</th><th className="num">Cantidad</th><th>Origen</th></tr></thead><tbody>{v.origenes.map((o) => <tr key={o.movimiento_id}>
            <td data-etiqueta="Salida">{o.documento}</td><td data-etiqueta="Lote">{o.codigo}<div className="detalle">{o.producto}</div></td><td data-etiqueta="Cantidad" className="num">{o.unidades == null ? kg(o.kg) : <>{envases(o.presentacion, o.unidades)}<div className="detalle">{kg(o.kg)}</div></>}</td>
            <td data-etiqueta="Origen" className="alm-fila-form">{registra ? <ConfirmarOrigen o={o} volver={volver} lugares={(lotes.find((l) => l.lote_id === o.lote_id)?.lugares ?? []).map((x) => ({ sector_id: x.sector_id, lugar: `${x.nave} · ${x.sector}`, kg: x.kg }))} /> : 'Por confirmar'}</td></tr>)}</tbody></table></div></section>)}
        <section className="alm-seccion"><h2>Últimas operaciones</h2>
          {rec.error ? <div className="mensaje-error" role="alert">{falloAlmacen('pudieron leer las operaciones', rec.error)}</div> : recientes.length === 0 ? <p className="kx-gris">Todavía no hay operaciones.</p> : (
            <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada"><thead><tr><th>Ocurrió</th><th>Operación</th><th>Origen y destino</th><th className="num">Cantidad</th><th>Responsables</th><th>Estado</th></tr></thead>
              <tbody>{recientes.map((o) => { const pres = o.lote?.presentacion ?? 'saco_50', dif = textoDiferencia(pres, (o.recibido_unidades ?? 0) - (o.esperado_unidades ?? 0), Number(o.recibido_kg) - Number(o.esperado_kg)); return (<tr key={o.id}>
                <td data-etiqueta="Ocurrió">{fechaHoraBo(o.ocurrido_en)}{esTardia(o.ocurrido_en, o.registrado_en) && o.tipo !== 'origen' && <div className="detalle">Registrado {fechaHoraBo(o.registrado_en)}<span className="kx-marca">Tardío</span></div>}</td>
                <td data-etiqueta="Operación">{NOMBRE_OPERACION[o.tipo]}<div className="detalle">{o.producto?.nombre}{o.lote ? ` · ${o.lote.codigo}` : ''}</div></td>
                <td data-etiqueta="Origen y destino">{o.tipo === 'transferencia' ? lugar(o.origen) ?? 'Ubicación por confirmar' : o.tipo === 'origen' ? lugar(o.origen) ?? 'Sin ubicar' : o.documento}<div className="detalle">a {lugar(o.sector) ?? (o.silo ? `Silo ${o.silo.codigo}` : o.destino_tipo === 'directa' ? 'carga directa' : o.documento)}{o.posicion ? `, ${o.posicion}` : ''}</div></td>
                <td data-etiqueta="Cantidad" className="num">{o.recibido_unidades != null && <div>{o.lote ? envases(pres, o.recibido_unidades) : `${o.recibido_unidades} envases`}</div>}<div>{kg(o.recibido_kg)}</div><div className="detalle">{METODO_ALMACEN[o.metodo]}</div></td>
                <td data-etiqueta="Responsables">{o.modalidad === 'dos' && <div>Entregó {firmas[o.entregado_por ?? ''] ?? 'sin dato'}</div>}<div>Confirmó {firmas[o.recibido_por ?? ''] ?? 'sin dato'}</div></td>
                <td data-etiqueta="Estado" className="alm-fila-form">{o.estado === 'anulada' ? <>Anulada<div className="detalle">{o.motivo_anulacion}</div></> : <>{o.estado === 'con_diferencia' ? <span className="texto-ambar">Con diferencia{dif ? `: ${dif}` : ''}</span> : 'Confirmada'}{o.observacion && <div className="detalle">{o.observacion}</div>}
                  {registra && o.destino_tipo !== 'silo' && (o.recibido_por === yo || permisos.veBalance) && <FormularioAccion accion={anularOperacion.bind(null, o.id)} boton="Anular" claseBoton="boton secundario boton-chico" confirmar={{ titulo: `¿Anular ${NOMBRE_OPERACION[o.tipo]?.toLowerCase()}?`, texto: `${o.documento}. El registro se conserva como anulado y el producto vuelve a su lugar anterior.`, accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo', maximo: 250 } }}><></></FormularioAccion>}</>}</td></tr>); })}</tbody></table></div>)}
        </section>
        {permisos.veBalance && (<section className="alm-seccion"><h2>Naves y sectores</h2>
          <div className="alm-fila-form"><FormularioAccion accion={guardarSector.bind(null, null, true)} boton="Agregar sector"><label>Nave<input name="nave" required maxLength={40} list="alm-naves" autoComplete="off" /></label><label>Sector<input name="sector" required maxLength={40} autoComplete="off" /></label></FormularioAccion>
            <datalist id="alm-naves">{[...new Set(['Nave 1', 'Nave 2', 'Nave 3', ...sec.sectores.map((s) => s.nave)])].map((n) => <option key={n} value={n} />)}</datalist></div>
          {sec.sectores.length > 0 && <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada"><thead><tr><th>Nave</th><th>Sector</th><th>Estado</th><th><span className="solo-lector">Cambiar</span></th></tr></thead><tbody>{sec.sectores.map((s) => <tr key={s.id}><td data-etiqueta="Nave">{s.nave}</td><td data-etiqueta="Sector">{s.sector}</td><td data-etiqueta="Estado">{s.activo ? 'Activo' : 'Inactivo'}</td>
            <td className="alm-fila-form"><FormularioAccion accion={guardarSector.bind(null, s.id, !s.activo)} boton={s.activo ? 'Desactivar' : 'Activar'} claseBoton="boton secundario boton-chico"><input type="hidden" name="nave" value={s.nave} /><input type="hidden" name="sector" value={s.sector} /></FormularioAccion></td></tr>)}</tbody></table></div>}
        </section>)}
      </>)}
    </section></>);
}
