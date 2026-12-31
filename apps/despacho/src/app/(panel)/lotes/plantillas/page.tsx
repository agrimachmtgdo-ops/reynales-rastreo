import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { NOMBRE_MOMENTO, textoLimite, type Momento, type Parametro } from '@/lib/calidad';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { contextoAnalisis } from '@/lib/analisisServidor';
import { alternarParametro, guardarParametro } from '../acciones';

export const dynamic = 'force-dynamic';

const num = (n: number | null) => (n == null ? '' : String(n).replace('.', ','));

/** Un número sin mínimo ni máximo, o un Sí / No sin valor correcto, solo se anota: nunca queda fuera de límite. */
const tieneLimite = (p: Parametro) => (p.tipo === 'si_no' ? p.aceptado != null : p.minimo != null || p.maximo != null);

/** Campos de un parámetro (agregar y editar). */
function CamposParametro({ p, momento }: { p?: Parametro; momento: Momento }) {
  return (
    <>
      <div className="rejilla rejilla-2">
        <label>Nombre <Req /><input name="nombre" required maxLength={80} defaultValue={p?.nombre} placeholder="Ej. Humedad" /></label>
        <label>Momento
          <select name="momento" defaultValue={p?.momento ?? momento}>
            <option value="planta">Control en planta</option>
            <option value="laboratorio">Laboratorio</option>
          </select>
        </label>
        <label>Tipo
          <select name="tipo" defaultValue={p?.tipo ?? 'numero'}>
            <option value="numero">Número</option>
            <option value="si_no">Sí / No</option>
          </select>
        </label>
        <label>Unidad <input name="unidad" maxLength={20} defaultValue={p?.unidad ?? ''} placeholder="Ej. %, ppb, ΔpH" /></label>
        <label>Mínimo <input name="minimo" inputMode="decimal" defaultValue={num(p?.minimo ?? null)} placeholder="Vacío: sin mínimo" /></label>
        <label>Máximo <input name="maximo" inputMode="decimal" defaultValue={num(p?.maximo ?? null)} placeholder="Vacío: sin máximo" /></label>
        <label>Si es Sí / No, el valor correcto
          <select name="aceptado" defaultValue={p?.aceptado == null ? '' : p.aceptado ? 'si' : 'no'}>
            <option value="">Informativo</option>
            <option value="si">Sí</option>
            <option value="no">No</option>
          </select>
        </label>
        <label>Orden <input name="orden" type="number" min={0} max={999} defaultValue={p?.orden ?? 0} /></label>
      </div>
      <label>Referencia <input name="referencia" maxLength={200} defaultValue={p?.referencia ?? ''} placeholder="Ej. USDA grado 1 · Codex" /></label>
      <label className="casilla casilla-secundaria">
        <input type="checkbox" name="obligatorio" defaultChecked={p?.obligatorio ?? false} />
        <span>Obligatorio<span className="ayuda-campo">No se puede guardar el control o el certificado sin este valor.</span></span>
      </label>
      <label className="casilla casilla-secundaria">
        <input type="checkbox" name="retiene" defaultChecked={p?.retiene ?? false} />
        <span>Rechazo: fuera de límite retiene el lote<span className="ayuda-campo">Ej. humedad, aflatoxinas o insectos vivos. Si no se marca es «evaluación»: se libera escribiendo el motivo.</span></span>
      </label>
    </>
  );
}

