import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_ASIGNACION_EN_VIVO } from '@/lib/consultas';
import type { AsignacionEnVivo } from '@/lib/tipos';
import TableroEnVivo from '@/componentes/TableroEnVivo';
import FormularioAccion from '@/componentes/FormularioAccion';
import { MINUTOS_DETENIDO, MINUTOS_SIN_CONTACTO } from '@/lib/tipos';
import { CLAVE_MAPA_GOOGLE, type RutaMision } from '@/lib/mapa-google';
import { fijarHorasSinContacto, fijarMinutosDetenido } from './misiones/acciones';
import { consultarPermisos } from '@/lib/permisosServidor';
import { conBloqueos, conDesvios } from '@/lib/desvios';
import AvisoPrecios from '@/componentes/AvisoPrecios';
import { avisosPrecio, type PrecioRef } from '@/lib/precios';
import { hoyLaPaz } from '@/lib/cotizaciones';
import Link from 'next/link';
import { horasEntre, textoCausa, textoHoras } from '@/lib/bloqueos';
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

  if (error) return <div className="mensaje-error">No se pudo cargar el tablero: {error.message}</div>;
  const iniciales = await conBloqueos(supabase, await conDesvios(supabase, (data ?? []) as unknown as AsignacionEnVivo[]));
  // Bloqueos de ruta activos (M3c). Si la migración aún no está, no se muestra nada.
  const { data: bloqueosActivos } = await supabase.from('bloqueos').select('id, lugar, causa, inicio').is('fin', null).order('inicio');
  const detenidosPorBloqueo = new Map<string, number>();
  for (const a of iniciales) {
    if (a.bloqueo_id) detenidosPorBloqueo.set(a.bloqueo_id, (detenidosPorBloqueo.get(a.bloqueo_id) ?? 0) + 1);
  }

  // Precios que vencen sin reemplazo y propuestas por aprobar: solo para quien fija precios.
  let avisoPrecios: React.ReactNode = null;
  if (permisos.autorizaPrecios) {
    const [{ data: prec }, { data: prods }, { count }] = await Promise.all([
      supabase.from('precios_referencia').select('id, producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_en, creado_por'),
      supabase.from('productos').select('id, nombre').eq('activo', true).eq('tipo_material', 'terminado'),
      // Si la migración de propuestas aún no está aplicada, count llega vacío y el aviso sale sin propuestas.
      supabase.from('precios_propuestas').select('id', { count: 'exact', head: true }).eq('estado', 'pendiente'),
    ]);
    const nombres = new Map(((prods ?? []) as { id: string; nombre: string }[]).map((p) => [p.id, p.nombre]));
    const avisos = avisosPrecio(((prec ?? []) as PrecioRef[]).filter((p) => nombres.has(p.producto_id)), hoyLaPaz());
    avisoPrecios = <AvisoPrecios avisos={avisos} nombres={nombres} porAprobar={count ?? 0} accion="Cargar precio" tablero />;
  }

  return (
    <>
      {avisoPrecios}
      {(bloqueosActivos ?? []).length > 0 && (
        <div className="franja-bloqueos" role="status">
          {(bloqueosActivos ?? []).map((b) => {
            const n = detenidosPorBloqueo.get(b.id) ?? 0;
            return (
              <span key={b.id}>
                <strong>Bloqueo en {b.lugar}</strong> · {textoCausa(b.causa)} · hace {textoHoras(horasEntre(b.inicio, null))} · {n === 1 ? '1 camión detenido' : `${n} camiones detenidos`}
              </span>
            );
          })}
          <Link className="boton secundario" href="/misiones/bloqueos">Ver bloqueos</Link>
        </div>
      )}
      <TableroEnVivo iniciales={iniciales} minDetenido={minDetenido} rutasIniciales={rutas} minSinContacto={minSinContacto} veAlertaRoja={permisos.veCostos}
        llegadaInicial={(llegada as DatosLlegadaConsulta | null) ?? null} />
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
