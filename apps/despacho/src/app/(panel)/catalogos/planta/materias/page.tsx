import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { basesDescuento } from '@/lib/recepcionesServidor';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import FormularioAccion from '@/componentes/FormularioAccion';
import { armarCastigos, armarCastigosPropios, armarRubros, armarTabla, esRubroFijo, NOMBRE_RUBRO, resumenRubro, type ClaseProducto, type RangoDescuento, type RubroRecepcion } from '@/lib/recepciones';
import { guardarAjustesRecepcion, guardarDescuentos, guardarRubros } from '../acciones';
import EditorDescuentos from './EditorDescuentos';
import EditorCastigos from './EditorCastigos';
import EditorRubros from './EditorRubros';

export const dynamic = 'force-dynamic';

interface Producto {
  id: string; nombre: string; codigo: string | null; tipo_material: 'materia_prima' | 'aditivo'; prefijo_lote: string | null;
  producto_base_id: string | null; recepcion_plataforma: boolean | null;
  recepcion_humedad_tope: number | null; recepcion_impurezas_tope: number | null;
  descuentos: { factor: string; desde: number; descuento_pct: number }[] | null;
  castigos: { rubro: string; tramos: unknown; maximo: number | null; obligatorio: boolean }[] | null;
  versiones: { version: number }[] | null;
  lineas: { linea_id: string }[] | null;
}

const n1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 });
const resumen = (r: RangoDescuento[]) => (r.length
  ? `${r.length} ${r.length === 1 ? 'rango' : 'rangos'} desde ${n1(r[0]!.desde)} % (${r.map((x) => `${n1(x.pct)} %`).join(' · ')})`
  : '');

