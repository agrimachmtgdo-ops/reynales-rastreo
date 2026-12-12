import Link from 'next/link';
import FormularioCatalogo from '@/componentes/FormularioCatalogo';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import { Req } from '@/componentes/Obligatorio';
import { guardarPlanta, guardarProveedor } from './acciones';
import { RECEPCION_TIPO } from './secciones';

export interface TipoProveedor { id: string; nombre: string; recepcion: 'materia_prima' | 'aditivo' | 'otro'; orden: number; activo: boolean }
export interface Proveedor {
  id: string; codigo: string; nombre: string; documento: string | null; zona: string | null; telefono: string | null; correo: string | null;
  /** Fase 1 · A · solo existe con la migración del acopio. */
  municipio?: string | null;
  activo: boolean; tipos: string[];
}

const URL = '/catalogos/planta?seccion=proveedores';
const claseTipo = (t?: TipoProveedor) => (t?.recepcion === 'materia_prima' ? 'verde' : t?.recepcion === 'aditivo' ? 'oro' : 'gris');

/**
 * Catálogos → Planta → Proveedores (diseño Subframe «Proveedores - v1 escritorio»): un solo catálogo
 * para quien entrega en planta, con tipos que define el usuario. Cada tipo dice qué recepción usa.
 */
export default function SeccionProveedores({ proveedores, tipos, edita, sp, conMunicipio = false }: {
  proveedores: Proveedor[]; tipos: TipoProveedor[]; edita: boolean;
  /** Fase 1 · A · con el acopio prendido: municipio del productor (comunidad va en «Zona o ciudad»). */
  conMunicipio?: boolean;
  sp: { tipo?: string; q?: string; editar?: string; nuevo?: string; tipo_editar?: string; tipo_nuevo?: string; guardado?: string };
}) {
  const tipoPorId = new Map(tipos.map((t) => [t.id, t]));
  const q = (sp.q ?? '').trim().toLowerCase();
  const filtroTipo = tipos.some((t) => t.id === sp.tipo) ? sp.tipo : undefined;
  const visibles = proveedores.filter((p) => (!filtroTipo || p.tipos.includes(filtroTipo))
    && (!q || [p.nombre, p.codigo, p.documento, p.zona, p.municipio].some((x) => x?.toLowerCase().includes(q))));
  const editando = edita ? proveedores.find((p) => p.id === sp.editar) : undefined;
  const nuevo = edita && !editando && (sp.nuevo === '1' || proveedores.length === 0);
  const tipoEditando = edita ? tipos.find((t) => t.id === sp.tipo_editar) : undefined;
  const tipoNuevo = edita && !tipoEditando && sp.tipo_nuevo === '1';
  const enlace = (extra: Record<string, string | undefined>) => {
    const u = new URLSearchParams({ seccion: 'proveedores' });
    for (const [k, v] of Object.entries({ tipo: filtroTipo, q: sp.q, ...extra })) if (v) u.set(k, v);
    return `/catalogos/planta?${u.toString()}`;
  };
  const tiposActivos = tipos.filter((t) => t.activo);

  const campos = (p?: Proveedor) => (<>
    <label>Código <Req /><input name="codigo" required maxLength={20} placeholder="Ej. PR-001" defaultValue={p?.codigo} autoComplete="off" /></label>
    <label>CI o NIT<input name="documento" maxLength={30} defaultValue={p?.documento ?? undefined} /></label>
    <label className="campo-ancho">Nombre o razón social <Req /><input name="nombre" required maxLength={120} defaultValue={p?.nombre} /></label>
    <fieldset className="campo-ancho tipos-proveedor">
      <legend>Qué entrega <Req /> <small>(uno o más)</small></legend>
      {tiposActivos.map((t) => (
        <label key={t.id} className="opcion-tipo-proveedor">
          <input type="checkbox" name="tipos" value={t.id} defaultChecked={p ? p.tipos.includes(t.id) : filtroTipo === t.id} />
          <span>{t.nombre}</span><small>{t.recepcion === 'materia_prima' ? 'Materia prima' : t.recepcion === 'aditivo' ? 'Aditivo' : 'Otro material'}</small>
        </label>
      ))}
      {tiposActivos.length === 0 && <p className="ayuda">Primero agregue un tipo de proveedor.</p>}
    </fieldset>
    <label>{conMunicipio ? 'Comunidad o zona' : 'Zona o ciudad'}<input name="zona" maxLength={80} placeholder={conMunicipio ? 'Ej. El Rosal' : 'Ej. San Julián'} defaultValue={p?.zona ?? undefined} /></label>
    {conMunicipio && <label>Municipio<input name="municipio" maxLength={80} placeholder="Ej. Monteagudo" defaultValue={p?.municipio ?? undefined} /></label>}
    <label>Teléfono<input name="telefono" inputMode="tel" maxLength={20} placeholder="Ej. +591 70000000" defaultValue={p?.telefono ?? undefined} /></label>
    <label className="campo-ancho">Correo<input name="correo" type="email" maxLength={120} placeholder="Opcional" defaultValue={p?.correo ?? undefined} /></label>
    {p && <label className="casilla campo-ancho"><input type="checkbox" name="activo" defaultChecked={p.activo} /> Activo (se ofrece en las recepciones)</label>}
  </>);

  const camposTipo = (t?: TipoProveedor) => (<>
    <label className="campo-ancho">Nombre <Req /><input name="nombre" required maxLength={40} placeholder="Ej. Envases" defaultValue={t?.nombre} /></label>
    <label className="campo-ancho">Qué recepción usa <Req />
      <select name="recepcion" required defaultValue={t?.recepcion ?? 'otro'}>
        {Object.entries(RECEPCION_TIPO).map(([c, n]) => <option key={c} value={c}>{n}</option>)}
      </select>
    </label>
    <label>Orden<input name="orden" type="number" min={0} step={1} defaultValue={String(t?.orden ?? tipos.length + 1)} /></label>
    {t && <label className="casilla campo-ancho"><input type="checkbox" name="activo" defaultChecked={t.activo} /> Activo</label>}
  </>);

  return (
    <div className="rp-dos proveedores-planta">
      <div className="rp-principal">
        {!edita && <p className="ayuda">Los proveedores los editan administración, gerencia y producción.</p>}
        {sp.guardado && <div role="status" className="mensaje-ok">Cambios guardados.</div>}
        <section className="tarjeta tarjeta-tabla-pedidos tarjeta-lista-catalogo">
          <FiltrosAutomaticos className="filtros-pedidos">
            <input type="hidden" name="seccion" value="proveedores" />
            {filtroTipo && <input type="hidden" name="tipo" value={filtroTipo} />}
            <nav className="segmento-estado" aria-label="Tipo de proveedor">
              <Link href={enlace({ tipo: '' })} className={!filtroTipo ? 'activo' : undefined}>Todos · {proveedores.length}</Link>
              {tipos.filter((t) => t.activo || proveedores.some((p) => p.tipos.includes(t.id))).map((t) => (
                <Link key={t.id} href={enlace({ tipo: t.id })} className={filtroTipo === t.id ? 'activo' : undefined} aria-current={filtroTipo === t.id ? 'true' : undefined}>
                  {t.nombre} · {proveedores.filter((p) => p.tipos.includes(t.id)).length}
                </Link>
              ))}
            </nav>
            <label className="buscador-pedidos">
              <span className="solo-lector">Buscar</span>
              <input name="q" type="search" defaultValue={sp.q ?? ''} placeholder="Buscar por nombre, código o NIT" />
            </label>
            {edita && !nuevo && <Link href={enlace({ nuevo: '1' }) + '#proveedor-form'} className="boton boton-chico">+ Nuevo proveedor</Link>}
          </FiltrosAutomaticos>
          {proveedores.length === 0 ? (
            <p className="vacio-pedidos">Todavía no hay proveedores. {edita ? 'Agregue el primero en el formulario de la derecha.' : ''}</p>
          ) : visibles.length === 0 ? (
            <p className="vacio-pedidos">Ningún proveedor coincide. <Link href={URL}>Ver todos</Link></p>
          ) : (
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
              <thead><tr><th>Proveedor</th><th>Qué entrega</th><th>CI o NIT</th><th>Zona</th><th>Estado</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
              <tbody>{visibles.map((p) => (
                <tr key={p.id} className={[p.activo ? '' : 'inactivo', p.id === editando?.id ? 'fila-activa' : ''].join(' ').trim() || undefined}>
                  <td><strong>{p.nombre}</strong><div className="ayuda-campo">{[p.codigo, p.telefono ?? p.correo].filter(Boolean).join(' · ')}</div></td>
                  <td data-etiqueta="Qué entrega"><span className="chips-tipos">{p.tipos.map((id) => tipoPorId.get(id)).filter(Boolean).map((t) => (
                    <span key={t!.id} className={`rp-pildora ${claseTipo(t)}`}>{t!.nombre}</span>
                  ))}</span></td>
                  <td data-etiqueta="CI o NIT">{p.documento ?? '—'}</td>
                  <td data-etiqueta="Zona">{[p.zona, conMunicipio ? p.municipio : null].filter(Boolean).join(' · ') || '—'}</td>
                  <td data-etiqueta="Estado"><span className={`etiqueta ${p.activo ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{p.activo ? 'Activo' : 'Inactivo'}</span></td>
                  {edita && <td className="acciones-tarifa"><Link href={enlace({ editar: p.id }) + '#proveedor-form'} className="boton secundario boton-chico" aria-label={`Editar ${p.nombre}`}>Editar</Link></td>}
                </tr>
              ))}</tbody>
            </table></div>
          )}
          {proveedores.length > 0 && (
            <p className="pie-lista-catalogo">{visibles.length === proveedores.length ? `${proveedores.length} proveedores` : `${visibles.length} de ${proveedores.length} proveedores`}</p>
          )}
        </section>
      </div>

      <aside className="rp-lateral">
        {(editando || nuevo) && (
          <div className="rp-resumen" id="proveedor-form">
            <div className="rp-resumen-cabeza"><small>{editando ? 'Editar proveedor' : 'Nuevo proveedor'}</small><strong>{editando?.nombre ?? 'Quién entrega en planta'}</strong></div>
            <div className="formulario-lateral">
              <FormularioCatalogo key={editando?.id ?? 'nuevo'} accion={guardarProveedor.bind(null, editando?.id ?? null)}
                boton={editando ? 'Guardar cambios' : 'Agregar proveedor'} cancelar={proveedores.length ? enlace({}) : undefined}>
                {campos(editando)}
              </FormularioCatalogo>
            </div>
          </div>
        )}
        <div className="rp-previas tipos-proveedor-lista">
          <div className="cabecera-seccion">
            <h2>Tipos de proveedor</h2>
            {edita && !tipoNuevo && <Link href={enlace({ tipo_nuevo: '1' }) + '#tipo-form'}>+ Agregar tipo</Link>}
          </div>
          <p className="ayuda">Cada tipo dice qué recibe la planta. La recepción ofrece solo los proveedores del tipo que corresponde.</p>
          {tipos.map((t) => (
            t.id === tipoEditando?.id ? (
              <div key={t.id} id="tipo-form" className="tipo-form">
                <FormularioCatalogo accion={guardarPlanta.bind(null, 'tipos', t.id)} boton="Guardar" cancelar={enlace({})}>{camposTipo(t)}</FormularioCatalogo>
              </div>
            ) : (
              <div key={t.id} className={t.activo ? undefined : 'inactivo'}>
                <span><strong>{t.nombre}</strong><small>{RECEPCION_TIPO[t.recepcion]}{t.activo ? '' : ' · inactivo'}</small></span>
                {edita && <Link href={enlace({ tipo_editar: t.id }) + '#tipo-form'}>Editar</Link>}
              </div>
            )
          ))}
          {tipoNuevo && (
            <div id="tipo-form" className="tipo-form">
              <FormularioCatalogo accion={guardarPlanta.bind(null, 'tipos', null)} boton="Agregar tipo" cancelar={enlace({})}>{camposTipo()}</FormularioCatalogo>
            </div>
          )}
        </div>
      </aside>
    </div>
  );
}
