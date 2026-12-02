import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { PRESENTACIONES, presentacionSugerida } from '@/lib/lotes';
import { etiquetaProducto, type Producto } from '@/lib/productos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { registrarLote } from '../acciones';

export const dynamic = 'force-dynamic';

/** Registrar un lote producido (pensado para el celular de planta). */
export default async function NuevoLote({ searchParams }: { searchParams: Promise<{ producto?: string; inicial?: string }> }) {
  const { producto: elegido, inicial } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: productos }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('productos').select('id, nombre, codigo, presentacion, activo, vida_util_dias').eq('activo', true).order('nombre'),
  ]);
  const lista = (productos ?? []) as (Producto & { vida_util_dias: number | null })[];
  const actual = lista.find((p) => p.id === elegido) ?? (lista.length === 1 ? lista[0] : undefined);
  const pres = presentacionSugerida(actual?.presentacion) ?? 'saco_50';
  const hoy = hoyBolivia();

  if (!permisos.registraLotes) {
    return (
      <section className="tarjeta">
        <h1>Nuevo lote</h1>
        <p>Registran lotes los perfiles Producción, Almacén, Logística y el administrador. Pídale a un administrador que le agregue el perfil.</p>
        <Link href="/lotes" className="boton secundario">Volver al inventario</Link>
      </section>
    );
  }

  return (
    <section className="tarjeta pagina-lote-nuevo">
      <p className="migas"><Link href="/lotes">Lotes</Link> / Nuevo lote</p>
      <h1>Nuevo lote</h1>
      <p className="ayuda">Queda «En producción» hasta que calidad lo libere. Si es un lote que ya estaba en bodega el día de arranque, marque «Inventario inicial»: entra liberado.</p>
      <FormularioAccion accion={registrarLote} boton="Guardar lote" clase="form-secciones form-lote">
        <fieldset className="seccion-form">
          <div className="seccion-titulo"><legend>Lote</legend><p>Qué se produjo y cuándo.</p></div>
          <div className="seccion-campos rejilla rejilla-2">
            <label><span className="etiqueta-campo">Producto <Req /></span>
              <select name="producto_id" required defaultValue={actual?.id ?? ''}>
                <option value="" disabled>Seleccione…</option>
                {lista.map((p) => <option key={p.id} value={p.id}>{etiquetaProducto(p)}</option>)}
              </select>
              <span className="ayuda-campo">
                {actual?.vida_util_dias ? `Vence a los ${actual.vida_util_dias} días de producido.` : <>La vida útil se fija en <Link href="/catalogos?pestana=productos">Catálogos → Productos</Link>.</>}
              </span>
            </label>
            <label><span className="etiqueta-campo">Fecha de producción <Req /></span>
              <input name="fecha_produccion" type="date" required max={hoy} defaultValue={hoy} />
            </label>
            <label><span className="etiqueta-campo">N.º de lote</span>
              <input name="codigo" maxLength={40} autoComplete="off" placeholder="Automático (ej. HI-0112-01)" style={{ textTransform: 'uppercase' }} />
              <span className="ayuda-campo">Déjelo vacío y el sistema pone el siguiente número del día.</span>
            </label>
            <label><span className="etiqueta-campo">Nave o ubicación</span>
              <input name="nave" maxLength={40} placeholder="Ej. Nave 1" />
            </label>
          </div>
        </fieldset>
        <fieldset className="seccion-form">
          <div className="seccion-titulo"><legend>Cantidad</legend><p>En sacos o big bags; en granel, en kg.</p></div>
          <div className="seccion-campos">
            <div className="grupo-pastillas" role="radiogroup" aria-label="Presentación">
              <span className="etiqueta-campo">Presentación <Req /></span>
              <div className="pastillas">
                {PRESENTACIONES.map((p) => (
                  <label key={p.id} className="pastilla">
                    <input type="radio" name="presentacion" value={p.id} defaultChecked={p.id === pres} required /><span>{p.nombre}</span>
                  </label>
                ))}
              </div>
            </div>
            <label><span className="etiqueta-campo">Cantidad producida <Req /></span>
              <input name="cantidad" inputMode="decimal" required placeholder="Ej. 580" autoComplete="off" />
              <span className="ayuda-campo">Sacos o big bags enteros. En granel escriba los kg (ej. 32.000).</span>
            </label>
            <label><span className="etiqueta-campo">Observaciones</span>
              <textarea name="observaciones" maxLength={500} rows={2} />
            </label>
            <label className="casilla casilla-secundaria">
              <input type="checkbox" name="inicial" defaultChecked={inicial === '1'} />
              <span>Inventario inicial: el lote ya estaba en bodega y se registra liberado, con su saldo de hoy.</span>
            </label>
          </div>
        </fieldset>
      </FormularioAccion>
    </section>
  );
}
