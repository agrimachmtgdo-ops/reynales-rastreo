import Link from 'next/link';
import FormularioCatalogo, { type ConfigResumen } from '@/componentes/FormularioCatalogo';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import IconoTrazo, { ICONO_MAS, ICONO_VOLVER } from '@/componentes/IconoTrazo';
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
const TITULO = 'Proveedores';
const DESCRIPCION = 'Quién entrega en planta: productores de soya, proveedores de aditivos y otros. Usted define los tipos.';
const RECEPCION_CORTA: Record<TipoProveedor['recepcion'], string> = { materia_prima: 'Materia prima', aditivo: 'Aditivo', otro: 'Otro material' };
/** Resumen lateral del formulario (se lee mientras se escribe). «tipos» cuenta como listo con una casilla marcada. */
const RESUMEN: ConfigResumen = {
  nombre: 'nombre', sinNombre: 'Nuevo proveedor', sub: ['codigo', 'zona'],
  filas: [
    { etiqueta: 'CI o NIT', campo: 'documento', vacio: 'Sin dato' },
    { etiqueta: 'Teléfono', campo: 'telefono', resaltar: true, vacio: 'Sin teléfono' },
    { etiqueta: 'Correo', campo: 'correo', vacio: 'Sin correo' },
  ],
  control: [
    { texto: 'Código', campos: ['codigo'] },
    { texto: 'Nombre o razón social', campos: ['nombre'] },
    { texto: 'Qué entrega (uno o más)', campos: ['tipos'] },
    { texto: 'Teléfono', campos: ['telefono'], opcional: true },
  ],
};
const claseTipo = (t?: TipoProveedor) => (t?.recepcion === 'materia_prima' ? 'verde' : t?.recepcion === 'aditivo' ? 'oro' : 'gris');

