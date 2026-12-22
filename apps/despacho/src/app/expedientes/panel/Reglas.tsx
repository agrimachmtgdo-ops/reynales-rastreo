import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { nombrePais } from '@/lib/paises';
import { AREA, MODALIDAD, tipoDocumento } from '@/lib/gd/textos';
import { guardarRegla } from '../acciones';
import Dialogo from '../Dialogo';
import CamposRegla, { type Opcion, type Regla } from './CamposRegla';
import Simulador from './Simulador';

type DelErp = { documento: string; alcance: string; pais: string | null; cliente_id: string | null; requerido: boolean };

/** Qué documentos pide cada operación: las reglas propias, las que ya tiene el ERP y qué resultaría de juntarlas. */
export default async function Reglas({ edita }: { edita: boolean }) {
  const s = await crearClienteServidor();
  const [{ data: reglas }, { data: erp }, { data: clientes }, { data: productos }] = await Promise.all([
    s.from('gd_requisitos').select('id, mercado, pais, cliente_id, producto_id, modalidad, tipo, area, obligatorio, exime, motivo, orden').is('expediente_id', null).eq('activo', true).order('mercado', { ascending: false }).order('orden').order('pais', { nullsFirst: true }),
    s.from('requisitos_documentos').select('documento, alcance, pais, cliente_id, requerido').eq('activo', true).order('alcance'),
    s.from('clientes').select('id, razon_social').order('razon_social').limit(1000), s.rpc('gd_productos'),
  ]);
  const cs: Opcion[] = (clientes ?? []).map((x) => ({ id: x.id, nombre: x.razon_social })); const ps = (productos ?? []) as Opcion[];
  const de = (xs: Opcion[], id: string | null) => xs.find((x) => x.id === id)?.nombre ?? 'ya no está en el catálogo';
  const condicion = (r: Regla) => [r.pais && `a ${nombrePais(r.pais)}`, r.cliente_id && `cliente ${de(cs, r.cliente_id)}`, r.producto_id && `producto ${de(ps, r.producto_id)}`, r.modalidad && MODALIDAD[r.modalidad]!.toLowerCase()].filter(Boolean).join(', ');
  const alcance = (r: DelErp) => (r.alcance === 'todos' ? 'Todas las operaciones' : r.alcance === 'internacional' ? 'Toda exportación' : r.alcance === 'pais' ? `Destino ${nombrePais(r.pais)}` : `Cliente ${de(cs, r.cliente_id)}`);
  return (
    <details className="gd-plegable"><summary>Documentos que pide cada operación</summary>
      <div>
        <p className="ayuda">Un documento es obligatorio si lo pide cualquiera de las reglas que le tocan. Una regla más específica no quita uno general: para eso está «Eximir», con su motivo. Los cambios valen para los expedientes nuevos.{edita ? '' : ' Los decide la Gerencia.'}</p>
        <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla"><thead><tr><th>Operación</th><th>Documento</th><th>Le toca a</th><th>Se pide</th><th /></tr></thead>
          <tbody>{((reglas ?? []) as Regla[]).map((r) => (
            <tr key={r.id}><td>{r.mercado === 'nacional' ? 'Nacional' : 'Exportación'}{condicion(r) ? <span className="erp-secundario">{condicion(r)}</span> : null}</td><td>{tipoDocumento(r.tipo)}</td><td>{AREA[r.area]}</td>
              <td>{r.exime ? 'Eximido' : r.obligatorio ? 'Obligatorio' : 'Si corresponde'}{r.motivo ? <span className="erp-secundario">{r.motivo}</span> : null}</td>
              <td>{edita ? <Dialogo boton="Cambiar" titulo={tipoDocumento(r.tipo)}><FormularioAccion accion={guardarRegla} boton="Guardar"><CamposRegla r={r} clientes={cs} productos={ps} condicion={condicion(r)} /></FormularioAccion></Dialogo> : null}</td></tr>))}</tbody></table></div>
        {edita ? <Dialogo boton="Agregar una regla" titulo="Agregar una regla"><FormularioAccion accion={guardarRegla} boton="Guardar"><CamposRegla clientes={cs} productos={ps} /></FormularioAccion></Dialogo> : null}
        <h3>Reglas que ya tiene el ERP</h3>
        <p className="ayuda">Se suman a las de arriba. Se cambian en <Link href="/catalogos">Catálogos</Link>, no aquí.</p>
        <ul className="gd-lista">{((erp ?? []) as DelErp[]).map((r, i) => <li key={i}><span className="gd-texto">{tipoDocumento(r.documento === 'factura' ? 'factura_sin' : r.documento)}<br /><small>{alcance(r)}</small></span><small>{r.requerido ? 'Obligatorio' : '«No lo requiere»: se muestra y no lo quita'}</small></li>)}</ul>
        <h3>Revisar una operación</h3>
        <Simulador clientes={cs} productos={ps} />
      </div></details>);
}
