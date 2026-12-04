import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { SELECT_TURNO, ESTADO_TURNO, fechaLarga, horaBolivia, horaConDia, vencimientoTurno, type TurnoPlanta } from '@/lib/turnos';
import { abrirTurno } from './acciones';
import CamposFirma from './CamposFirma';
import { ErroresCola } from './PendientesTurno';

export const dynamic = 'force-dynamic';

interface Linea { id: string; nombre: string }
interface Plantilla { id: string; nombre: string; hora_inicio: string; hora_fin: string }
interface Equipo { id: string; nombre: string; linea_id: string }

const minutos = (h: string) => Number(h.slice(0, 2)) * 60 + Number(h.slice(3, 5));
/** El turno que corresponde a esta hora (un turno que pasa la medianoche cuenta ambos lados). */
function turnoDeAhora(turnos: Plantilla[], ahora: number): Plantilla | undefined {
  return turnos.find((t) => {
    const a = minutos(t.hora_inicio), b = minutos(t.hora_fin);
    return a < b ? ahora >= a && ahora < b : ahora >= a || ahora < b;
  });
}

/** Tableta: líneas con su turno abierto, o el formulario para abrir uno. */
export default async function PaginaPlanta({ searchParams }: { searchParams: Promise<{ linea?: string; cerrado?: string }> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const ayer = new Date(Date.parse(`${hoy}T00:00:00Z`) - 86_400_000).toISOString().slice(0, 10);
  const supabase = await crearClienteServidor();
  const [lin, pla, jef, equ, tur] = await Promise.all([
    supabase.from('lineas_planta').select('id, nombre').eq('activo', true).order('orden'),
    supabase.from('turnos_plantilla').select('id, nombre, hora_inicio, hora_fin').eq('activo', true).order('orden'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('equipos_planta').select('id, nombre, linea_id').eq('activo', true).eq('medidor_energia', true).order('nombre'),
    supabase.from('turnos_planta').select(SELECT_TURNO).or(`estado.eq.abierto,fecha.gte.${ayer}`).order('abierto_en', { ascending: false }),
  ]);
  if (tur.error || jef.error) {
    return <div className="mensaje-error">No se pudieron cargar los turnos: {(tur.error ?? jef.error)!.message}. Avise a producción.</div>;
  }
  const lineas = (lin.data ?? []) as Linea[];
  const plantillas = (pla.data ?? []) as Plantilla[];
  const jefes = (jef.data ?? []) as { id: string; nombre: string }[];
  const equipos = (equ.data ?? []) as Equipo[];
  const turnos = (tur.data ?? []) as unknown as TurnoPlanta[];
  const ahora = (() => { const d = new Date(Date.now() - 4 * 3_600_000); return d.getUTCHours() * 60 + d.getUTCMinutes(); })();
  const sugerido = turnoDeAhora(plantillas, ahora);
  // Antes de las 6 de la mañana, el turno de noche suele ser de ayer.
  const fechaSugerida = sugerido && minutos(sugerido.hora_fin) < minutos(sugerido.hora_inicio) && ahora < minutos(sugerido.hora_fin) ? ayer : hoy;
  const elegida = lineas.find((l) => l.id === sp.linea && !turnos.some((t) => t.linea_id === l.id && t.estado === 'abierto'));
  const cerrado = turnos.find((t) => t.id === sp.cerrado);

  return (
    <>
      <div className="pl-cabecera">
        <h1>¿En qué línea trabaja?</h1>
        <p>{fechaLarga(hoy).replace(/^./, (c) => c.toUpperCase())} · Cada línea tiene un solo turno abierto a la vez.</p>
      </div>
      {cerrado && <div role="status" className="mensaje-ok">Turno {cerrado.linea?.nombre} · {cerrado.turno?.nombre} cerrado y entregado. Producción lo revisa y aprueba.</div>}
      <ErroresCola />
      {jefes.length === 0 && <div className="mensaje-error">Todavía no hay jefes de turno. Producción los carga en Catálogos → Planta → Jefes de turno, con su PIN.</div>}

      <div className={elegida ? 'pl-dos' : undefined}>
        <ul className="pl-lineas">
          {lineas.map((l) => {
            const abierto = turnos.find((t) => t.linea_id === l.id && t.estado === 'abierto');
            const ultimo = turnos.find((t) => t.linea_id === l.id && t.estado !== 'abierto');
            return (
              <li key={l.id}>
                {abierto && vencimientoTurno(abierto).estado === 'vencido' ? (
                  <Link href={`/planta/${abierto.id}/cerrar`} className="pl-linea vencida">
                    <small>Turno vencido · terminó a las {horaBolivia(new Date(vencimientoTurno(abierto).fin!).toISOString())}</small>
                    <strong>{l.nombre}</strong>
                    <span>{abierto.turno?.nombre} · abrió {horaConDia(abierto.abierto_en, abierto.fecha)} · Jefe: {abierto.jefe_apertura?.nombre}</span>
                    <span className="pl-linea-accion">Cerrar turno ›</span>
                  </Link>
                ) : abierto ? (
                  <Link href={`/planta/${abierto.id}`} className="pl-linea abierta">
                    <small>Turno abierto · desde {horaBolivia(abierto.abierto_en)}</small>
                    <strong>{l.nombre}</strong>
                    <span>{abierto.turno?.nombre} · Jefe: {abierto.jefe_apertura?.nombre}</span>
                    <span className="pl-linea-accion">Continuar ›</span>
                  </Link>
                ) : (
                  <Link href={`/planta?linea=${l.id}#abrir`} className={`pl-linea${elegida?.id === l.id ? ' elegida' : ''}`}>
                    <small>Sin turno abierto</small>
                    <strong>{l.nombre}</strong>
                    <span>{ultimo ? `Último: ${ultimo.turno?.nombre} · ${ESTADO_TURNO[ultimo.estado].texto.toLowerCase()}` : 'Sin turnos recientes'}</span>
                    <span className="pl-linea-accion">Abrir turno ›</span>
                  </Link>
                )}
              </li>
            );
          })}
          {lineas.length === 0 && <li className="ayuda">No hay líneas activas. Producción las agrega en Catálogos → Planta.</li>}
        </ul>

        {elegida && (
          <section className="pl-panel" id="abrir">
            <div className="pl-panel-cabeza"><small>Abrir turno</small><strong>{elegida.nombre}</strong></div>
            <FormularioAccion accion={abrirTurno.bind(null, elegida.id)} boton="Abrir turno y firmar" claseBoton="boton pl-boton-grande">
              <fieldset className="pl-opciones">
                <legend>Turno <Req /></legend>
                {plantillas.map((t) => (
                  <label key={t.id}><input type="radio" name="turno_id" value={t.id} required defaultChecked={t.id === sugerido?.id} />
                    <span><strong>{t.nombre}</strong><small>{t.hora_inicio.slice(0, 5)} a {t.hora_fin.slice(0, 5)}</small></span></label>
                ))}
              </fieldset>
              <fieldset className="pl-opciones">
                <legend>Fecha del turno</legend>
                <label><input type="radio" name="fecha" value={hoy} defaultChecked={fechaSugerida === hoy} /><span><strong>Hoy</strong><small>{fechaLarga(hoy)}</small></span></label>
                <label><input type="radio" name="fecha" value={ayer} defaultChecked={fechaSugerida === ayer} /><span><strong>Ayer</strong><small>Turno de noche que empezó ayer</small></span></label>
              </fieldset>
              {equipos.some((e) => e.linea_id === elegida.id) && (
                <fieldset className="pl-lecturas">
                  <legend>Lectura inicial de energía <Req /></legend>
                  {equipos.filter((e) => e.linea_id === elegida.id).map((e) => (
                    <label key={e.id}>{e.nombre}
                      <input name={`lectura_${e.id}`} inputMode="decimal" required autoComplete="off" placeholder="kWh del medidor" />
                    </label>
                  ))}
                </fieldset>
              )}
              <CamposFirma jefes={jefes} />
            </FormularioAccion>
            <Link href="/planta" className="enlace-cancelar">Cancelar</Link>
          </section>
        )}
      </div>
    </>
  );
}
