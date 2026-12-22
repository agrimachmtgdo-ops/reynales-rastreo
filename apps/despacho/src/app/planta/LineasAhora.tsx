import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { SELECT_TURNO, ESTADO_TURNO, enCorreccion, leerPlazoRegistroH, turnoCorto, fechaLarga, horaBolivia, horaConDia, kgTexto, resumenEventos, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta } from '@/lib/turnos';
import { abrirTurno } from './acciones';
import CamposFirma from './CamposFirma';
import { fechaSugerida as fechaDelTurno, turnoDeAhora, turnosDeLinea, type PlantillaTurno } from '@/lib/turnosLinea';
import { ErroresCola } from './PendientesTurno';
import CamposPersonal from './CamposPersonal';
import type { OpcionesPersonal } from '@/lib/personalTurno';

interface Linea { id: string; nombre: string }
interface Equipo { id: string; nombre: string; linea_id: string }

/**
 * T2a: el último turno cerrado de la línea que nadie recibió todavía (últimas 24 horas): sus novedades,
 * el producto en proceso que dejó y el último producto envasado. Null si no hay nada que recibir.
 */
async function cargarEntrega(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, lineaId: string) {
  const { data } = await supabase.from('turnos_planta')
    .select('id, cerrado_en, novedades, recibido_en, turno:turnos_plantilla(nombre), jefe_cierre:jefes_turno!turnos_planta_jefe_cierre_id_fkey(nombre)')
    .eq('linea_id', lineaId).neq('estado', 'abierto').order('cerrado_en', { ascending: false, nullsFirst: false }).limit(1).maybeSingle();
  const u = data as unknown as { id: string; cerrado_en: string | null; novedades: string | null; recibido_en: string | null;
    turno: { nombre: string } | null; jefe_cierre: { nombre: string } | null } | null;
  if (!u || u.recibido_en || !u.cerrado_en || Date.parse(u.cerrado_en) < Date.now() - 86_400_000) return null;
  const [{ data: pro }, { data: env }] = await Promise.all([
    supabase.from('en_proceso_turno').select('kg').eq('turno_id', u.id).eq('momento', 'cierre'),
    supabase.from('eventos_turno').select('detalle').eq('turno_id', u.id).eq('tipo', 'envasado').is('anulado_en', null)
      .order('registrado_en', { ascending: false }).limit(1).maybeSingle(),
  ]);
  const filas = (pro ?? []) as { kg: number }[];
  const detalle = (env as { detalle: { producto?: string }[] } | null)?.detalle;
  return {
    turno: u.turno?.nombre ?? 'el turno anterior', jefe: u.jefe_cierre?.nombre ?? '', cerrado_en: u.cerrado_en, novedades: u.novedades,
    enProcesoKg: filas.length ? filas.reduce((s, x) => s + Number(x.kg), 0) : null,
    ultimoProducto: detalle?.[0]?.producto ?? null,
  };
}

/**
 * «Líneas ahora» (diseño «Registro de turnos - v2 escritorio (líneas y abrir turno)»): una tarjeta por
 * línea con su turno abierto, vencido o el botón para abrir uno; el formulario de apertura se abre debajo.
 * base: la página donde se muestra (para los enlaces «Abrir turno»).
 */
