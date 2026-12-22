import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import CamposFirma from '@/app/planta/CamposFirma';
import { horaBolivia } from '@/lib/turnos';
import { ESTADO_MANT, anchoBarra, avanceTexto, estadoTexto, frecuenciaTexto, type HechoMant, type ParadaPlanificada, type TareaMant } from '@/lib/mantenimiento';
import { guardarTarea, registrarMantenimiento } from './acciones';

export const dynamic = 'force-dynamic';

const fechaCorta = (iso: string) => new Date(iso).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'America/La_Paz' });

/** Campos de una tarea (nueva o editar). */
function CamposTarea({ equipos, t }: { equipos: { id: string; nombre: string; linea: string }[]; t?: TareaMant }) {
  return (
    <div className="mt-campos">
      <label>Equipo
        <select name="equipo_id" required defaultValue={t?.equipo_id ?? ''}>
          <option value="" disabled>— Elija el equipo —</option>
          {equipos.map((e) => <option key={e.id} value={e.id}>{e.linea} · {e.nombre}</option>)}
        </select>
      </label>
      <label>Tarea<input name="nombre" required minLength={3} maxLength={80} defaultValue={t?.nombre} placeholder="Ej. Cambio de dados" /></label>
      <label>Cada (horas de marcha)<input name="cada_horas" inputMode="decimal" defaultValue={t?.cada_horas ?? ''} placeholder="Ej. 300" /></label>
      <label>o cada (días)<input name="cada_dias" inputMode="numeric" defaultValue={t?.cada_dias ?? ''} placeholder="Ej. 30" /></label>
      {t && (
        <label>Estado
          <select name="activo" defaultValue="si"><option value="si">Activa</option><option value="no">Desactivar</option></select>
        </label>
      )}
    </div>
  );
}

/**
 * Producción → Mantenimiento (diseño Subframe «Turnos T3b - mantenimiento preventivo»): tareas por equipo que vencen
 * por horas de marcha o por días, lo que llegue primero. Se registran hechas desde una parada planificada; vencido solo avisa.
 */