/** Plantillas de análisis por producto (Fase B2): qué se mide en planta y en el laboratorio, y sus límites. */
export default async function PlantillasAnalisis({ searchParams }: { searchParams: Promise<{ producto?: string }> }) {
  const { producto } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: productos }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('productos').select('id, nombre, control_rojo_fenol, control_fisico, producto_base_id').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
  ]);
  const lista = productos ?? [];
  const pedido = lista.find((p) => p.id === producto) ?? lista.find((p) => !p.producto_base_id) ?? lista[0];
  // Las variantes (C-1, C-2…) no tienen plantilla propia: usan la de su producto base.
  const elegido = (pedido?.producto_base_id && lista.find((p) => p.id === pedido.producto_base_id)) || pedido;
  const variante = pedido && pedido.id !== elegido?.id ? pedido : null;
  const variantes = lista.filter((p) => p.producto_base_id && p.producto_base_id === elegido?.id);
  // Las pastillas muestran solo los productos con plantilla propia; las clases se listan en el aviso.
  const principales = lista.filter((p) => !p.producto_base_id);
  const clasesDe = (id: string) => lista.filter((p) => p.producto_base_id === id).length;
  const { data: params } = elegido
    ? await supabase.from('parametros_analisis').select('*').eq('producto_id', elegido.id).order('orden').order('nombre')
    : { data: [] };
  const parametros = (params ?? []) as Parametro[];
  // Con las fichas técnicas instaladas los límites se cambian allí, con simulación, validación y aprobación.
  const { hay: enFichas } = await contextoAnalisis();
  const edita = permisos.editaOperacion && !enFichas;
  const momentos: Momento[] = elegido?.control_fisico ? ['planta', 'laboratorio'] : ['laboratorio', 'planta'];

  return (
    <>
    <AvisoLectura />
    <section className="tarjeta pagina-plantillas">
      <p className="migas"><Link href="/lotes">Lotes</Link> / Plantillas de análisis</p>
      <h1>Plantillas de análisis</h1>
      <p>Lo que se anota de cada producto en el control en planta y en el certificado del laboratorio. Los valores fuera de límite se marcan en rojo.
        Solo productos terminados: los aditivos (expeller de maní, porotos, sésamo) no llevan parámetros; se liberan con su certificado.
        {!edita && !enFichas && ' Solo logística o el administrador cambian las plantillas.'}</p>

      {enFichas && <p className="mensaje-aviso">Los límites se cambian en Fichas técnicas, con simulación, validación de Calidad y aprobación de Gerencia. <Link href={`/calidad/fichas${elegido ? `?producto=${elegido.id}` : ''}`}>Abrir la ficha técnica ›</Link></p>}

      {principales.length > 1 && (
        <nav className="pastillas" aria-label="Producto">
          {principales.map((p) => (
            <Link key={p.id} href={`/lotes/plantillas?producto=${p.id}`} className={`pastilla ${p.id === elegido?.id ? 'activa' : ''}`} aria-current={p.id === elegido?.id ? 'page' : undefined}>
              {p.nombre}{clasesDe(p.id) > 0 ? ` (${clasesDe(p.id)} clases)` : ''}
            </Link>
          ))}
        </nav>
      )}

      {elegido && variantes.length > 0 && (
        <div className="aviso-plantilla" role="note">
          <strong>Una sola plantilla para {elegido.nombre} y sus {variantes.length} clases.</strong>{' '}
          Los lotes de estas clases se analizan con ella; un cambio aquí vale para todas:
          <span className="clases-plantilla">
            {variantes.map((v) => <span key={v.id} className={v.id === variante?.id ? 'elegida' : undefined}>{v.nombre.replace(elegido.nombre, '').trim() || v.nombre}</span>)}
          </span>
        </div>
      )}

      <p className="leyenda-reglas">
        <span><span className="etiqueta-estado pendiente">Rechazo</span> fuera de límite retiene el lote y no se puede liberar.</span>
        <span><span className="etiqueta-estado alerta">Evaluación</span> se puede liberar escribiendo el motivo.</span>
      </p>

      {elegido && (
        <p className="detalle">
          Controles en planta de {elegido.nombre}: {[elegido.control_rojo_fenol && 'rojo fenol', elegido.control_fisico && 'control físico'].filter(Boolean).join(' y ') || 'ninguno'}.{' '}
          <Link href="/catalogos?pestana=productos">Cambiar en Catálogos → Productos</Link>
        </p>
      )}

      {elegido && momentos.map((m) => {
        const deMomento = parametros.filter((p) => p.momento === m);
        const activos = deMomento.filter((p) => p.activo);
        const inactivos = deMomento.filter((p) => !p.activo);
        const filas = (ps: Parametro[]) => ps.map((p) => (
          <tr key={p.id} className={p.activo ? undefined : 'inactivo'}>
            <td data-etiqueta="Parámetro"><strong>{p.nombre}</strong>{p.referencia && tieneLimite(p) && <div className="detalle">{p.referencia}</div>}</td>
            <td data-etiqueta="Límite">
              {tieneLimite(p) ? textoLimite({ ...p, referencia: null }) : (
                <div className="limite-pendiente"><span className="etiqueta-estado alerta">Sin límite cargado</span>{p.referencia && <span className="detalle">{p.referencia}</span>}</div>
              )}
            </td>
            <td data-etiqueta="Si no cumple">
              {!tieneLimite(p) ? <span className="etiqueta-estado gris">Informativo</span>
                : p.retiene ? <span className="etiqueta-estado pendiente">Rechazo</span> : <span className="etiqueta-estado alerta">Evaluación</span>}
              {p.obligatorio && <div className="detalle">Obligatorio</div>}
            </td>
            {edita && (
              <td data-etiqueta="Acciones" className="no-imprimir">
                <details className="agregar">
                  <summary>Editar</summary>
                  <FormularioAccion accion={guardarParametro.bind(null, p.id, elegido.id)} boton="Guardar" cancelar clase="form-ajuste">
                    <CamposParametro p={p} momento={m} />
                  </FormularioAccion>
                </details>
                <FormularioAccion accion={alternarParametro.bind(null, p.id, !p.activo)} boton={p.activo ? 'Quitar' : 'Activar'} claseBoton="boton secundario"
                  confirmar={p.activo ? `¿Quitar «${p.nombre}» de la plantilla? Los análisis anteriores lo siguen mostrando.` : undefined}>
                  <></>
                </FormularioAccion>
              </td>
            )}
          </tr>
        ));
        const tabla = (ps: Parametro[]) => (
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas tabla-pedidos">
              <thead><tr><th>Parámetro</th><th>Límite</th><th>Si no cumple</th>{edita && <th />}</tr></thead>
              <tbody>{filas(ps)}</tbody>
            </table>
          </div>
        );
        const sinLimite = activos.filter((p) => !tieneLimite(p));
        return (
          <section key={m} className="seccion-calidad">
            <h2>{NOMBRE_MOMENTO[m]} <span className="detalle">· {activos.length} {activos.length === 1 ? 'parámetro' : 'parámetros'}</span></h2>
            {sinLimite.length > 0 && (
              <p className="aviso-sin-limite" role="note">
                <strong>{sinLimite.length === 1 ? '1 parámetro no tiene' : `${sinLimite.length} parámetros no tienen`} mínimo ni máximo</strong> ({sinLimite.map((p) => p.nombre).join(', ')}):
                se anotan, pero nunca se marcan fuera de límite ni retienen el lote. Cargue el límite con «Editar».
              </p>
            )}
            {activos.length === 0 ? <p className="detalle">Sin parámetros.</p> : tabla(activos)}
            {inactivos.length > 0 && (
              <details className="agregar">
                <summary>Quitados de la plantilla ({inactivos.length})</summary>
                {tabla(inactivos)}
              </details>
            )}
          </section>
        );
      })}

      {elegido && edita && (
        <details className="agregar no-imprimir">
          <summary>Agregar parámetro a {elegido.nombre}</summary>
          <FormularioAccion accion={guardarParametro.bind(null, null, elegido.id)} boton="Agregar" cancelar clase="form-ajuste">
            <CamposParametro momento={elegido.control_fisico ? "planta" : "laboratorio"} />
          </FormularioAccion>
        </details>
      )}
    </section>
    </>
  );
}
