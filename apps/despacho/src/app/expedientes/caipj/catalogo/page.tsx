import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { hoyLaPaz } from '@/lib/erp';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { ESTADO_PRECIO, type EstadoPrecio } from '@/lib/gd/caipj/referencias';
import { ESTADO_PARAMETRO, importe } from '@/lib/gd/textos';
import { Chip } from '../../../(panel)/erp/Controles';
import { Encabezado } from '../../../(panel)/erp/Pestanas';
import { decidirCaipj, pasoPrecio, proponerCorrespondencia, proponerCriterio, proponerPrecio } from '../../acciones';
import Dialogo from '../../Dialogo';
import { quienSoy } from '../../datos';

export const dynamic = 'force-dynamic';
interface Producto { codigo: string; nombre: string; anexo: string }
interface Correspondencia { id: string; producto_id: string | null; texto: string | null; codigo: string | null; respaldo: string; estado: string }
interface Precio { id: string; codigo: string; gestion: number; desde: string; hasta: string; moneda: string; unidad: string; operacion: string; valor: number; fuente: string | null; respaldo: string | null; estado: EstadoPrecio; motivo: string | null }
interface Criterio { id: string; codigo: string | null; precio: 'fiscal' | 'referencia'; desde: string; hasta: string; respaldo: string; estado: string; motivo: string | null }
const TONO: Record<EstadoPrecio, 'ok' | 'espera' | 'neutral'> = { historica: 'espera', verbal: 'espera', respaldado: 'espera', validado: 'espera', aprobado: 'ok', sustituido: 'neutral' };

