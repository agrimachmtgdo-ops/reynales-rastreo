import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import type { FilaCentro } from '@/lib/centroControl';
import EnVivoExtrusoras from './EnVivoExtrusoras';
import TarjetasExtrusoras, { type FilaEnVivo } from './TarjetasExtrusoras';

export const dynamic = 'force-dynamic';

/**
 * Producción → Centro de control (INDREY IoT · E1). Una tarjeta por extrusora con su ESP32: estado en vivo
 * (Operando / Detenida / Falla / Sin conexión), tiempo en ese estado y horas de marcha de hoy en hh:mm:ss en vivo, y horómetro.
 * Potencia, carga, temperatura y variador muestran «—» hasta E2 y E3. Solo lectura: no controla los motores.
 */
export default async function PaginaCentroControl() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('iot_centro_control'),
  ]);
  if (!(permisos.veBalance || permisos.operaPlanta)) redirect('/produccion/turnos');
  const ahora = Date.now();
  const filas = await conReloj(supabase, (data ?? []) as FilaCentro[], ahora);

  return (
    <section className="rp-pagina cc-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion/turnos">Producción</Link> › <span>Centro de control</span></p>
          <h1>Centro de control</h1>
          <p className="rp-bajada">Estado de las extrusoras en vivo · se actualiza solo</p>
        </div>
        <div className="rp-acciones">
          <EnVivoExtrusoras />
          {permisos.esAdmin && <Link className="boton secundario" href="/produccion/centro-control/dispositivos">Dispositivos</Link>}
        </div>
      </div>

      {error ? (
        <div className="mensaje-error">No se pudo leer el estado de las extrusoras: {error.message}</div>
      ) : filas.length === 0 ? (
        <div className="vacio-catalogo">
          Todavía no hay ninguna extrusora con su ESP32 dado de alta.
          {permisos.esAdmin && <> Dé de alta el primero en <Link href="/produccion/centro-control/dispositivos">Dispositivos</Link>.</>}
        </div>
      ) : (
        <TarjetasExtrusoras filas={filas} leidoMs={ahora} />
      )}
    </section>
  );
}

/** Inicio del día de hoy en La Paz (UTC−4, sin horario de verano) como ISO UTC. */
function inicioDiaLaPaz(ahoraMs: number): string {
  const laPaz = new Date(ahoraMs - 4 * 3_600_000);
  return new Date(Date.UTC(laPaz.getUTCFullYear(), laPaz.getUTCMonth(), laPaz.getUTCDate()) + 4 * 3_600_000).toISOString();
}

/**
 * Segundos exactos para el reloj en vivo, en el instante de la lectura: en el estado actual (desde estado_desde) y de
 * marcha hoy (horómetro de la última lectura menos el primero de hoy, más lo que lleva operando desde esa lectura).
 * Si falta el horómetro, se queda con horas_hoy de la base.
 */
async function conReloj(
  supabase: Awaited<ReturnType<typeof crearClienteServidor>>,
  filas: FilaCentro[],
  ahora: number,
): Promise<FilaEnVivo[]> {
  const desde = inicioDiaLaPaz(ahora);
  return Promise.all(filas.map(async (f) => {
    const enEstadoS = f.estado_desde ? Math.max(0, (ahora - Date.parse(f.estado_desde)) / 1000) : null;
    let marchaHoyS: number | null = null;
    if (f.captured_at) {
      const [{ data: ultimo }, { data: primero }] = await Promise.all([
        supabase.from('iot_latest_state').select('run_seconds_total').eq('equipo_id', f.equipo_id).maybeSingle(),
        supabase.from('iot_telemetry_raw').select('run_seconds_total').eq('equipo_id', f.equipo_id)
          .gte('captured_at', desde).not('run_seconds_total', 'is', null).order('captured_at').limit(1).maybeSingle(),
      ]);
      const total = ultimo?.run_seconds_total as number | null | undefined;
      const inicio = primero?.run_seconds_total as number | null | undefined;
      if (total != null && inicio != null && total >= inicio) {
        const despues = f.state === 'RUNNING' ? Math.max(0, (ahora - Date.parse(f.captured_at)) / 1000) : 0;
        marchaHoyS = total - inicio + despues;
      }
    }
    return { ...f, enEstadoS, marchaHoyS };
  }));
}
