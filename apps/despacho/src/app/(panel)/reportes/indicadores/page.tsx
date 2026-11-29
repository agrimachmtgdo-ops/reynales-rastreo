import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarMetas } from '@/lib/metasServidor';
import { INDICADORES } from '@/lib/indicadores';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarMetas } from './acciones';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

/** Diccionario de indicadores y metas editables (las metas, solo el administrador). */
export default async function PaginaIndicadores() {
  const supabase = await crearClienteServidor();
  const [{ metas, editables }, { data: permisos }] = await Promise.all([cargarMetas(), consultarPermisos(supabase)]);
  const esAdmin = permisos.esAdmin;
  const pct = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;

  return (
    <>
      <NavReportes activa="indicadores" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} />
      <section className="tarjeta">
        <h1 style={{ marginTop: 0 }}>Indicadores y metas</h1>
        <p className="ayuda">
          Una sola definición para cada cifra de los reportes. Con menos de {MINIMO_REPRESENTATIVO} envíos en el período, los porcentajes
          pueden cambiar mucho con cada envío: el Centro de reportes lo avisa.
        </p>
        <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-indicadores">
          <thead><tr><th>Indicador</th><th>Qué mide</th><th>Cómo se calcula</th><th>Dónde se ve</th><th className="numero">Meta</th></tr></thead>
          <tbody>{INDICADORES.map((i) => (
            <tr key={i.id} id={i.id}>
              <td><strong>{i.nombre}</strong></td>
              <td data-etiqueta="Qué mide">{i.definicion}</td>
              <td data-etiqueta="Cómo se calcula">{i.calculo}</td>
              <td data-etiqueta="Dónde se ve">{i.donde}</td>
              <td data-etiqueta="Meta" className="numero">{i.meta ? pct(metas[i.meta]) : '—'}</td>
            </tr>
          ))}</tbody>
        </table></div>
      </section>

      {esAdmin && (
        <section className="tarjeta no-imprimir">
          <h2 style={{ marginTop: 0 }}>Cambiar las metas</h2>
          {editables ? (
            <FormularioAccion accion={fijarMetas} boton="Guardar metas">
              <div className="rejilla">
                <label>OTIF (%)<input name="otif" inputMode="decimal" defaultValue={metas.otif_pct} required /></label>
                <label>Puntualidad (%)<input name="puntualidad" inputMode="decimal" defaultValue={metas.puntualidad_pct} required /></label>
                <label>Expedientes completos (%)<input name="expedientes" inputMode="decimal" defaultValue={metas.expedientes_pct} required /></label>
                <label>Señal GPS por viaje (%)<input name="senal" inputMode="decimal" defaultValue={metas.senal_pct} required /></label>
              </div>
              <p className="ayuda">Entre 50 y 100 %. El cambio se aplica a todos los reportes, también a los meses pasados.</p>
            </FormularioAccion>
          ) : (
            <p className="mensaje-error">Falta aplicar la migración de metas en Supabase; mientras tanto se usan las metas de siempre.</p>
          )}
        </section>
      )}
    </>
  );
}