/** CAIPJ-01. Los tres productos del informe, con qué se reconocen y a qué precio de referencia. */
export default async function PaginaCatalogoCaipj() {
  const yo = await quienSoy(); if (!yo.ve_todo) redirect('/expedientes');
  const s = await crearClienteServidor(); const [{ data: ps, error }, { data: cs }, { data: qs }, { data: erp }, { data: ks }] = await Promise.all([s.from('caipj_productos').select('codigo, nombre, anexo').order('orden'), s.from('caipj_correspondencias').select('id, producto_id, texto, codigo, respaldo, estado').in('estado', ['propuesto', 'aprobado']).order('texto'),
    s.from('caipj_precios').select('id, codigo, gestion, desde, hasta, moneda, unidad, operacion, valor, fuente, respaldo, estado, motivo').order('desde', { ascending: false }).limit(300), s.rpc('gd_productos'), s.from('caipj_criterios').select('id, codigo, precio, desde, hasta, respaldo, estado, motivo').order('desde', { ascending: false }).limit(100)]); const criterios = (ks ?? []) as Criterio[]; const hoy = hoyLaPaz();
  const productos = (ps ?? []) as Producto[]; const correspondencias = (cs ?? []) as Correspondencia[]; const precios = (qs ?? []) as Precio[]; const delErp = (erp ?? []) as { id: string; nombre: string }[]; const nombre = (id: string | null) => delErp.find((p) => p.id === id)?.nombre ?? 'Producto retirado';
  const decide = (que: string, id: string, estado: string, dice: string, conFecha = false) => {
    if (!yo.aprueba) return null; const oculto = (e: string) => <><input type="hidden" name="que" value={que} /><input type="hidden" name="id" value={id} /><input type="hidden" name="estado" value={e} /></>; const motivo = <label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label>;
    return <span className="gd-fila-acciones">{estado === 'propuesto' ? <><FormularioAccion accion={decidirCaipj} boton="Aprobar" claseBoton="boton boton-chico" confirmar={{ titulo: '¿Aprobar?', texto: dice, accion: 'Sí, aprobar' }}>{oculto('aprobado')}</FormularioAccion><Dialogo boton="Rechazar" titulo="Rechazar"><FormularioAccion accion={decidirCaipj} boton="Rechazar">{oculto('rechazado')}{motivo}</FormularioAccion></Dialogo></>
      : estado === 'aprobado' ? <Dialogo boton="Retirar" titulo="Retirar"><FormularioAccion accion={decidirCaipj} boton="Retirar">{oculto('retirado')}{conFecha ? <label className="erp-campo">Último día en que rigió<input type="date" name="hasta" /><small>Déjelo vacío solo si nunca debió regir.</small></label> : null}{motivo}</FormularioAccion></Dialogo> : null}</span>;
  };
  const enlace = (c: Correspondencia, que: string) => <li key={c.id}><span className="gd-texto">{c.producto_id ? <strong>{nombre(c.producto_id)}</strong> : c.texto}<br /><small>{c.producto_id ? 'Producto del ERP' : 'Nombre en la factura'}. {c.respaldo}</small></span><span>{c.estado === 'propuesto' ? <Chip tono="espera">Por aprobar</Chip> : null}{decide('correspondencia', c.id, c.estado, `${c.producto_id ? nombre(c.producto_id) : c.texto}: ${que}.`)}</span></li>;
  const paso = (x: Precio, dice: string) => { const datos = (e: string) => <><input type="hidden" name="id" value={x.id} /><input type="hidden" name="estado" value={e} /></>; if (x.estado === 'sustituido') return null;
    return <span className="gd-fila-acciones">{x.estado === 'historica' || x.estado === 'verbal' ? <Dialogo boton="Agregar respaldo" titulo="Respaldo del precio"><FormularioAccion accion={pasoPrecio} boton="Guardar el respaldo">{datos('respaldado')}<label className="erp-campo ancho">Documento del Ministerio, con su número y fecha<input name="texto" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo> : null}
      {x.estado === 'respaldado' && yo.valida ? <FormularioAccion accion={pasoPrecio} boton="Validar" claseBoton="boton boton-chico" confirmar={{ titulo: '¿Validar?', texto: `${dice} Quien valida no lo puede aprobar después.`, accion: 'Sí, validar' }}>{datos('validado')}</FormularioAccion> : null}
      {x.estado === 'validado' && yo.aprueba ? <FormularioAccion accion={pasoPrecio} boton="Aprobar" claseBoton="boton boton-chico" confirmar={{ titulo: '¿Aprobar?', texto: dice, accion: 'Sí, aprobar' }}>{datos('aprobado')}</FormularioAccion> : null}
      {yo.aprueba ? <Dialogo boton="Sustituir" titulo="Sustituir el precio"><FormularioAccion accion={pasoPrecio} boton="Sustituir">{datos('sustituido')}{x.estado === 'aprobado' ? <label className="erp-campo">Último día en que rigió<input type="date" name="hasta" min={x.desde} max={x.hasta} /><small>Déjelo vacío solo si nunca debió regir.</small></label> : null}<label className="erp-campo">Motivo<input name="texto" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo> : null}</span>; };
  const operacion = (x: string) => (x === 'exportacion' ? 'Exportación' : 'Venta nacional');
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Catálogo del CAIPJ" ayuda="Solo estos tres productos van en el informe quincenal de ventas. Lo dudoso lo valida una persona." />
      <p><Link href="/expedientes/caipj">Volver a la clasificación</Link></p>
      {error ? <p className="erp-aviso error" role="alert">{mensajeError(error)}</p> : null}
      <span className="gd-fila-acciones">
        <Dialogo boton="Enlazar un producto o un nombre" titulo="Enlazar un producto o un nombre" clase="boton"><FormularioAccion accion={proponerCorrespondencia} boton="Proponer"><div className="erp-rejilla">
          <label className="erp-campo doble">Producto del ERP<select name="producto_id" defaultValue=""><option value="">Ninguno: es un nombre de factura</option>{delErp.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
          <label className="erp-campo doble">O nombre, como sale en la factura<input name="texto" maxLength={300} /></label>
          <label className="erp-campo">Corresponde a<select name="codigo" defaultValue={productos[0]?.codigo}>{productos.map((p) => <option key={p.codigo} value={p.codigo}>{p.nombre}</option>)}<option value="">Ninguno: no va en el informe</option></select></label>
          <label className="erp-campo ancho">En qué se respalda<input name="respaldo" required minLength={5} maxLength={300} /></label></div></FormularioAccion></Dialogo>
        <Dialogo boton="Registrar un precio de referencia" titulo="Registrar un precio de referencia" clase="boton secundario"><FormularioAccion accion={proponerPrecio} boton="Registrar"><div className="erp-rejilla">
          <label className="erp-campo doble">Producto<select name="codigo">{productos.map((p) => <option key={p.codigo} value={p.codigo}>{p.nombre}</option>)}</select></label>
          <label className="erp-campo">Precio<input name="valor" required inputMode="decimal" maxLength={20} /></label><label className="erp-campo">Moneda<select name="moneda" defaultValue="USD"><option value="USD">Dólares</option><option value="BOB">Bolivianos</option></select></label>
          <label className="erp-campo">Por<select name="unidad"><option value="TM">Tonelada métrica</option><option value="KG">Kilogramo</option></select></label><label className="erp-campo">Operación<select name="operacion"><option value="venta_nacional">Venta nacional</option><option value="exportacion">Exportación</option></select></label>
          <label className="erp-campo">Desde<input type="date" name="desde" required /></label><label className="erp-campo">Hasta<input type="date" name="hasta" required /></label>
          <label className="erp-campo ancho">Con qué se registra<select name="estado" defaultValue="respaldado">{(['respaldado', 'verbal', 'historica'] as const).map((e) => <option key={e} value={e}>{ESTADO_PRECIO[e]}</option>)}</select></label>
          <label className="erp-campo ancho">Documento del Ministerio, si lo hay<input name="respaldo" minLength={5} maxLength={300} /></label>
          <label className="erp-campo ancho">Si no hay documento: quién lo comunicó y cuándo, o de qué informe sale<input name="fuente" minLength={5} maxLength={300} /></label></div></FormularioAccion></Dialogo>
        <Dialogo boton="Resolver qué precio se declara" titulo="Qué precio se declara" clase="boton secundario"><FormularioAccion accion={proponerCriterio} boton="Proponer"><div className="erp-rejilla">
          <label className="erp-campo doble">Producto<select name="codigo"><option value="">Los tres</option>{productos.map((p) => <option key={p.codigo} value={p.codigo}>{p.nombre}</option>)}</select></label><label className="erp-campo doble">El formulario lleva<select name="precio" defaultValue="" required><option value="" disabled>Elija</option><option value="fiscal">El precio de la factura</option><option value="referencia">El precio de referencia</option></select></label>
          <label className="erp-campo">Desde<input type="date" name="desde" required /></label><label className="erp-campo">Hasta<input type="date" name="hasta" required /></label><label className="erp-campo ancho">Documento que lo resuelve<input name="respaldo" required minLength={5} maxLength={300} /></label></div></FormularioAccion></Dialogo></span>
      <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Qué precio se declara</h2></div>{criterios.length === 0 ? <p className="erp-aviso espera">Sin resolver. Donde la factura y la referencia no coincidan, se pueden sacar borradores y no se puede aprobar.</p> : <ul className="gd-lista">{criterios.map((k) => { const e = ESTADO_PARAMETRO[k.estado]!; const dice = `${k.precio === 'fiscal' ? 'El de la factura' : 'El de referencia'}, para ${k.codigo ? productos.find((p) => p.codigo === k.codigo)?.nombre.toLowerCase() : 'los tres productos'}, del ${fechaBo(k.desde)} al ${fechaBo(k.hasta)}`; return <li key={k.id}><span className="gd-texto"><strong>{dice}</strong><br /><small>{k.respaldo}{k.motivo ? `. ${k.motivo}` : ''}</small></span><span><Chip tono={e.tono}>{e.texto}</Chip>{decide('criterio', k.id, k.estado, `${dice}.`, true)}</span></li>; })}</ul>}</section>
      {productos.map((p) => { const suyas = correspondencias.filter((c) => c.codigo === p.codigo); const suyos = precios.filter((x) => x.codigo === p.codigo); return (
        <section key={p.codigo} className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>{p.nombre}</h2><span>Anexo {p.anexo} del formulario</span></div>
          {suyas.some((c) => c.producto_id && c.estado === 'aprobado') ? null : <p className="erp-aviso espera">Todavía no está enlazado con ningún producto del ERP: se reconoce solo por el nombre de la factura.</p>}
          <ul className="gd-lista">{suyas.sort((a, b) => Number(!!b.producto_id) - Number(!!a.producto_id)).map((c) => enlace(c, p.nombre))}</ul>
          <h3 className="gd-subtitulo">Precio de referencia</h3>
          {suyos.length === 0 ? <p className="erp-vacio">Sin precio registrado. Mientras no haya uno aprobado, su formulario no se puede aprobar.</p> : (
            <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla"><thead><tr><th>Vigencia</th><th className="num">Precio</th><th>Operación</th><th>Respaldo</th><th /></tr></thead>
              <tbody>{suyos.map((x) => { const vencido = x.estado !== 'sustituido' && x.hasta < hoy; const dice = `${importe(x.valor, x.moneda)} por ${x.unidad === 'KG' ? 'kilogramo' : 'tonelada'}`; return <tr key={x.id}><td>{fechaBo(x.desde)} a {fechaBo(x.hasta)}<span className="erp-secundario">Gestión {x.gestion}</span></td><td className="num" data-t="Precio"><strong>{dice}</strong></td><td data-t="Operación">{operacion(x.operacion)}</td><td data-t="Respaldo">{x.respaldo ?? 'Sin documento'}{x.fuente ? <span className="erp-secundario">Origen: {x.fuente}</span> : null}{x.motivo ? <span className="erp-secundario">{x.motivo}</span> : null}</td><td><Chip tono={vencido ? 'neutral' : TONO[x.estado]}>{ESTADO_PRECIO[x.estado]}</Chip>{vencido ? <span className="erp-secundario">Vencido: explica solo sus fechas</span> : null}{paso(x, `${p.nombre}: ${dice}, del ${fechaBo(x.desde)} al ${fechaBo(x.hasta)}.`)}</td></tr>; })}</tbody></table></div>)}
        </section>); })}
      {correspondencias.some((c) => !c.codigo) ? <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Decididos fuera del informe</h2></div><ul className="gd-lista">{correspondencias.filter((c) => !c.codigo).map((c) => enlace(c, 'no va en el informe'))}</ul></section> : null}
    </>);
}
