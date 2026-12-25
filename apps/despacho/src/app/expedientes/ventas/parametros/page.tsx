import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { CLASE, type Clase } from '@/lib/gd/catalogo/productos';
import { ESTADO_PARAMETRO, PARAMETRO } from '@/lib/gd/textos';
import { Chip } from '../../../(panel)/erp/Controles';
import { Encabezado } from '../../../(panel)/erp/Pestanas';
import { decidirParametro, proponerParametro } from '../../acciones';
import Dialogo from '../../Dialogo';
import { quienSoy } from '../../datos';
import CamposParametro from './CamposParametro';

export const dynamic = 'force-dynamic';
interface P { id: string; tipo: string; texto: string | null; producto_id: string | null; clase: Clase | null; mercado: string | null; moneda: string | null; valor: number | null; minimo: number | null; maximo: number | null; desde: string; hasta: string | null; respaldo: string; estado: string; motivo: string | null }
const n = (x: number | null) => (x === null ? '' : Number(x).toLocaleString('es-BO', { maximumFractionDigits: 6 }));

/** Lo que Gerencia autoriza para convertir unidades, clasificar y avisar. Lo que no está aquí no se supone. */
export default async function PaginaParametros() {
  const yo = await quienSoy(); if (!yo.ve_todo) redirect('/expedientes');
  const s = await crearClienteServidor(); const [{ data, error }, { data: ps }] = await Promise.all([s.from('gd_parametros').select('id, tipo, texto, producto_id, clase, mercado, moneda, valor, minimo, maximo, desde, hasta, respaldo, estado, motivo').order('propuesto_en', { ascending: false }).limit(500), s.rpc('gd_productos')]);
  const productos = (ps ?? []) as { id: string; nombre: string }[]; const xs = (data ?? []) as P[]; const producto = (id: string | null) => (id ? productos.find((p) => p.id === id)?.nombre ?? 'Producto retirado' : 'Todos los productos');
  const dice = (p: P) => (p.tipo === 'unidad' ? `1 ${p.texto!.replace('_', ' ')} = ${n(p.valor)} kg` : p.tipo === 'clase' ? `${p.texto}: ${CLASE[p.clase!].toLowerCase()}` : p.tipo === 'unidades' ? p.texto : p.tipo === 'diferencia' ? `Hasta ${n(p.valor)} %` : `${[p.minimo && `desde ${n(p.minimo)}`, p.maximo && `hasta ${n(p.maximo)}`].filter(Boolean).join(' ')} ${p.tipo === 'precio' ? `${p.moneda} por tonelada` : 'toneladas'}`);
  const tabla = (filas: P[]) => (filas.length === 0 ? <p className="erp-vacio">Ninguno.</p> : (
    <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla"><thead><tr><th>Qué define</th><th>Producto</th><th>Vigencia</th><th>Respaldo</th><th /></tr></thead>
      <tbody>{filas.map((p) => { const e = ESTADO_PARAMETRO[p.estado]!; const oculto = (estado: string) => <><input type="hidden" name="id" value={p.id} /><input type="hidden" name="estado" value={estado} /></>; const motivo = <label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label>; return (
        <tr key={p.id}><td><strong>{dice(p)}</strong><span className="erp-secundario">{PARAMETRO[p.tipo]}{p.mercado ? `, ${p.mercado === 'nacional' ? 'nacional' : 'exportación'}` : ''}</span></td><td data-t="Producto">{p.tipo === 'clase' || p.tipo === 'diferencia' ? '—' : producto(p.producto_id)}</td>
          <td data-t="Vigencia">Desde {fechaBo(p.desde)}{p.hasta ? ` hasta ${fechaBo(p.hasta)}` : ''}</td><td data-t="Respaldo">{p.respaldo}{p.motivo ? <span className="erp-secundario">{p.motivo}</span> : null}</td>
          <td><Chip tono={e.tono}>{e.texto}</Chip>{yo.aprueba && p.estado === 'propuesto' ? <span className="gd-fila-acciones"><FormularioAccion accion={decidirParametro} boton="Aprobar" claseBoton="boton boton-chico" confirmar={{ titulo: '¿Aprobar este parámetro?', texto: `${dice(p)}. Desde esa fecha los informes lo usan.`, accion: 'Sí, aprobar' }}>{oculto('aprobado')}</FormularioAccion><Dialogo boton="Rechazar" titulo="Rechazar"><FormularioAccion accion={decidirParametro} boton="Rechazar">{oculto('rechazado')}{motivo}</FormularioAccion></Dialogo></span> : null}
            {yo.aprueba && p.estado === 'aprobado' ? <Dialogo boton="Retirar" titulo="Retirar"><FormularioAccion accion={decidirParametro} boton="Retirar">{oculto('retirado')}<label className="erp-campo">Último día en que rigió<input type="date" name="hasta" min={p.desde} /><small>Déjelo vacío solo si nunca debió regir: entonces deja de usarse también en lo pasado.</small></label>{motivo}</FormularioAccion></Dialogo> : null}</td></tr>); })}</tbody></table></div>));
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Unidades y límites" ayuda="Cuántos kilos tiene cada unidad, qué es cada producto y qué es lo habitual. Lo que no está autorizado queda pendiente: el sistema no lo supone." />
      <p><Link href="/expedientes/ventas">Volver a Ventas facturadas</Link></p>
      {error ? <p className="erp-aviso error" role="alert">{mensajeError(error)}</p> : null}
      <Dialogo boton="Proponer" titulo="Proponer" clase="boton"><FormularioAccion accion={proponerParametro} boton="Proponer"><CamposParametro productos={productos} /></FormularioAccion></Dialogo>
      <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Por aprobar</h2></div>{tabla(xs.filter((p) => p.estado === 'propuesto'))}</section>
      <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Aprobados</h2></div>{tabla(xs.filter((p) => p.estado === 'aprobado'))}</section>
      <details className="gd-plegable"><summary>Retirados y rechazados</summary>{tabla(xs.filter((p) => p.estado === 'retirado' || p.estado === 'rechazado'))}</details>
    </>);
}
