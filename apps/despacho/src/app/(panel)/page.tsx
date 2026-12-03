import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_ASIGNACION_EN_VIVO } from '@/lib/consultas';
import type { AsignacionEnVivo } from '@/lib/tipos';
import TableroEnVivo from '@/componentes/TableroEnVivo';
import FormularioAccion from '@/componentes/FormularioAccion';
import { MINUTOS_DETENIDO, MINUTOS_SIN_CONTACTO } from '@/lib/tipos';
import { CLAVE_MAPA_GOOGLE, type RutaMision } from '@/lib/mapa-google';
import { fijarHorasSinContacto, fijarMinutosDetenido } from './misiones/acciones';
import { consultarPermisos } from '@/lib/permisosServidor';
import { conDesvios } from '@/lib/desvios';

export const dynamic = 'force-dynamic';

export default async function PaginaTablero() {
  const supabase = await crearClienteServidor();
  const [{ data: config }, { data: puedeEditar }, { data: permisos }] = await Promise.all([
    supabase.from('configuracion').select('clave, valor').in('clave', ['detenido_minutos', 'sin_contacto_aviso_min', 'sin_contacto_alerta_min']),
    supabase.rpc('puede_editar'),
    consultarPermisos(supabase),
  ]);
  const valor = (clave: string, defecto: number) => {
    const v = Number(config?.find((c) => c.clave === clave)?.valor);
    return v > 0 ? v : defecto;
  };
  const minDetenido = valor('detenido_minutos', MINUTOS_DETENIDO);
  const minSinContacto = {
    aviso: valor('sin_contacto_aviso_min', MINUTOS_SIN_CONTACTO.aviso),
    alerta: valor('sin_contacto_alerta_min', MINUTOS_SIN_CONTACTO.alerta),
  };
  const { data, error } = await supabase
    .from('asignaciones')
    .select(SELECT_ASIGNACION_EN_VIVO)
    .not('etapa', 'in', '(entregado,cancelado)')
    .order('ultima_senal', { ascending: false, nullsFirst: false });

  // Rutas aprobadas de los camiones en curso: solo hacen falta con el mapa de Google.
  let rutas: RutaMision = { rutas: [], avance: [] };
  if (CLAVE_MAPA_GOOGLE) {
    const { data: r } = await supabase.rpc('rutas_en_curso');
    if (r) rutas = r as RutaMision;
  }

  if (error) return <div className="mensaje-error">No se pudo cargar el tablero: {error.message}</div>;
  const iniciales = await conDesvios(supabase, (data ?? []) as unknown as AsignacionEnVivo[]);

  return (
    <>
      <TableroEnVivo iniciales={iniciales} minDetenido={minDetenido} rutasIniciales={rutas} minSinContacto={minSinContacto} veAlertaRoja={permisos.veCostos} />
      {puedeEditar === true && (
        <details className="agregar tarjeta" style={{ marginTop: 16 }}>
          <summary>Ajustar aviso de «Detenido» (ahora: {minDetenido} min)</summary>
          <p className="ayuda">Un camión en ruta que no se mueve más de 300 m durante este tiempo se marca «Detenido». No aplica en frontera.</p>
          <FormularioAccion accion={fijarMinutosDetenido} boton="Guardar">
            <label>Minutos sin moverse<input name="minutos" inputMode="numeric" defaultValue={minDetenido} style={{ maxWidth: 140 }} /></label>
          </FormularioAccion>
        </details>
      )}
      {permisos.esAdmin && (
        <details className="agregar tarjeta" style={{ marginTop: 16 }}>
          <summary>Ajustar avisos de «Sin contacto» (ahora: amarillo a las {minSinContacto.aviso / 60} h, rojo a las {minSinContacto.alerta / 60} h)</summary>
          <p className="ayuda">Tiempo desde el último contacto del teléfono del chofer. En rojo se muestra la franja «Llamar al chofer» y queda una incidencia en el historial del camión.</p>
          <FormularioAccion accion={fijarHorasSinContacto} boton="Guardar">
            <label>Amarillo (horas)<input name="aviso" inputMode="decimal" defaultValue={minSinContacto.aviso / 60} style={{ maxWidth: 140 }} /></label>
            <label>Rojo (horas)<input name="alerta" inputMode="decimal" defaultValue={minSinContacto.alerta / 60} style={{ maxWidth: 140 }} /></label>
          </FormularioAccion>
        </details>
      )}
    </>
  );
}