export default async function PaginaMantenimiento({ searchParams }: { searchParams: Promise<{ tarea?: string; nueva?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { data: eq }, { data: jef }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('mantenimiento_planta'),
    supabase.from('equipos_planta').select('id, nombre, activo, linea:lineas_planta(nombre)').eq('activo', true).order('nombre'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
  ]);
  if (!permisos.operaPlanta && !permisos.veBalance) redirect('/produccion');
  const cabecera = (vencidas = 0, semana = 0) => (
    <div className="rp-cabecera rp-cabecera-fila">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <span>Mantenimiento</span></p>
        <h1>Mantenimiento preventivo</h1>
        <p className="rp-bajada">Las horas de marcha salen de los turnos de cada línea; en las extrusoras con ESP32, del horómetro del motor. Vence por horas o por días, lo que llegue primero. Lo vencido solo avisa: no bloquea el turno.</p>
      </div>
      <div className="mt-pildoras">
        {vencidas > 0 && <span className="rp-pildora rojo">{vencidas} {vencidas === 1 ? 'vencida' : 'vencidas'}</span>}
        {semana > 0 && <span className="rp-pildora oro">{semana} esta semana</span>}
      </div>
    </div>
  );
  if (error) {
    const falta = error.code === 'PGRST202' || error.code === '42883';
    return <><AvisoLectura /><section className="rp-pagina">{cabecera()}<div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div></section></>;
  }
  const tareas = (data ?? []) as TareaMant[];
  const equipos = ((eq ?? []) as unknown as { id: string; nombre: string; linea: { nombre: string } | null }[])
    .map((e) => ({ id: e.id, nombre: e.nombre, linea: e.linea?.nombre ?? '' }))
    .sort((a, b) => a.linea.localeCompare(b.linea) || a.nombre.localeCompare(b.nombre));
  const jefes = (jef ?? []) as { id: string; nombre: string }[];
  const sel = tareas.find((t) => t.id === sp.tarea) ?? tareas[0];
  const nueva = sp.nueva === '1' && permisos.apruebaTurnos;
  const [{ data: par }, { data: his }] = sel
    ? await Promise.all([
        permisos.operaPlanta ? supabase.rpc('paradas_planificadas_equipo', { p_equipo: sel.equipo_id }) : Promise.resolve({ data: [] }),
        supabase.rpc('historial_mantenimiento', { p_equipo: sel.equipo_id }),
      ])
    : [{ data: [] }, { data: [] }];
  const paradas = (par ?? []) as ParadaPlanificada[];
  const historial = (his ?? []) as HechoMant[];
  const n = (e: string) => tareas.filter((t) => t.estado === e).length;

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera(n('vencida'), n('semana'))}
      <div className="cs-reja mt-reja">
        <div className="tarjeta cs-tarjeta">
          <div className="bl-tabla-cabeza mt-cabeza-tabla">
            <h2>Tareas por equipo</h2>
            {permisos.apruebaTurnos && <Link href="/produccion/mantenimiento?nueva=1" className="boton boton-chico">+ Nueva tarea</Link>}
          </div>
          {nueva && (
            <div className="mt-nueva">
              <FormularioAccion accion={guardarTarea.bind(null, null)} boton="Crear tarea">
                <CamposTarea equipos={equipos} />
              </FormularioAccion>
              {equipos.length === 0 && <p className="ayuda">No hay equipos: créelos en Catálogos → Planta.</p>}
            </div>
          )}
          {tareas.length === 0 ? (
            <p className="vacio-catalogo">Todavía no hay tareas de mantenimiento.{permisos.apruebaTurnos ? ' Cree la primera con «+ Nueva tarea».' : ' Producción las crea.'}</p>
          ) : (
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas mt-tabla">
              <thead><tr><th>Equipo y tarea</th><th>Cada</th><th>Avance</th><th className="num">Estado</th></tr></thead>
              <tbody>
                {tareas.map((t) => (
                  <tr key={t.id} className={t.id === sel?.id ? 'mt-elegida' : undefined}>
                    <td><Link href={`/produccion/mantenimiento?tarea=${t.id}`}><strong>{t.equipo} · {t.nombre}</strong></Link>
                      <small>{t.linea} · {t.ultimo ? `último ${fechaCorta(t.ultimo.hecho_en)}` : 'sin registro'}{t.fuente === 'esp32' ? ' · horas del ESP32' : ''}</small></td>
                    <td data-etiqueta="Cada">{frecuenciaTexto(t)}</td>
                    <td data-etiqueta="Avance">
                      <span className="mt-barra" aria-hidden="true"><span className={ESTADO_MANT[t.estado].clase} style={{ width: `${anchoBarra(t.pct)}%` }} /></span>
                      <small>{avanceTexto(t)}</small>
                    </td>
                    <td data-etiqueta="Estado" className="num"><span className={`rp-pildora ${ESTADO_MANT[t.estado].clase}`}>{estadoTexto(t)}</span></td>
                  </tr>
                ))}
              </tbody>
            </table></div>
          )}
        </div>

        {sel && (
          <aside className="cs-lateral">
            {permisos.operaPlanta && (
              <div className="tarjeta mt-registrar">
                <h2>Registrar mantenimiento</h2>
                <div className="mt-tarea-elegida">
                  <small>EQUIPO Y TAREA</small>
                  <strong>{sel.equipo} · {sel.nombre}</strong>
                  <span>Cada {frecuenciaTexto(sel)} · lleva {avanceTexto(sel)}{sel.fuente === 'esp32' ? ' (horas del ESP32)' : ''}</span>
                </div>
                <FormularioAccion key={sel.id} accion={registrarMantenimiento.bind(null, sel.id, crypto.randomUUID())} boton="Registrar con PIN">
                  <label>Hecho en
                    <select name="parada_id" defaultValue={paradas[0]?.id ?? 'fuera'}>
                      {paradas.map((p) => (
                        <option key={p.id} value={p.id}>Parada planificada {horaBolivia(p.inicio)}–{p.fin ? horaBolivia(p.fin) : 'en curso'} · {p.turno} {fechaCorta(`${p.fecha}T16:00:00Z`)}{p.motivo ? ` · ${p.motivo}` : ''}</option>
                      ))}
                      <option value="fuera">Fuera de turno (escriba la nota)</option>
                    </select>
                  </label>
                  <label>Nota<input name="nota" maxLength={300} placeholder="Ej. dados nuevos juego B" /></label>
                  <CamposFirma jefes={jefes} />
                  <p className="ayuda">Al registrar, el contador vuelve a cero y queda en el historial del equipo.{paradas.length === 0 ? ' No hay paradas planificadas de esta línea en los últimos 7 días.' : ''}</p>
                </FormularioAccion>
              </div>
            )}
            <div className="tarjeta mt-historial">
              <h2>Historial · {sel.equipo}</h2>
              {historial.length === 0 ? <p className="ayuda">Sin mantenimientos registrados.</p> : (
                <ul>
                  {historial.slice(0, 10).map((h) => (
                    <li key={h.id}><span>{h.tarea}{h.nota ? <small>{h.nota}</small> : null}</span>
                      <small>{fechaCorta(h.hecho_en)}{h.horas_marcha != null ? ` · ${Math.round(Number(h.horas_marcha)).toLocaleString('es-BO')} h` : ''}{h.jefe ? ` · ${h.jefe}` : ''}</small></li>
                  ))}
                </ul>
              )}
            </div>
            {permisos.apruebaTurnos && (
              <details className="tarjeta mt-editar">
                <summary>Cambiar esta tarea</summary>
                <FormularioAccion key={`e-${sel.id}`} accion={guardarTarea.bind(null, sel.id)} boton="Guardar tarea" claseBoton="boton secundario">
                  <CamposTarea equipos={equipos} t={sel} />
                </FormularioAccion>
              </details>
            )}
          </aside>
        )}
      </div>
    </section>
    </>
  );
}
