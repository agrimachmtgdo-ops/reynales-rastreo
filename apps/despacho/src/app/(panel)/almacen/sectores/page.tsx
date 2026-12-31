import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { falloAlmacen, leerSectores } from '@/lib/almacenesServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { kg } from '@/lib/almacenes';
import { METODO_CONTADO, type PanelCriterios } from '@/lib/inventarioV22';
import { autorizarCriterio, guardarSector, retirarCriterio } from './acciones';
import '../almacenes.css';

export const dynamic = 'force-dynamic';

/** Almacenes › Naves y sectores: los lugares donde se recibe, traslada y cuenta. Los registra quien ve el balance de planta. */
export default async function PaginaSectores() {
  const aviso = await avisoSinAcceso('/almacen/sectores');
  if (aviso) return aviso;
  const supabase = await crearClienteServidor(), [sec, { data: permisos }] = await Promise.all([leerSectores(supabase), consultarPermisos(supabase)]);
  const cri = permisos.veBalance ? await supabase.rpc('alm_criterios_ver') : null;
  return (<><AvisoLectura />
    <section className="tarjeta pagina-lotes">
      <div className="almacen-cabecera"><div><h1>Naves y sectores</h1><p>Desde que existe el primer sector, los envasados nuevos esperan su recepción en Operaciones internas.</p></div></div>
      {sec.error && <div className="mensaje-error" role="alert">{falloAlmacen('pudieron leer los sectores', sec.error)}</div>}
      {!permisos.veBalance ? <p role="status">Los sectores los registra Producción o Gerencia.</p> : (<>
        <div className="alm-fila-form"><FormularioAccion accion={guardarSector.bind(null, null, true)} boton="Agregar sector"><label>Nave<input name="nave" required maxLength={40} list="alm-naves" autoComplete="off" /></label><label>Sector<input name="sector" required maxLength={40} autoComplete="off" /></label></FormularioAccion>
            <datalist id="alm-naves">{[...new Set(['Nave 1', 'Nave 2', 'Nave 3', ...sec.sectores.map((s) => s.nave)])].map((n) => <option key={n} value={n} />)}</datalist></div>
          {sec.sectores.length > 0 && <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada"><thead><tr><th>Nave</th><th>Sector</th><th>Estado</th><th><span className="solo-lector">Cambiar</span></th></tr></thead><tbody>{sec.sectores.map((s) => <tr key={s.id}><td data-etiqueta="Nave">{s.nave}</td><td data-etiqueta="Sector">{s.sector}</td><td data-etiqueta="Estado">{s.activo ? 'Activo' : 'Inactivo'}</td>
            <td className="alm-fila-form"><FormularioAccion accion={guardarSector.bind(null, s.id, !s.activo)} boton={s.activo ? 'Desactivar' : 'Activar'} claseBoton="boton secundario boton-chico"><input type="hidden" name="nave" value={s.nave} /><input type="hidden" name="sector" value={s.sector} /></FormularioAccion></td></tr>)}</tbody></table></div>}
      </>)}
    </section>
    {cri && <Criterios d={cri.data as PanelCriterios | null} error={cri.error ? falloAlmacen('pudieron leer los criterios de reconteo', cri.error) : null} />}</>);
}

/** Desde qué diferencia recuenta otra persona. Sin criterio autorizado, se recuenta toda diferencia. */
function Criterios({ d, error }: { d: PanelCriterios | null; error: string | null }) {
  const limite = (c: PanelCriterios['criterios'][number]) => [c.pct != null ? `${Number(c.pct).toLocaleString('es-BO')} %` : '', c.kg != null ? kg(Number(c.kg)) : ''].filter(Boolean).join(' o ');
  return (<section className="tarjeta pagina-lotes" aria-labelledby="alm-criterios">
    <div className="almacen-cabecera"><div><h2 id="alm-criterios">Criterios de reconteo</h2><p>Desde qué diferencia el inventario físico exige que recuente otra persona. Se recuenta al superar el porcentaje o los kilos, lo que ocurra primero. No autoriza mermas ni ajustes.</p></div></div>
    {error && <div className="mensaje-error" role="alert">{error}</div>}
    {d && (<>
      {d.criterios.every((c) => c.retirado_en) && <p role="status">No hay criterios autorizados: toda diferencia se recuenta.</p>}
      {d.autoriza ? <div className="alm-fila-form"><FormularioAccion accion={autorizarCriterio} boton="Autorizar criterio">
        <label>Producto<select name="producto_id" defaultValue=""><option value="">Todos</option>{d.productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
        <label>Método<select name="metodo" defaultValue=""><option value="">Todos</option>{['nominal', 'individual', 'balanza'].map((m) => <option key={m} value={m}>{METODO_CONTADO[m]}</option>)}</select></label>
        <label>Porcentaje (%)<input name="pct" inputMode="decimal" autoComplete="off" /></label><label>Cantidad (kg)<input name="kg" inputMode="decimal" autoComplete="off" /></label>
        <label>Documento de autorización<input name="referencia" required minLength={3} maxLength={80} autoComplete="off" /></label></FormularioAccion></div> : <p>Los autoriza Gerencia o el administrador.</p>}
      {d.criterios.length > 0 && <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada"><thead><tr><th>Producto</th><th>Método</th><th>Recontar si supera</th><th>Autorización</th><th>Estado</th></tr></thead><tbody>{d.criterios.map((c) => <tr key={c.id}><td data-etiqueta="Producto">{c.producto ?? 'Todos'}</td><td data-etiqueta="Método">{c.metodo ? METODO_CONTADO[c.metodo] : 'Todos'}</td><td data-etiqueta="Recontar si supera">{limite(c)}</td>
        <td data-etiqueta="Autorización">{c.referencia} · {c.autorizo} · {fechaHoraBo(c.autorizado_en)}</td><td data-etiqueta="Estado" className="alm-fila-form">{c.retirado_en ? `Retirado el ${fechaHoraBo(c.retirado_en)}` : d.autoriza ? <FormularioAccion accion={retirarCriterio.bind(null, c.id)} boton="Retirar" claseBoton="boton secundario boton-chico"><span>Vigente</span></FormularioAccion> : 'Vigente'}</td></tr>)}</tbody></table></div>}
      <small>El criterio más específico manda: producto y método, producto, método y general. Rige para las jornadas que se abran después. La medición volumétrica y la estimación visual siempre se recuentan.</small>
    </>)}
  </section>);
}