export default async function LineasAhora({ linea, cerrado, base, compacta = false, opera = true, aviso, atrasado = false }: {
  linea?: string; cerrado?: string; base: string;
  /** Registrar un turno atrasado (ya terminó, dentro del plazo): pide motivo y no recibe la línea. */
  atrasado?: boolean;
  /** Turnos v3: franja de una fila («Líneas ahora» del diseño de la lista), con un aviso a la derecha. */
  compacta?: boolean; opera?: boolean; aviso?: React.ReactNode;
}) {
  const hoy = hoyBolivia();
  const ayer = new Date(Date.parse(`${hoy}T00:00:00Z`) - 86_400_000).toISOString().slice(0, 10);
  const haceUnaSemana = new Date(Date.parse(`${hoy}T00:00:00Z`) - 7 * 86_400_000).toISOString().slice(0, 10);
  const supabase = await crearClienteServidor();
  const [lin, pla, jef, equ, tur] = await Promise.all([
    supabase.from('lineas_planta').select('id, nombre').eq('activo', true).order('orden'),
    supabase.from('turnos_plantilla').select('id, nombre, hora_inicio, hora_fin, linea_id, orden, activo').eq('activo', true).order('orden'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('equipos_planta').select('id, nombre, linea_id').eq('activo', true).eq('medidor_energia', true).order('nombre'),
    // Turnos abiertos (sin límite de fecha) y el turno que se acaba de cerrar, si viene en la dirección.
    supabase.from('turnos_planta').select(SELECT_TURNO).eq('estado', 'abierto').order('abierto_en', { ascending: false }),
  ]);
  if (tur.error || jef.error) {
    return <div className="mensaje-error">No se pudieron cargar los turnos: {detalleError((tur.error ?? jef.error)!)}. Avise a producción.</div>;
  }
  const lineas = (lin.data ?? []) as Linea[];
  const plantillas = (pla.data ?? []) as PlantillaTurno[];
  const jefes = (jef.data ?? []) as { id: string; nombre: string }[];
  const equipos = (equ.data ?? []) as Equipo[];
  const abiertos = (tur.data ?? []) as unknown as TurnoPlanta[];
  const plazoH = await leerPlazoRegistroH(supabase);
  for (const t of abiertos) t.plazo_h = plazoH;
  // Turnos v3: el último turno real de cada línea, sin límite de fecha (antes solo miraba desde ayer).
  const [ultimos, cerr] = await Promise.all([
    Promise.all(lineas.map((l) => supabase.from('turnos_planta').select(SELECT_TURNO).eq('linea_id', l.id).neq('estado', 'abierto')
      .order('abierto_en', { ascending: false }).limit(1).maybeSingle())),
    cerrado && /^[0-9a-f-]{36}$/i.test(cerrado) ? supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', cerrado).maybeSingle() : Promise.resolve({ data: null }),
  ]);
  const ultimoDe = new Map(lineas.map((l, i) => [l.id, (ultimos[i]?.data ?? null) as unknown as TurnoPlanta | null]));
  const { data: ev } = abiertos.length
    ? await supabase.from('eventos_turno').select('turno_id, tipo, kg, unidades, presentacion, clase, minutos, estimada, destino, anulado_en').in('turno_id', abiertos.map((t) => t.id))
    : { data: [] };
  const eventos = (ev ?? []) as unknown as (EventoTurno & { turno_id: string })[];
  const ahora = (() => { const d = new Date(Date.now() - 4 * 3_600_000); return d.getUTCHours() * 60 + d.getUTCMinutes(); })();
  const elegida = lineas.find((l) => l.id === linea && (atrasado || !abiertos.some((t) => t.linea_id === l.id)));
  // Turnos por línea: solo los turnos de la línea elegida (los propios o, si no tiene, los generales).
  const turnosLinea = elegida ? turnosDeLinea(plantillas, elegida.id) : [];
  const sugerido = turnoDeAhora(turnosLinea, ahora);
  // Antes de la hora de fin de un turno que pasa la medianoche (noche de 8 o de 12 h), el turno es de ayer.
  const fechaSugerida = fechaDelTurno(sugerido, ahora, hoy, ayer);
  const turnoCerrado = cerr.data as unknown as TurnoPlanta | null;
  const entrega = elegida && !atrasado ? await cargarEntrega(supabase, elegida.id) : null;
  // J2a: equipo precargado (el del jefe que entra con su usuario) y personal de la línea. Sin la migración, no se muestra.
  const opciones = elegida
    ? ((await supabase.rpc('personal_turno_opciones', { p_linea: elegida.id })).data as OpcionesPersonal | null)
    : null;

  return (
    <section className="tn-lineas-ahora" aria-labelledby="tn-lineas-titulo">
      {turnoCerrado && <div role="status" className="mensaje-ok">Turno {turnoCerrado.linea?.nombre} · {turnoCerrado.turno?.nombre} cerrado y entregado. Producción lo revisa y aprueba.</div>}
      <ErroresCola />
      {jefes.length === 0 && <div className="mensaje-error">Todavía no hay jefes de turno. Producción los carga en Catálogos → Planta → Jefes de turno, con su PIN.</div>}
      {compacta ? (
        <div className="t3-lineas">
          <h2 id="tn-lineas-titulo" className="t3-lineas-titulo">Líneas ahora</h2>
          <ul>
            {lineas.map((l) => {
              const abierto = abiertos.find((t) => t.linea_id === l.id);
              const venc = abierto ? vencimientoTurno(abierto) : null;
              if (abierto && venc?.estado === 'vencido') {
                return (
                  <li key={l.id} className="t3-linea vencida">
                    <span className="t3-punto" aria-hidden="true" /><strong>{l.nombre}</strong>
                    <span>{abierto.turno?.nombre?.split(' - ')[0]} · vencido desde {horaBolivia(new Date(venc.fin!).toISOString())}</span>
                    {opera && <Link href={`/planta/${abierto.id}/cerrar`}>Cerrar ›</Link>}
                  </li>
                );
              }
              if (abierto) {
                const r = resumenEventos(eventos.filter((e) => e.turno_id === abierto.id));
                return (
                  <li key={l.id} className="t3-linea abierta">
                    <span className="t3-punto" aria-hidden="true" /><strong>{l.nombre}</strong>
                    <span>{[abierto.turno?.nombre?.split(' - ')[0], `abrió ${horaBolivia(abierto.abierto_en)}`, abierto.jefe_apertura?.nombre, r.envasadoKg > 0 ? unidadesTexto(r) || kgTexto(r.envasadoKg) : null].filter(Boolean).join(' · ')}</span>
                    {opera && <Link href={`/planta/${abierto.id}`}>Registrar ›</Link>}
                  </li>
                );
              }
              const ultimo = ultimoDe.get(l.id) ?? null;
              return (
                <li key={l.id} className={`t3-linea${elegida?.id === l.id ? ' elegida' : ''}`}>
                  <span className="t3-punto" aria-hidden="true" /><strong>{l.nombre}</strong>
                  <span>Sin turno{ultimo ? ` · último: ${turnoCorto(ultimo.turno?.nombre, ultimo.fecha)} · ${(enCorreccion(ultimo) ? 'en corrección' : ESTADO_TURNO[ultimo.estado].texto).toLowerCase()}` : ''}</span>
                  {opera && <Link href={`${base}?linea=${l.id}#abrir`}>+ Abrir</Link>}
                </li>
              );
            })}
            {lineas.length === 0 && <li className="ayuda">No hay líneas activas. Producción las agrega en Catálogos → Planta.</li>}
          </ul>
          {aviso}
        </div>
      ) : (<>
      <h2 id="tn-lineas-titulo" className="tn-subtitulo">Líneas ahora</h2>
      <ul className="tn-lineas">
        {lineas.map((l) => {
          const abierto = abiertos.find((t) => t.linea_id === l.id);
          const ultimo = ultimoDe.get(l.id) ?? null;
          const venc = abierto ? vencimientoTurno(abierto) : null;
          if (abierto && venc?.estado === 'vencido') {
            return (
              <li key={l.id} className="tn-linea vencida">
                <small>Turno vencido · terminó a las {horaBolivia(new Date(venc.fin!).toISOString())}</small>
                <strong>{l.nombre}</strong>
                <span>{abierto.turno?.nombre} · abrió {horaConDia(abierto.abierto_en, abierto.fecha)} · Jefe: {abierto.jefe_apertura?.nombre}</span>
                <Link href={`/planta/${abierto.id}/cerrar`} className="boton peligro boton-chico">Cerrar turno</Link>
              </li>
            );
          }
          if (abierto) {
            const r = resumenEventos(eventos.filter((e) => e.turno_id === abierto.id));
            return (
              <li key={l.id} className="tn-linea abierta">
                <small>Turno abierto · desde {horaBolivia(abierto.abierto_en)}</small>
                <strong>{l.nombre}</strong>
                <span>{abierto.turno?.nombre} · Jefe: {abierto.jefe_apertura?.nombre}{r.envasadoKg > 0 ? ` · ${unidadesTexto(r) || kgTexto(r.envasadoKg)}` : ''}</span>
                <Link href={`/planta/${abierto.id}`} className="boton boton-chico">Registrar</Link>
              </li>
            );
          }
          return (
            <li key={l.id} className={`tn-linea${elegida?.id === l.id ? ' elegida' : ''}`}>
              <small>Sin turno abierto</small>
              <strong>{l.nombre}</strong>
              <span>{ultimo ? `Último: ${turnoCorto(ultimo.turno?.nombre, ultimo.fecha)} · ${(enCorreccion(ultimo) ? 'en corrección' : ESTADO_TURNO[ultimo.estado].texto).toLowerCase()}` : 'Sin turnos recientes'}</span>
              <Link href={`${base}?linea=${l.id}#abrir`} className="boton secundario boton-chico">+ Abrir turno</Link>
            </li>
          );
        })}
        {lineas.length === 0 && <li className="ayuda">No hay líneas activas. Producción las agrega en Catálogos → Planta.</li>}
      </ul>
      </>)}

      {elegida && (
        <section className="tarjeta tn-abrir" id="abrir" aria-labelledby="tn-abrir-titulo">
          <div className="tn-tarjeta-cabeza">
            <h2 id="tn-abrir-titulo">{atrasado ? 'Registrar turno atrasado' : 'Abrir turno'} · {elegida.nombre}</h2>
            <Link href={base} className="tn-cerrar-x" aria-label="Cancelar">×</Link>
          </div>
          <FormularioAccion accion={abrirTurno.bind(null, elegida.id)} boton={atrasado ? 'Registrar turno atrasado' : entrega ? 'Abrir y recibir el turno' : 'Abrir turno y firmar'} claseBoton="boton" clase="tn-abrir-form tn4-abrir-form">
            {atrasado && (
              <p className="ayuda">Para un turno que ya terminó y no se abrió a tiempo: hasta {plazoH} horas después de su hora de fin (el administrador, hasta 7 días). Queda marcado «Registro tardío», en corrección: cargue los registros y luego pulse «Terminar corrección». No cambia el turno abierto de la línea.</p>
            )}
            <div className="tn-abrir-campos tn4-abrir">
              <fieldset className="tn4-grupo tn4-g-turno">
                <legend>Turno <Req /></legend>
                <div className="tn4-chips">
                  {turnosLinea.map((t) => (
                    <label key={t.id}><input type="radio" name="turno_id" value={t.id} required defaultChecked={!atrasado && t.id === sugerido?.id} />
                      <span><strong>{t.nombre.split(' - ')[0]}</strong><small>{t.hora_inicio.slice(0, 5)}–{t.hora_fin.slice(0, 5)}{t.hora_fin < t.hora_inicio ? ' (+1 día)' : ''}</small></span></label>
                  ))}
                  {turnosLinea.length === 0 && <p className="ayuda">Esta línea no tiene turnos. Producción los carga en Catálogos → Planta → Turnos.</p>}
                </div>
              </fieldset>
              {atrasado ? (
                // Auditoría de turnos · Fase B: la fecha del turno atrasado es obligatoria (no se supone hoy).
                <fieldset className="tn4-grupo tn4-g-fecha">
                  <legend>Fecha del turno <Req /></legend>
                  <input type="date" name="fecha" required min={haceUnaSemana} max={hoy} aria-label="Fecha del turno atrasado" />
                </fieldset>
              ) : (
                <fieldset className="tn4-grupo tn4-g-fecha">
                  <legend>Fecha</legend>
                  <div className="tn4-chips">
                    <label><input type="radio" name="fecha" value={hoy} defaultChecked={fechaSugerida === hoy} /><span><strong>Hoy</strong><small>{fechaLarga(hoy)}</small></span></label>
                    <label><input type="radio" name="fecha" value={ayer} defaultChecked={fechaSugerida === ayer} /><span><strong>Ayer</strong><small>Cruzó la medianoche</small></span></label>
                  </div>
                </fieldset>
              )}
              <fieldset className="tn4-grupo tn4-g-firma">
                <legend>{entrega ? 'Jefe que recibe' : 'Firma del jefe de turno'}</legend>
                <CamposFirma jefes={jefes} jefe={opciones?.mi_jefe_pin && jefes.some((j) => j.id === opciones.mi_jefe_pin) ? opciones.mi_jefe_pin : undefined} />
              </fieldset>
              {atrasado && (
                <fieldset className="tn4-grupo tn4-ancho">
                  <legend>Motivo del registro tardío <Req /></legend>
                  <textarea name="motivo_tardio" required minLength={5} maxLength={250} rows={2} placeholder="Ej. El turno noche no se abrió a tiempo" />
                </fieldset>
              )}
              {opciones && <CamposPersonal opciones={opciones} horarios={turnosLinea} />}
              {equipos.some((e) => e.linea_id === elegida.id) && (
                <fieldset className="tn4-grupo tn4-ancho tn4-energia">
                  <legend>Lectura inicial del medidor (opcional)</legend>
                  {equipos.filter((e) => e.linea_id === elegida.id).map((e) => (
                    <label key={e.id}>{e.nombre}
                      <input name={`lectura_${e.id}`} inputMode="decimal" autoComplete="off" placeholder="kWh (opcional)" />
                    </label>
                  ))}
                </fieldset>
              )}
              {entrega && (
                <fieldset className="tn-entrega tn4-ancho">
                  <legend>Lo que le entrega {entrega.turno.toLowerCase()} · cerró {entrega.jefe} {horaBolivia(entrega.cerrado_en)}</legend>
                  <p className="tn-entrega-novedades">{entrega.novedades ? `«${entrega.novedades}»` : 'Sin novedades escritas.'}</p>
                  <dl>
                    <div><dt>Producto en proceso al cerrar</dt><dd>{entrega.enProcesoKg != null ? kgTexto(entrega.enProcesoKg) : 'No se anotó'}</dd></div>
                    {entrega.ultimoProducto && <div><dt>Último producto envasado</dt><dd>{entrega.ultimoProducto}</dd></div>}
                  </dl>
                  <label className="tn-recibo"><input type="checkbox" name="recibe" value="si" required /> Leí las novedades y recibo la línea <Req /></label>
                </fieldset>
              )}
            </div>
            {/* Plan harina: la energía se calcula con la potencia de cada equipo; el medidor es opcional. */}
          </FormularioAccion>
        </section>
      )}
    </section>
  );
}
