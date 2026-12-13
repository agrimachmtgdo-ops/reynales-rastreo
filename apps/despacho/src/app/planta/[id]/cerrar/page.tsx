import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { Req } from '@/componentes/Obligatorio';
import { SELECT_EVENTO, SELECT_TURNO, horaConDia, leerPlazoRegistroH, plazoTurnoH, kgTexto, kwh, resumenEventos, tituloTurno, turnoEstimado, unidadesTexto, vencimientoTurno, type EventoTurno, type TurnoPlanta } from '@/lib/turnos';
import CierreConCola from '../../CierreConCola';
import CamposFirma from '../../CamposFirma';
import CamposEnProceso from '../../CamposEnProceso';
import { SinPendientes } from '../../PendientesTurno';
import type { EstimadoTurno } from '@/lib/estimado';

export const dynamic = 'force-dynamic';

/** Cerrar y entregar el turno, con el estilo del panel (diseño «Registro de turnos - v2»). */
export default async function PaginaCerrarTurno({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle();
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  t.plazo_h = await leerPlazoRegistroH(supabase);
  if (t.estado !== 'abierto') redirect(`/planta/${id}`);
  const [{ data: equ }, { data: lect }, { data: jef }, { data: ev }, { data: eta }, { data: proc }] = await Promise.all([
    supabase.from('equipos_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true).eq('medidor_energia', true).order('nombre'),
    supabase.from('lecturas_energia_turno').select('equipo_id, lectura').eq('turno_id', id).eq('momento', 'apertura'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id),
    supabase.from('etapas_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true).order('orden'),
    supabase.from('en_proceso_turno').select('etapa_id, kg').eq('turno_id', id).eq('momento', 'cierre'),
  ]);
  const etapas = (eta ?? []) as { id: string; nombre: string }[];
  const procCierre = new Map(((proc ?? []) as { etapa_id: string; kg: number }[]).map((x) => [x.etapa_id, Number(x.kg)]));
  const r = resumenEventos((ev ?? []) as unknown as EventoTurno[]);
  const equipos = (equ ?? []) as { id: string; nombre: string }[];
  const inicio = new Map(((lect ?? []) as { equipo_id: string; lectura: number }[]).map((l) => [l.equipo_id, Number(l.lectura)]));
  const jefes = (jef ?? []) as { id: string; nombre: string }[];
  const vencido = vencimientoTurno(t).estado === 'vencido';
  // E3 (M1): harina estimada abierta más de 1 h tarde → se pregunta desde qué hora corrió la línea.
  let est: EstimadoTurno | null = null;
  if (turnoEstimado(t)) {
    const { data: e } = await supabase.rpc('estimado_turno', { p_turno: id });
    est = (e ?? null) as EstimadoTurno | null;
  }
  const horaLaPaz = (iso?: string | null) => iso ? new Date(iso).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false }) : '';
  const pideMarcha = Boolean(est?.aplica && est.abierto_tarde);

  return (
    <>
      <div className="rp-cabecera rp-cabecera-fila tn-cabeza">
        <div>
          <p className="rp-migas"><Link href={`/planta/${id}`}>{tituloTurno(t)}</Link> › <span>Cerrar turno</span></p>
          <h1>Cerrar y entregar el turno</h1>
          <p className="rp-bajada">{tituloTurno(t)} · desde {horaConDia(t.abierto_en, t.fecha)}{vencido ? ' · turno vencido' : ''}</p>
        </div>
        <div className="rp-acciones">
          <Link href={`/planta/${id}`} className="boton secundario">{vencido ? 'Volver' : 'Seguir registrando'}</Link>
        </div>
      </div>

      <SinPendientes turnoId={id}>
      <CierreConCola turnoId={id} titulo={tituloTurno(t)}>
          <div className="pl-cierre-datos">
            <h2>Resumen del turno</h2>
            <div className="tn-cifras">
              <div><small>Entró</small><strong>{kgTexto(r.soyaKg + r.subproductoKg + r.aditivosKg)}</strong>
                <span>Soya {kgTexto(r.soyaKg + r.subproductoKg)} · aditivos {kgTexto(r.aditivosKg)}</span></div>
              <div><small>Envasado</small><strong>{kgTexto(r.envasadoKg)}</strong>
                <span>{[unidadesTexto(r), r.transferidoKg ? `subproducto a silo ${kgTexto(r.transferidoKg)}` : ''].filter(Boolean).join(' · ') || 'Sin envasado'}</span></div>
              <div><small>Merma (pérdida)</small><strong>{kgTexto(r.descarteKg)}</strong>
                <span>HIS-EXT {kgTexto(r.hisExtKg)}{r.reprocesoKg > 0 ? ` · reproceso ${kgTexto(r.reprocesoKg)}` : ''}</span></div>
              <div><small>Paradas</small><strong className={r.paradaMin ? 'oro' : undefined}>{r.paradaMin} min</strong>
                <span>{r.paradas} parada{r.paradas === 1 ? '' : 's'}</span></div>
            </div>
            <p className="ayuda">Producción revisa el balance (con materia seca y semáforo) en Producción → Turnos después del cierre.</p>
            {/* Etapa 2: sin medidor la energía no se anota; avisa sin bloquear el cierre. */}
            {equipos.length === 0 && <p role="status" className="mensaje-aviso">Esta línea no tiene medidor cargado: regístrelo en Catálogos → Planta para anotar la energía.</p>}
            {equipos.length > 0 && (<>
              <h2>Lectura final de energía <Req /></h2>
              <div className="pl-lecturas-cierre">
                {equipos.map((e) => (
                  <label key={e.id}>
                    <strong>{e.nombre}</strong>
                    <small>Inicio {kwh(inicio.get(e.id))}</small>
                    <input name={`lectura_${e.id}`} inputMode="decimal" required autoComplete="off" placeholder="Escriba la lectura" />
                  </label>
                ))}
              </div>
            </>)}
            {pideMarcha && est && (<>
              <h2>¿Desde qué hora corrió la línea?</h2>
              <div className="tn-marcha">
                <label>
                  <span>La línea corrió desde</span>
                  <input name="marcha_desde" type="time" defaultValue={horaLaPaz(est.marcha_desde ?? est.abierto_en)} />
                </label>
                <p className="ayuda">El turno empieza a las {horaLaPaz(est.inicio_horario)} y se abrió a las {horaLaPaz(est.abierto_en)}. La producción estimada cuenta desde esta hora. Déjelo en {horaLaPaz(est.inicio_horario)} si la línea corrió todo el turno.</p>
              </div>
            </>)}
            <CamposEnProceso etapas={etapas} valores={procCierre} titulo="Producto en proceso al cerrar"
              ayuda="¿Cuánto producto queda dentro de la línea? Un cálculo a ojo basta; pasa como «en proceso al abrir» del turno siguiente." />
            <h2>Novedades para el turno siguiente</h2>
            <label className="pl-novedades"><span className="solo-lector">Novedades</span>
              <textarea name="novedades" rows={4} maxLength={1000} placeholder="Ej. Extrusora 1 con ruido en el rodamiento; mantenimiento avisado." />
            </label>
            <h2>Firma del jefe de turno que entrega</h2>
            <CamposFirma jefes={jefes} jefe={jefes.some((j) => j.id === t.jefe_apertura_id) ? t.jefe_apertura_id : undefined} />
            <p className="ayuda">{vencido ? 'El turno está vencido: al cerrarlo ya no se pueden agregar registros.'
              : 'Hasta 2 horas después de cerrar se pueden completar o anular registros.'} Luego lo aprueba producción. Para cambiarlo después, producción lo corrige (con motivo) dentro de {plazoTurnoH(t)} horas desde la hora de fin; luego solo el administrador.</p>
          </div>
      </CierreConCola>
      </SinPendientes>
    </>
  );
}
