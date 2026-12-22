import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_ASIGNACION_EN_VIVO } from '@/lib/consultas';
import type { AsignacionEnVivo } from '@/lib/tipos';
import TableroEnVivo from '@/componentes/TableroEnVivo';
import type { SeguimientoCamion } from '@/lib/seguimiento';
import { MINUTOS_DETENIDO, MINUTOS_SIN_CONTACTO } from '@/lib/tipos';
import { CLAVE_MAPA_GOOGLE, type RutaMision } from '@/lib/mapa-google';
import { consultarPermisos } from '@/lib/permisosServidor';
import { conBloqueos, conDesvios } from '@/lib/desvios';
import type { DatosLlegadaConsulta } from '@reynales/shared';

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

  // C6: destino, tramo y velocidades de todos los camiones en una sola consulta. Con mapa de Google los km por
  // la ruta vienen de rutas_en_curso; sin él, los mide esta misma consulta (igual que la ficha de la misión).
  // Si la migración aún no está, cada camión muestra «Sin estimación».
  const { data: llegada } = await supabase.rpc('llegada_estimada_datos', { p_misiones: null, p_con_ruta: !CLAVE_MAPA_GOOGLE });

  // F0-B: por qué no se sabe de cada camión en viaje. Sin la migración, el tablero sigue como antes.
  const { data: seguimiento } = await supabase.rpc('seguimiento_camiones', { p_mision: null });

  if (error) return <div className="mensaje-error">No se pudo cargar el tablero: {error.message}</div>;
  const iniciales = await conBloqueos(supabase, await conDesvios(supabase, (data ?? []) as unknown as AsignacionEnVivo[]));
  // Bloqueos de ruta activos (M3c). Si la migración aún no está, no se muestra nada.
  const { data: bloqueosActivos } = await supabase.from('bloqueos').select('id, lugar, causa').is('fin', null).order('inicio');

  // Revisión 12-dic-2026: el tablero solo muestra camiones. El aviso de precios sigue en la página de Precios, los
  // bloqueos entran en la franja única y los ajustes de «Detenido» y «Sin contacto» pasaron a /ajustes-tablero.
  return (
    <TableroEnVivo iniciales={iniciales} minDetenido={minDetenido} rutasIniciales={rutas} minSinContacto={minSinContacto} veAlertaRoja={permisos.veCostos}
      llegadaInicial={(llegada as DatosLlegadaConsulta | null) ?? null}
      seguimiento={(seguimiento as SeguimientoCamion[] | null) ?? []}
      bloqueos={(bloqueosActivos ?? []).map((b) => ({ id: b.id, lugar: b.lugar, causa: b.causa }))}
      puedeAjustar={puedeEditar === true || permisos.esAdmin} />
  );
}