/** Catálogos → Planta → Materias primas: tipos de soya y de aditivo con su tabla de descuentos, silos y líneas (R1). */
export default async function PaginaMateriasPrimas({ searchParams }: { searchParams: Promise<{ editar?: string; muestra?: string; guardado?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  // Compatibilidad: con la base de antes de la recepción configurable no existen producto_base_id ni recepcion_plataforma.
  const leerProductos = (nuevas: boolean) => supabase.from('productos')
    .select(`id, nombre, codigo, tipo_material, prefijo_lote, ${nuevas ? 'producto_base_id, recepcion_plataforma, ' : ''}recepcion_humedad_tope, recepcion_impurezas_tope, descuentos:descuentos_recepcion(factor, desde, descuento_pct), castigos:castigos_recepcion(rubro, tramos, maximo, obligatorio), versiones:descuentos_recepcion_versiones(version), lineas:lineas_materia_prima(linea_id)`)
    .in('tipo_material', ['materia_prima', 'aditivo']).eq('activo', true).order('tipo_material', { ascending: false }).order('nombre');
  const [{ data: permisos }, primera, { data: lineas }, { data: silos }, bases] = await Promise.all([
    consultarPermisos(supabase),
    leerProductos(true),
    supabase.from('lineas_planta').select('id, nombre').eq('activo', true).order('orden'),
    supabase.from('silos').select('codigo, producto_id').eq('activo', true).order('codigo'),
    basesDescuento(supabase),
  ]);
  const { data, error } = primera.error && (primera.error.code === '42703' || primera.error.code === 'PGRST204') ? await leerProductos(false) : primera;
  const edita = permisos.editaPlanta;
  const productos = ((data ?? []) as unknown as Producto[]).map((p) => ({ ...p, producto_base_id: p.producto_base_id ?? null, recepcion_plataforma: p.recepcion_plataforma ?? null }));
  const nombreLinea = new Map((lineas ?? []).map((l) => [l.id as string, l.nombre as string]));
  const silosDe = (id: string) => (silos ?? []).filter((s) => s.producto_id === id).map((s) => s.codigo as string);
  const editando = edita ? productos.find((p) => p.id === sp.editar) : undefined;
  // Fase 0 · D: rubros de la muestra y clases o calibres de cada tipo (los de siempre si no tiene lista propia).
  const ids = productos.map((p) => p.id);
  const familias = [...new Set([...ids, ...productos.map((p) => p.producto_base_id).filter((x): x is string => !!x)])];
  const [{ data: rubrosFilas }, { data: clasesFilas }] = ids.length ? await Promise.all([
    supabase.rpc('rubros_de_recepcion', { p_productos: ids }),
    // Solo clases de materias primas y aditivos: las de productos terminados (C-1, C-2, C-3) no son de la recepción.
    supabase.from('clases_producto').select('id, producto_id, codigo, nombre, regla, productos!inner(tipo_material)').in('producto_id', familias)
      .in('productos.tipo_material', ['materia_prima', 'aditivo']).eq('activo', true).order('orden'),
  ]) : [{ data: [] }, { data: [] }];
  const rubrosDe = (p: Producto) => armarRubros(((rubrosFilas ?? []) as (RubroRecepcion & { producto_id: string })[]).filter((r) => r.producto_id === p.id),
    p.tipo_material, p.recepcion_humedad_tope, p.recepcion_impurezas_tope);
  const clasesDe = (p: Producto) => ((clasesFilas ?? []) as (ClaseProducto & { producto_id: string })[]).filter((c) => c.producto_id === p.id);
  const clasesBase = (p: Producto) => ((clasesFilas ?? []) as (ClaseProducto & { producto_id: string })[]).filter((c) => c.producto_id === p.producto_base_id);
  const muestra = edita ? productos.find((p) => p.id === sp.muestra) : undefined;

  return (
    <>
    <AvisoLectura />
    <section>
      <CabeceraCatalogo activa="materias" titulo="Materias primas"
        descripcion="Los tipos de soya y de aditivo que se reciben, cada uno con su tabla de descuentos al proveedor, sus silos y las líneas que lo usan."
        acciones={edita ? <Link href="/catalogos?pestana=productos" className="boton secundario">+ Nuevo tipo en Productos</Link> : undefined} />
      {error ? (
        <div className="mensaje-error">{mensajeLectura('esta información', error)}</div>
      ) : (
        <section className="tarjeta">
          {!edita && <p className="ayuda">Las tablas de descuento las editan administración, gerencia y producción.</p>}
          {sp.guardado && !editando && <div role="status" className="mensaje-ok">Cambios guardados. Las recepciones nuevas ya usan esta tabla.</div>}
          <p className="ayuda">Un tipo nuevo se crea en <Link href="/catalogos?pestana=productos">Catálogos → Productos</Link> con «Tipo de material» Materia prima o Aditivo
            y su prefijo de lote; aparece aquí y en la recepción. Cada silo guarda un solo tipo: se asigna en <Link href="/catalogos/planta?seccion=silos">Silos</Link>.</p>

          {muestra && (
            <div className="edicion panel-edicion" id="materia-form">
              <h2>Muestra de la recepción · {muestra.nombre}</h2>
              {clasesBase(muestra).length > 0 && <p className="ayuda">También se ofrecen las clases de su producto base: {clasesBase(muestra).map((c) => c.codigo).join(', ')}.</p>}
              <FormularioAccion accion={guardarRubros.bind(null, muestra.id)} boton="Guardar muestra">
                <EditorRubros rubros={rubrosDe(muestra)} clases={clasesDe(muestra)} plataforma={!!muestra.recepcion_plataforma} />
              </FormularioAccion>
              <p><Link href="/catalogos/planta/materias">Volver sin guardar</Link></p>
            </div>
          )}

          {editando && (() => {
            const tabla = armarTabla(editando.descuentos, editando.recepcion_humedad_tope, editando.recepcion_impurezas_tope);
            const soyaEd = editando.tipo_material === 'materia_prima';
            const version = Math.max(0, ...(editando.versiones ?? []).map((v) => v.version)) + 1;
            return (
              <div className="edicion panel-edicion" id="materia-form">
                <h2>{soyaEd ? `Tabla de castigos · ${editando.nombre}` : `Recepción de ${editando.nombre}`}</h2>
                <FormularioAccion accion={guardarDescuentos.bind(null, editando.id)} boton={soyaEd ? `Guardar versión ${version}` : 'Guardar tabla'}>
                  {soyaEd
                    ? <EditorCastigos tabla={armarCastigos(editando.castigos)}
                        propios={rubrosDe(editando).filter((r) => !esRubroFijo(r.rubro)).map((r) => ({ rubro: r.rubro, nombre: r.nombre, unidad: r.unidad }))}
                        castigosPropios={armarCastigosPropios(editando.castigos, rubrosDe(editando))}
                        lineas={(lineas ?? []) as { id: string; nombre: string }[]} marcadas={(editando.lineas ?? []).map((l) => l.linea_id)} />
                    : <EditorDescuentos tabla={tabla} soya={false}
                        lineas={(lineas ?? []) as { id: string; nombre: string }[]} marcadas={(editando.lineas ?? []).map((l) => l.linea_id)} />}
                </FormularioAccion>
                <p><Link href="/catalogos/planta/materias">Volver sin guardar</Link></p>
              </div>
            );
          })()}

          <div className="edicion panel-edicion rp-ajustes-recepcion">
            <h2>Ajustes de la recepción</h2>
            <p className="ayuda">La tara del camión se compara con su tara habitual (mediana de sus últimos viajes): si se aleja más que la tolerancia, hay que confirmarla al cerrar.
              Las bases se usan para el descuento de la soya que no tiene tabla de castigos ni rangos propios.</p>
            {edita ? (
              <FormularioAccion accion={guardarAjustesRecepcion} boton="Guardar ajustes">
                <div className="rp-fila">
                  <label>Tolerancia de la tara (%) <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                    <input name="tolerancia" required inputMode="decimal" defaultValue={String(bases.toleranciaTara).replace('.', ',')} /></label>
                  <label>Humedad base (%) <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                    <input name="humedad_base" required inputMode="decimal" defaultValue={String(bases.humedad).replace('.', ',')} /></label>
                  <label>Impurezas base (%) <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                    <input name="impurezas_base" required inputMode="decimal" defaultValue={String(bases.impurezas).replace('.', ',')} /></label>
                </div>
              </FormularioAccion>
            ) : (
              <p>Tolerancia de la tara ± {bases.toleranciaTara} % · humedad base {bases.humedad} % · impurezas base {bases.impurezas} %</p>
            )}
          </div>

          {productos.length === 0 ? (
            <p className="vacio-catalogo">Todavía no hay tipos de soya ni de aditivo. Créelos en Catálogos → Productos.</p>
          ) : (
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
              <thead><tr><th>Tipo</th><th>Lotes y silos</th><th>Humedad</th><th>Impurezas</th><th>Líneas</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
              <tbody>
                {productos.map((p) => {
                  const t = armarTabla(p.descuentos, p.recepcion_humedad_tope, p.recepcion_impurezas_tope);
                  const soya = p.tipo_material === 'materia_prima';
                  const cs = armarCastigos(p.castigos);
                  const csH = cs.find((c) => c.rubro === 'humedad');
                  const csI = cs.find((c) => c.rubro === 'impurezas');
                  const otros = [...cs.filter((c) => c.rubro !== 'humedad' && c.rubro !== 'impurezas').map((c) => NOMBRE_RUBRO[c.rubro].toLowerCase()),
                    ...armarCastigosPropios(p.castigos, rubrosDe(p)).map((c) => c.nombre.toLowerCase())];
                  const sinTabla = soya ? 'Base general' : 'Sin descuento';
                  const s = silosDe(p.id);
                  return (
                    <tr key={p.id}>
                      <td data-etiqueta="Tipo"><strong>{p.nombre}</strong>
                        <div className="ayuda-campo">{soya ? 'Materia prima' : 'Aditivo'}</div>
                        <div className="ayuda-campo">Muestra: {rubrosDe(p).map((r) => r.nombre.toLowerCase()).join(', ')}
                          {[...clasesDe(p), ...clasesBase(p)].length > 0 ? ` · clases ${[...clasesDe(p), ...clasesBase(p)].map((c) => c.codigo).join(', ')}` : ''}
                          {p.recepcion_plataforma ? ' · se recibe en sacos' : ''}</div></td>
                      <td data-etiqueta="Lotes y silos">{p.prefijo_lote ? `Lotes ${p.prefijo_lote}` : 'Sin prefijo'}
                        <div className="ayuda-campo">{s.length ? `Silos ${s.join(', ')}` : 'Sin silo asignado'}</div></td>
                      <td data-etiqueta="Humedad">{csH ? <>{resumenRubro(csH)}<div className="ayuda-campo">Tabla de castigos{otros.length ? ` · ${otros.length} rubros más: ${otros.join(', ')}` : ''}</div></>
                        : resumen(t.humedad) || <span className="ayuda-campo">{sinTabla}</span>}
                        {t.humedadTope != null && <div className="ayuda-campo">Alerta sobre {n1(t.humedadTope)} %</div>}</td>
                      <td data-etiqueta="Impurezas">{csI ? resumenRubro(csI) : resumen(t.impurezas) || <span className="ayuda-campo">{sinTabla}</span>}
                        {t.impurezasTope != null && <div className="ayuda-campo">Alerta sobre {n1(t.impurezasTope)} %</div>}</td>
                      <td data-etiqueta="Líneas">{(p.lineas ?? []).length ? (p.lineas ?? []).map((l) => nombreLinea.get(l.linea_id) ?? '—').join(', ') : <span className="ayuda-campo">Cualquiera</span>}</td>
                      {edita && <td className="acciones-tarifa">
                        <Link href={`/catalogos/planta/materias?editar=${p.id}#materia-form`} className="boton secundario boton-chico" aria-label={`Editar la tabla de ${p.nombre}`}>{soya ? 'Editar castigos' : 'Editar tabla'}</Link>
                        <Link href={`/catalogos/planta/materias?muestra=${p.id}#materia-form`} className="boton secundario boton-chico" aria-label={`Editar la muestra de ${p.nombre}`}>Editar muestra</Link></td>}
                    </tr>
                  );
                })}
              </tbody>
            </table></div>
          )}
        </section>
      )}
    </section>
    </>
  );
}
