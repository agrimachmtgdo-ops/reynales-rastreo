import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { NOMBRE_MOMENTO, textoLimite, type Momento, type Parametro } from '@/lib/calidad';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { alternarParametro, guardarParametro } from '../acciones';

export const dynamic = 'force-dynamic';

const num = (n: number | null) => (n == null ? '' : String(n).replace('.', ','));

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
        <span>Fuera de límite retiene el lote<span className="ayuda-campo">Ej. insectos vivos o semillas tóxicas. Si no se marca, solo pide el motivo para liberar.</span></span>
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
    supabase.from('productos').select('id, nombre, control_rojo_fenol, control_fisico').eq('activo', true).order('nombre'),
  ]);
  const lista = productos ?? [];
  const elegido = lista.find((p) => p.id === producto) ?? lista[0];
  const { data: params } = elegido
    ? await supabase.from('parametros_analisis').select('*').eq('producto_id', elegido.id).order('orden').order('nombre')
    : { data: [] };
  const parametros = (params ?? []) as Parametro[];
  const edita = permisos.editaOperacion;
  const momentos: Momento[] = elegido?.control_fisico ? ['planta', 'laboratorio'] : ['laboratorio', 'planta'];

  return (
    <section className="tarjeta pagina-plantillas">
      <p className="migas"><Link href="/lotes">Lotes</Link> / Plantillas de análisis</p>
      <h1>Plantillas de análisis</h1>
      <p>Lo que se anota de cada producto en el control en planta y en el certificado del laboratorio. Los valores fuera de límite se marcan en rojo.
        {!edita && ' Solo logística o el administrador cambian las plantillas.'}</p>

      {lista.length > 1 && (
        <nav className="pastillas" aria-label="Producto">
          {lista.map((p) => (
            <Link key={p.id} href={`/lotes/plantillas?producto=${p.id}`} className={`pastilla ${p.id === elegido?.id ? 'activa' : ''}`} aria-current={p.id === elegido?.id ? 'page' : undefined}>
              {p.nombre}
            </Link>
          ))}
        </nav>
      )}

      {elegido && (
        <p className="detalle">
          Controles en planta de {elegido.nombre}: {[elegido.control_rojo_fenol && 'rojo fenol', elegido.control_fisico && 'control físico con foto'].filter(Boolean).join(' y ') || 'ninguno'}.{' '}
          <Link href="/catalogos?pestana=productos">Cambiar en Catálogos → Productos</Link>
        </p>
      )}

      {elegido && momentos.map((m) => {
        const deMomento = parametros.filter((p) => p.momento === m);
        return (
          <section key={m} className="seccion-calidad">
            <h2>{NOMBRE_MOMENTO[m]}</h2>
            {deMomento.length === 0 ? <p className="detalle">Sin parámetros.</p> : (
              <div className="tabla-desplazable">
                <table className="tabla-tarjetas tabla-pedidos">
                  <thead><tr><th>Parámetro</th><th>Límite</th><th>Regla</th>{edita && <th />}</tr></thead>
                  <tbody>
                    {deMomento.map((p) => (
                      <tr key={p.id} className={p.activo ? undefined : 'inactivo'}>
                        <td data-etiqueta="Parámetro"><strong>{p.nombre}</strong>{!p.activo && <div className="detalle">Quitado de la plantilla</div>}</td>
                        <td data-etiqueta="Límite">{textoLimite(p)}</td>
                        <td data-etiqueta="Regla">{[p.obligatorio && 'Obligatorio', p.retiene && 'Retiene el lote'].filter(Boolean).join(' · ') || '—'}</td>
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
                    ))}
                  </tbody>
                </table>
              </div>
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
  );
}
