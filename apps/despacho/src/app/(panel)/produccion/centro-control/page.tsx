import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { horaLaPaz, horas, tiempoEnEstado, valor, vistaEstado, type FilaCentro } from '@/lib/centroControl';
import EnVivoExtrusoras from './EnVivoExtrusoras';

export const dynamic = 'force-dynamic';

/**
 * Producción → Centro de control (INDREY IoT · E1). Una tarjeta por extrusora con su ESP32: estado en vivo
 * (Operando / Detenida / Falla / Sin señal), tiempo en ese estado, horas de marcha de hoy y horómetro.
 * Potencia, carga, temperatura y variador muestran «—» hasta E2 y E3. Solo lectura: no controla los motores.
 */
export default async function PaginaCentroControl() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('iot_centro_control'),
  ]);
  if (!(permisos.veBalance || permisos.operaPlanta)) redirect('/produccion/turnos');
  const filas = (data ?? []) as FilaCentro[];
  const ahora = new Date();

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
        <div className="cc-rejilla">
          {filas.map((f) => {
            const v = vistaEstado(f);
            const enEstado = v.clave === 'sin-senal' || v.clave === 'sin-datos' ? null : tiempoEnEstado(f.estado_desde, ahora);
            return (
              <article key={f.equipo_id} className={`rp-tarjeta cc-tarjeta cc-${v.clave}`}>
                <header className="cc-cabeza">
                  <div>
                    <h2>{f.nombre}</h2>
                    <p className="cc-sub">{f.dispositivo}{f.potencia_kw ? ` · motor ${valor(f.potencia_kw, 'kW')}` : ''}</p>
                  </div>
                  <span className={`cc-estado cc-estado-${v.clave}`} role="status">{v.texto}</span>
                </header>
                <p className="cc-desde">
                  {enEstado ? <>{v.texto} hace <strong>{enEstado}</strong></> : v.clave === 'sin-senal' ? <>Última lectura hace {f.edad_s != null ? `${Math.round(f.edad_s)} s` : '—'}</> : 'Esperando la primera lectura del ESP32'}
                </p>
                <dl className="cc-datos">
                  <div><dt>Horas de marcha hoy</dt><dd>{horas(f.horas_hoy)}</dd></div>
                  <div><dt>Horómetro</dt><dd>{horas(f.horas_total)}</dd></div>
                  <div><dt>Corriente</dt><dd>{valor(f.corriente_a, 'A')}</dd></div>
                  <div><dt>Potencia</dt><dd>{valor(f.potencia_actual_kw, 'kW', 1)}</dd></div>
                  <div><dt>Temperatura</dt><dd>{valor(f.temperatura_c, '°C')}</dd></div>
                  <div><dt>Variador alimentador</dt><dd>{valor(f.variador_hz, 'Hz', 1)}</dd></div>
                </dl>
                <p className="cc-pie">Última lectura {horaLaPaz(f.captured_at)} · firmware {f.firmware ?? '—'}{f.corriente_a == null && f.temperatura_c == null ? ' · corriente, potencia y variador llegan en E2; temperatura en E3' : ''}</p>
              </article>
            );
          })}
        </div>
      )}
    </section>
  );
}
