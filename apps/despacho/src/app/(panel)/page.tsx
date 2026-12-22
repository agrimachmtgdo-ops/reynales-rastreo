import { detalleError, esFuncionFaltante } from '@/lib/errores';
import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_ASIGNACION_EN_VIVO } from '@/lib/consultas';
import type { AsignacionEnVivo } from '@/lib/tipos';
import TableroEnVivo from '@/componentes/TableroEnVivo';
import type { SeguimientoCamion } from '@/lib/seguimiento';
import { MINUTOS_DETENIDO, MINUTOS_SIN_CONTACTO } from '@/lib/tipos';
import { CLAVE_MAPA_GOOGLE, type RutaMision } from '@/lib/mapa-google';
import { consultarPermisos } from '@/lib/permisosServidor';
import { conBloqueos, conDesvios } from '@/lib/desvios';
import { HORAS_BLOQUEO_GESTION } from '@/lib/franjaTablero';
import { anotarFuentes } from '@/lib/fuentesTablero';
import type { DatosLlegadaConsulta } from '@reynales/shared';

export const dynamic = 'force-dynamic';

export default async function PaginaTablero() {
  const supabase = await crearClienteServidor();
  const [{ data: config }, { data: puedeEditar }, { data: permisos }] = await Promise.all([
    supabase.from('configuracion').select('clave, valor').in('clave', ['detenido_minutos', 'sin_contacto_aviso_min', 'sin_contacto_alerta_min', 'bloqueo_aviso_gerencia_h']),
    supabase.rpc('puede_editar'),
    consultarPermisos(supabase),
  ]);
  const valor = (clave: string, defecto: number) => {
    const v = Number(config?.find((c) => c.clave === clave)?.valor);
    return v > 0 ? v : defecto;
  };
  const minDetenido = valor('detenido_minutos', MINUTOS_DETENIDO);
  const horasBloqueo = valor('bloqueo_aviso_gerencia_h', HORAS_BLOQUEO_GESTION);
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
  let rutasBien = true;
  if (CLAVE_MAPA_GOOGLE) {
    const { data: r, error: errRutas } = await supabase.rpc('rutas_en_curso');
    if (r) rutas = r as RutaMision;
    rutasBien = !errRutas;
  }

  // C6: destino, tramo y velocidades de todos los camiones en una sola consulta. Con mapa de Google los km por
  // la ruta vienen de rutas_en_curso; sin él, los mide esta misma consulta (igual que la ficha de la misión).
  const { data: llegada, error: errLlegada } = await supabase.rpc('llegada_estimada_datos', { p_misiones: null, p_con_ruta: !CLAVE_MAPA_GOOGLE });

  // F0-B: por qué no se sabe de cada camión en viaje. Sin la migración, el tablero sigue como antes.
  const { data: seguimiento, error: errSeguimiento } = await supabase.rpc('seguimiento_camiones', { p_mision: null });

  if (error) return <div className="mensaje-error">No se pudo cargar el tablero: {detalleError(error)}</div>;
  const desvios = await conDesvios(supabase, (data ?? []) as unknown as AsignacionEnVivo[]);
  const enBloqueo = await conBloqueos(supabase, desvios.filas);
  const iniciales = enBloqueo.filas;
  // Bloqueos de ruta activos (M3c).
  const { data: bloqueosActivos, error: errBloqueos } = await supabase.from('bloqueos').select('id, lugar, causa, inicio').is('fin', null).order('inicio');
  // Lo que falló se avisa en el tablero: «sin bloqueos» y «no se pudieron leer los bloqueos» no son lo mismo.
  const fuentes = anotarFuentes({}, {
    camiones: true, desvios: !desvios.falla, bloqueos: !enBloqueo.falla && !errBloqueos, rutas: rutasBien, llegada: !errLlegada,
    seguimiento: !errSeguimiento || esFuncionFaltante(errSeguimiento),
  }, new Date().toISOString());

  // Revisión 12-dic-2026: el tablero solo muestra camiones. El aviso de precios sigue en la página de Precios, los
  // bloqueos entran en la franja única y los ajustes de «Detenido» y «Sin contacto» pasaron a /ajustes-tablero.
  return (
    <TableroEnVivo iniciales={iniciales} minDetenido={minDetenido} rutasIniciales={rutas} minSinContacto={minSinContacto} veAlertaRoja={permisos.veCostos}
      llegadaInicial={(llegada as DatosLlegadaConsulta | null) ?? null}
      seguimiento={(seguimiento as SeguimientoCamion[] | null) ?? []}
      bloqueos={(bloqueosActivos ?? []).map((b) => ({ id: b.id, lugar: b.lugar, causa: b.causa, inicio: b.inicio }))}
      horasBloqueo={horasBloqueo}
      fuentesIniciales={fuentes}
      puedeAjustar={puedeEditar === true || permisos.esAdmin} />
  );
}
