import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { falloAlmacen, leerSectores } from '@/lib/almacenesServidor';
import { guardarSector } from './acciones';
import '../almacenes.css';

export const dynamic = 'force-dynamic';

/** Almacenes › Naves y sectores: los lugares donde se recibe, traslada y cuenta. Los registra quien ve el balance de planta. */
export default async function PaginaSectores() {
  const aviso = await avisoSinAcceso('/almacen/sectores');
  if (aviso) return aviso;
  const supabase = await crearClienteServidor(), [sec, { data: permisos }] = await Promise.all([leerSectores(supabase), consultarPermisos(supabase)]);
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
    </section></>);
}