/**
 * Catálogos → Planta → Proveedores (diseño Subframe «Proveedores - v2 lista y tipos» y «- v2 nuevo proveedor»): un solo catálogo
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
  const nuevo = edita && !editando && sp.nuevo === '1';
  const tipoEditando = edita ? tipos.find((t) => t.id === sp.tipo_editar) : undefined;
  const tipoNuevo = edita && !tipoEditando && sp.tipo_nuevo === '1';
  const enlace = (extra: Record<string, string | undefined>) => {
    const u = new URLSearchParams({ seccion: 'proveedores' });
    for (const [k, v] of Object.entries({ tipo: filtroTipo, q: sp.q, ...extra })) if (v) u.set(k, v);
    return `/catalogos/planta?${u.toString()}`;
  };
  const tiposActivos = tipos.filter((t) => t.activo);

  /** Formulario en tres tarjetas numeradas (mismo patrón que Clientes y Transportistas). */
  const campos = (p?: Proveedor) => (<>
    <fieldset className="seccion-form" aria-labelledby="sec-prov-datos">
      <div className="seccion-titulo">
        <legend id="sec-prov-datos">Datos del proveedor</legend>
        <p>Cómo aparece en las recepciones de planta y en los reportes.</p>
      </div>
      <div className="seccion-campos rejilla rejilla-cliente">
        <label><span className="etiqueta-campo">Código <Req /></span>
          <input name="codigo" required maxLength={20} placeholder="Ej. PRV-04" defaultValue={p?.codigo} autoComplete="off" />
          <span className="ayuda-campo">Único por proveedor: letras, números o guiones.</span>
        </label>
        <label><span className="etiqueta-campo">CI o NIT</span>
          <input name="documento" maxLength={30} placeholder="Opcional" defaultValue={p?.documento ?? undefined} autoComplete="off" />
        </label>
        <label className="campo-ancho"><span className="etiqueta-campo">Nombre o razón social <Req /></span>
          <input name="nombre" required maxLength={120} placeholder="Ej. Agropecuaria San Julián S.R.L." defaultValue={p?.nombre} />
        </label>
      </div>
    </fieldset>
    <fieldset className="seccion-form" aria-labelledby="sec-prov-entrega">
      <div className="seccion-titulo">
        <legend id="sec-prov-entrega">Qué entrega <Req /></legend>
        <p>Marque uno o más. La recepción solo ofrece los proveedores del tipo que corresponde.</p>
      </div>
      {tiposActivos.length === 0 ? (
        <p className="ayuda">Primero agregue un tipo de proveedor en la lista (tarjeta «Tipos de proveedor»).</p>
      ) : (
        <div className="opciones-entrega" role="group" aria-labelledby="sec-prov-entrega">
          {tiposActivos.map((t) => (
            <label key={t.id} className="opcion-entrega">
              <input type="checkbox" name="tipos" value={t.id} defaultChecked={p ? p.tipos.includes(t.id) : filtroTipo === t.id} />
              <span className="opcion-entrega-texto">
                <strong>{t.nombre}</strong>
                <small>{RECEPCION_TIPO[t.recepcion]}</small>
              </span>
              <span className={`rp-pildora ${claseTipo(t)}`}>{RECEPCION_CORTA[t.recepcion]}</span>
            </label>
          ))}
        </div>
      )}
    </fieldset>
    <fieldset className="seccion-form" aria-labelledby="sec-prov-contacto">
      <div className="seccion-titulo">
        <legend id="sec-prov-contacto">Contacto y zona</legend>
        <p>Para ubicar y llamar al proveedor. Todo es opcional.</p>
      </div>
      <div className="seccion-campos rejilla rejilla-proveedor">
        <label><span className="etiqueta-campo">{conMunicipio ? 'Comunidad o zona' : 'Zona o ciudad'}</span>
          <input name="zona" maxLength={80} placeholder={conMunicipio ? 'Ej. El Rosal' : 'Ej. San Julián'} defaultValue={p?.zona ?? undefined} />
        </label>
        {conMunicipio && <label><span className="etiqueta-campo">Municipio</span>
          <input name="municipio" maxLength={80} placeholder="Ej. Monteagudo" defaultValue={p?.municipio ?? undefined} />
        </label>}
        <label><span className="etiqueta-campo">Teléfono</span>
          <input name="telefono" inputMode="tel" maxLength={20} placeholder="Ej. +591 70000000" defaultValue={p?.telefono ?? undefined} />
        </label>
        <label><span className="etiqueta-campo">Correo</span>
          <input name="correo" type="email" maxLength={120} placeholder="nombre@empresa.com" defaultValue={p?.correo ?? undefined} />
        </label>
        {p && <label className="casilla campo-ancho"><input type="checkbox" name="activo" defaultChecked={p.activo} /> Activo (se ofrece en las recepciones)</label>}
      </div>
    </fieldset>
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

  // ---- Nuevo o editar: vista propia con tarjetas numeradas y resumen lateral ----
  if (editando || nuevo) {
    return (
      <div className="pagina-catalogos pagina-edicion-catalogo">
        <CabeceraCatalogo
          activa="proveedores"
          paso={editando ? 'Editar' : 'Nuevo'}
          titulo={editando?.nombre ?? 'Nuevo proveedor'}
          descripcion={editando ? [editando.codigo, editando.zona].filter(Boolean).join(' · ') : 'Quién entrega en planta: productores de soya, proveedores de aditivos y otros.'}
          acciones={<Link className="boton secundario" href={enlace({})}><IconoTrazo d={ICONO_VOLVER} />Volver a la lista</Link>}
        />
        <div id="proveedor-form">
          <FormularioCatalogo key={editando?.id ?? 'nuevo'} accion={guardarProveedor.bind(null, editando?.id ?? null)}
            boton={editando ? 'Guardar cambios' : 'Agregar proveedor'} cancelar={enlace({})} lateral={RESUMEN}>
            {campos(editando)}
          </FormularioCatalogo>
        </div>
      </div>
    );
  }

  return (
    <div className="pagina-catalogos">
      <CabeceraCatalogo
        activa="proveedores"
        titulo={TITULO}
        descripcion={DESCRIPCION}
        acciones={edita ? <Link className="boton" href={enlace({ nuevo: '1' })}><IconoTrazo d={ICONO_MAS} />Nuevo proveedor</Link> : undefined}
      />
      {!edita && <p className="ayuda">Los proveedores los editan administración, gerencia y producción.</p>}
      {sp.guardado && <div role="status" className="mensaje-ok">Cambios guardados.</div>}
      <div className="proveedores-planta">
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
          </FiltrosAutomaticos>
          {proveedores.length === 0 ? (
            <p className="vacio-pedidos">Todavía no hay proveedores.{edita ? ' Agregue el primero con «Nuevo proveedor».' : ''}</p>
          ) : visibles.length === 0 ? (
            <p className="vacio-pedidos">Ningún proveedor coincide. <Link href={URL}>Ver todos</Link></p>
          ) : (
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
              <thead><tr><th>Proveedor</th><th>Qué entrega</th><th>CI o NIT</th><th>Zona</th><th>Estado</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
              <tbody>{visibles.map((p) => (
                <tr key={p.id} className={p.activo ? undefined : 'inactivo'}>
                  <td><strong>{p.nombre}</strong><div className="ayuda-campo">{[p.codigo, p.telefono ?? p.correo].filter(Boolean).join(' · ')}</div></td>
                  <td data-etiqueta="Qué entrega"><span className="chips-tipos">{p.tipos.map((id) => tipoPorId.get(id)).filter(Boolean).map((t) => (
                    <span key={t!.id} className={`rp-pildora ${claseTipo(t)}`}>{t!.nombre}</span>
                  ))}</span></td>
                  <td data-etiqueta="CI o NIT">{p.documento ?? '—'}</td>
                  <td data-etiqueta="Zona">{[p.zona, conMunicipio ? p.municipio : null].filter(Boolean).join(' · ') || '—'}</td>
                  <td data-etiqueta="Estado"><span className={`etiqueta ${p.activo ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{p.activo ? 'Activo' : 'Inactivo'}</span></td>
                  {edita && <td className="acciones-tarifa"><Link href={enlace({ editar: p.id })} className="boton secundario boton-chico" aria-label={`Editar ${p.nombre}`}>Editar</Link></td>}
                </tr>
              ))}</tbody>
            </table></div>
          )}
          {proveedores.length > 0 && <p className="pie-lista-catalogo">{visibles.length === proveedores.length ? `${proveedores.length} proveedores` : `${visibles.length} de ${proveedores.length} proveedores`}</p>}
        </section>

        <aside className="tarjeta tarjeta-tipos-proveedor" aria-labelledby="titulo-tipos-proveedor">
          <div className="cabeza-tipos-proveedor">
            <h2 id="titulo-tipos-proveedor">Tipos de proveedor</h2>
            {edita && !tipoNuevo && <Link href={enlace({ tipo_nuevo: '1' }) + '#tipo-form'} className="boton secundario boton-chico"><IconoTrazo d={ICONO_MAS} tamano={14} />Agregar tipo</Link>}
          </div>
          <p className="ayuda-campo">Cada tipo dice qué recibe la planta. La recepción ofrece solo los proveedores del tipo que corresponde.</p>
          <ul className="lista-tipos-proveedor">
            {tipos.map((t) => (
              t.id === tipoEditando?.id ? (
                <li key={t.id} id="tipo-form" className="tipo-proveedor-form">
                  <span className="titulo-tipo-form">Editar tipo</span>
                  <FormularioCatalogo accion={guardarPlanta.bind(null, 'tipos', t.id)} boton="Guardar" cancelar={enlace({})}>{camposTipo(t)}</FormularioCatalogo>
                </li>
              ) : (
                <li key={t.id} className={t.activo ? undefined : 'inactivo'}>
                  <span className={`punto-tipo ${claseTipo(t)}`} aria-hidden="true" />
                  <span className="texto-tipo"><strong>{t.nombre}</strong><small>{RECEPCION_TIPO[t.recepcion]}{t.activo ? '' : ' · inactivo'}</small></span>
                  {edita && <Link href={enlace({ tipo_editar: t.id }) + '#tipo-form'} aria-label={`Editar tipo ${t.nombre}`}>Editar</Link>}
                </li>
              )
            ))}
          </ul>
          {tipoNuevo && (
            <div id="tipo-form" className="tipo-proveedor-form">
              <span className="titulo-tipo-form">Nuevo tipo</span>
              <FormularioCatalogo accion={guardarPlanta.bind(null, 'tipos', null)} boton="Agregar tipo" cancelar={enlace({})}>{camposTipo()}</FormularioCatalogo>
            </div>
          )}
        </aside>
      </div>
    </div>
  );
}
