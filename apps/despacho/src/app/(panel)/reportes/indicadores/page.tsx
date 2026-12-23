import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarMetas } from '@/lib/metasServidor';
import { INDICADORES } from '@/lib/indicadores';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarMetas, fijarMetasAdopcion, fijarMetasRecepcion } from './acciones';
import { cargarMetasRecepcion } from '@/lib/recepcionesReportesServidor';
import { cargarMetasAdopcion } from '@/lib/adopcionServidor';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

/** Diccionario de indicadores y metas editables (las metas, solo el administrador). */
export default async function PaginaIndicadores() {
  const supabase = await crearClienteServidor();
  const [{ metas, editables }, { data: permisos }, piloto, recepcion] = await Promise.all([cargarMetas(), consultarPermisos(supabase), cargarMetasAdopcion(), cargarMetasRecepcion(supabase)]);
  const esAdmin = permisos.esAdmin;
  const pct = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="indicadores" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} vePlanta={permisos.veReportesPlanta}
        titulo="Indicadores y metas"
        descripcion={<>
          Una sola definición para cada cifra de los reportes. Con menos de {MINIMO_REPRESENTATIVO} envíos en el período, los porcentajes
          pueden cambiar mucho con cada envío: el Centro de reportes lo avisa.
        </>} />
      <section className="tarjeta">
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
            <p className="mensaje-error">Esta función todavía no está habilitada. Avise al administrador del sistema.</p>
          )}
        </section>
      )}

      {esAdmin && (
        <section className="tarjeta no-imprimir">
          <h2 style={{ marginTop: 0 }}>Metas del piloto (Adopción del piloto)</h2>
          {piloto.editables ? (
            <FormularioAccion accion={fijarMetasAdopcion} boton="Guardar metas del piloto">
              <div className="rejilla">
                <label>Viajes por el sistema (%)<input name="viajes" inputMode="decimal" defaultValue={piloto.metas.viajes_pct} required /></label>
                <label>GPS útil (% de viajes)<input name="gps" inputMode="decimal" defaultValue={piloto.metas.gps_pct} required /></label>
                <label>Ticket de balanza (%)<input name="ticket" inputMode="decimal" defaultValue={piloto.metas.ticket_pct} required /></label>
                <label>Prueba de entrega (%)<input name="prueba" inputMode="decimal" defaultValue={piloto.metas.prueba_pct} required /></label>
                <label>Documentos al salir (%)<input name="documentos" inputMode="decimal" defaultValue={piloto.metas.documentos_pct} required /></label>
              </div>
              <p className="ayuda">Entre 50 y 100 %. Un viaje tiene «GPS útil» si alcanza la meta de «Señal GPS por viaje» de arriba ({pct(metas.senal_pct)}).</p>
            </FormularioAccion>
          ) : (
            <p className="mensaje-error">Esta función todavía no está habilitada. Avise al administrador del sistema.</p>
          )}
        </section>
      )}

      {permisos.veReportesPlanta && (
        <section className="tarjeta no-imprimir" id="metas-recepcion">
          <h2 style={{ marginTop: 0 }}>Metas de recepción de planta (Planta · Recepciones)</h2>
          <p className="ayuda">
            Hoy: grado promedio ≥ {recepcion.metas.grado.toLocaleString('es-BO')}, rechazos ≤ {pct(recepcion.metas.rechazos_pct)} de los camiones,
            aceptados con condición ≤ {pct(recepcion.metas.condicion_pct)} y mediana de tiempo en planta ≤ {recepcion.metas.planta_min.toLocaleString('es-BO')} min.
          </p>
          {esAdmin && (recepcion.editables ? (
            <FormularioAccion accion={fijarMetasRecepcion} boton="Guardar metas de recepción">
              <div className="rejilla">
                <label>Grado promedio (mínimo)<input name="grado" inputMode="decimal" defaultValue={recepcion.metas.grado} required /></label>
                <label>Rechazos (máximo, % de camiones)<input name="rechazos" inputMode="decimal" defaultValue={recepcion.metas.rechazos_pct} required /></label>
                <label>Aceptados con condición (máximo, %)<input name="condicion" inputMode="decimal" defaultValue={recepcion.metas.condicion_pct} required /></label>
                <label>Tiempo en planta (mediana máxima, min)<input name="planta" inputMode="decimal" defaultValue={recepcion.metas.planta_min} required /></label>
              </div>
              <p className="ayuda">El grado es 100 × peso líquido ÷ neto (ponderado por kg). Los cambios se aplican también a los períodos pasados.</p>
            </FormularioAccion>
          ) : (
            <p className="mensaje-error">Esta función todavía no está habilitada. Avise al administrador del sistema.</p>
          ))}
        </section>
      )}
    </>
  );
}
