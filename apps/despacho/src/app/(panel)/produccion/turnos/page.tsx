import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { SELECT_TURNO, ESTADO_TURNO, enCorreccion, fechaLarga, horaBolivia, kgTexto, resumenEventos, turnoOlvidado, unidadesTexto, type EventoTurno, type TurnoPlanta } from '@/lib/turnos';
import { aprobarTurno } from '@/app/planta/acciones';
import LineasAhora from '@/app/planta/LineasAhora';
import { SEMAFORO, pct, type Semaforo } from '@/lib/balance';
import { estadoSilo, type ConteoSemana } from '@/lib/conteoSilos';

export const dynamic = 'force-dynamic';

/**
 * Producción → Turnos (diseño Subframe «Turnos - v1 escritorio»): turnos del día por línea, para revisar y aprobar.
 * Arriba, «Líneas ahora» para abrir y registrar (diseño «Registro de turnos - v2»), para quien opera la planta.
 */
export default async function PaginaTurnos({ searchParams }: { searchParams: Promise<{ fecha?: string; linea?: string; cerrado?: string }> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const fecha = /^\d{4}-\d{2}-\d{2}$/.test(sp.fecha ?? '') && sp.fecha! <= hoy ? sp.fecha! : hoy;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { count: porAprobar }, { data: conteoData }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('turnos_planta').select(SELECT_TURNO).or(`fecha.eq.${fecha},estado.eq.abierto`).order('fecha', { ascending: false }).order('abierto_en', { ascending: false }),
    supabase.from('turnos_planta').select('id', { count: 'exact', head: true }).eq('estado', 'cerrado'),
    // T3a: aviso amarillo si falta contar silos esta semana (sin la migración, no se muestra).
    supabase.rpc('conteo_silos', {}),
  ]);
  const conteo = conteoData as ConteoSemana | null;
  const silosSinContar = conteo ? conteo.silos.filter((s) => ['sin_contar', 'recontar'].includes(estadoSilo(s))) : [];

  const cabecera = (
    <div className="rp-cabecera rp-cabecera-fila">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <span>Turnos</span></p>
        <h1>Turnos</h1>
        <p className="rp-bajada">Abra el turno de su línea y registre desde la computadora o el celular, con la firma del jefe de turno. Producción revisa y aprueba al cierre.</p>
      </div>
      <form className="rp-acciones" action="/produccion/turnos">
        <label><span className="solo-lector">Fecha</span><input type="date" name="fecha" defaultValue={fecha} max={hoy} /></label>
        <button className="boton secundario boton-chico">Ver</button>
        {permisos.veBalance && <Link className="boton secundario" href={`/produccion/parte?fecha=${fecha}`}>Parte diario</Link>}
        {permisos.veBalance && <Link className="boton secundario" href={`/produccion/balance?fecha=${fecha}`}>Balance oficial</Link>}
      </form>
    </div>
  );
  if (error) return <section className="rp-pagina">{cabecera}<div className="mensaje-error">Falta aplicar en Supabase la migración de turnos (20270312000100_turnos_planta.sql).</div></section>;
  const turnos = (data ?? []) as unknown as TurnoPlanta[];
  const { data: ev } = turnos.length
    ? await supabase.from('eventos_turno').select('turno_id, tipo, kg, unidades, presentacion, clase, minutos, estimada, destino, anulado_en').in('turno_id', turnos.map((t) => t.id))
    : { data: [] };
  const cerrados = turnos.filter((t) => t.estado !== 'abierto').map((t) => t.id);
  const { data: sem } = cerrados.length && permisos.veBalance ? await supabase.rpc('semaforo_turnos', { p_turnos: cerrados }) : { data: [] };
  const semaforoDe = new Map(((sem ?? []) as { turno_id: string; semaforo: Semaforo; diferencia_pct: number | null; en_observacion: boolean }[]).map((x) => [x.turno_id, x]));
  const eventos = (ev ?? []) as unknown as (EventoTurno & { turno_id: string })[];
  const resumenDe = (id: string) => resumenEventos(eventos.filter((e) => e.turno_id === id));
  const olvidados = turnos.filter((t) => turnoOlvidado(t));
  const ayerDe = (f: string) => new Date(Date.parse(`${f}T00:00:00Z`) - 86_400_000).toISOString().slice(0, 10);

  return (
    <section className="rp-pagina">
      {cabecera}
      {silosSinContar.length > 0 && (
        <div className="cs-aviso">
          <strong>Conteo de silos de la semana: {silosSinContar.length === 1 ? 'falta 1 silo' : `faltan ${silosSinContar.length} silos`}</strong>
          <span>{silosSinContar.map((s) => s.codigo).join(', ')}. <Link href="/produccion/silos">Registrar conteo</Link></span>
        </div>
      )}
      {permisos.operaPlanta && <LineasAhora linea={sp.linea} cerrado={sp.cerrado} base="/produccion/turnos" />}
      <h2 className="tn-subtitulo">Turnos del día</h2>
      <div className="rp-cifras rp-cifras-3">
        <div><small>Abiertos ahora</small><strong className="verde">{turnos.filter((t) => t.estado === 'abierto').length}</strong><span>En todas las líneas</span></div>
        <div><small>Por aprobar</small><strong className={porAprobar ? 'oro' : undefined}>{porAprobar ?? 0}</strong><span>Cerrados en cualquier fecha</span></div>
        <div><small>Turnos del día</small><strong>{turnos.filter((t) => t.fecha === fecha).length}</strong><span>{fechaLarga(fecha)}</span></div>
      </div>
      {olvidados.length > 0 && (
        <div className="mensaje-error">
          {olvidados.length === 1 ? 'Un turno sigue abierto' : `${olvidados.length} turnos siguen abiertos`} más de 2 horas después de su hora de fin:{' '}
          {olvidados.map((t) => `${t.linea?.nombre} · ${t.turno?.nombre}`).join(', ')}. Pida al jefe de turno que lo cierre.
        </div>
      )}
      <p className="rp-dias">
        <Link href={`/produccion/turnos?fecha=${ayerDe(fecha)}`}>‹ Día anterior</Link>
        {fecha !== hoy && <Link href="/produccion/turnos">Hoy</Link>}
      </p>

      <div className="rp-tabla rp-tabla-turnos" role="table" aria-label="Turnos">
        <div className="rp-fila-tabla rp-encabezado" role="row">
          <span role="columnheader">Línea y turno</span><span role="columnheader">Jefe</span><span role="columnheader">Consumido</span>
          <span role="columnheader">Envasado</span><span role="columnheader">Mermas</span><span role="columnheader">Paradas</span>
          <span role="columnheader">Balance</span><span role="columnheader">Estado</span><span role="columnheader"><span className="solo-lector">Acciones</span></span>
        </div>
        {turnos.length === 0 ? (
          <p className="vacio-catalogo">No hay turnos este día. Las líneas los abren arriba, en «Líneas ahora».</p>
        ) : turnos.map((t) => {
          const est = enCorreccion(t) ? { texto: `En corrección hasta ${horaBolivia(t.correccion_hasta)}`, clase: 'oro' } : ESTADO_TURNO[t.estado];
          const r = resumenDe(t.id);
          return (
            <div key={t.id} className={`rp-fila-tabla${t.estado === 'cerrado' ? ' por-aprobar' : ''}`} role="row">
              <span role="cell" data-etiqueta="Línea y turno"><Link href={`/produccion/turnos/${t.id}`}><strong>{t.linea?.nombre} · {t.turno?.nombre}</strong></Link>
                <small>{t.fecha !== fecha ? `${fechaLarga(t.fecha)} · ` : ''}{horaBolivia(t.abierto_en)}{t.cerrado_en ? ` a ${horaBolivia(t.cerrado_en)}` : ' · abierto'}</small></span>
              <span role="cell" data-etiqueta="Jefe">{t.jefe_apertura?.nombre}{t.jefe_cierre && t.jefe_cierre.nombre !== t.jefe_apertura?.nombre ? <small>Cerró {t.jefe_cierre.nombre}</small> : null}</span>
              <span role="cell" data-etiqueta="Consumido">{kgTexto(r.soyaKg + r.subproductoKg + r.aditivosKg)}{r.aditivosKg > 0 ? <small>Aditivos {kgTexto(r.aditivosKg)}</small> : null}</span>
              <span role="cell" data-etiqueta="Envasado">{kgTexto(r.envasadoKg)}{unidadesTexto(r) ? <small>{unidadesTexto(r)}</small> : null}</span>
              <span role="cell" data-etiqueta="Mermas">{kgTexto(r.mermaKg + r.mermaEstimadaKg)}{r.mermaEstimadaKg > 0 ? <small>{kgTexto(r.mermaEstimadaKg)} estimadas</small> : null}</span>
              <span role="cell" data-etiqueta="Paradas" className={r.paradaMin > 0 ? 'oro' : undefined}>{r.paradaMin} min</span>
              <span role="cell" data-etiqueta="Balance">{(() => {
                const b = semaforoDe.get(t.id);
                if (!b) return <small>Al cerrar</small>;
                return <span className={`rp-pildora ${SEMAFORO[b.semaforo].clase === 'amarillo' ? 'oro' : SEMAFORO[b.semaforo].clase}`} title={b.en_observacion ? 'En observación' : undefined}>
                  {b.semaforo === 'sin_datos' ? 'Sin datos' : b.semaforo === 'incompleto' ? 'Incompleto' : b.semaforo === 'error_datos' ? 'Error de datos' : pct(b.diferencia_pct)}</span>;
              })()}</span>
              <span role="cell" data-etiqueta="Estado"><span className={`rp-pildora ${est.clase}`}>{est.texto}{t.estado === 'aprobado' && t.aprobador ? ` · ${t.aprobador.nombre}` : ''}</span>
                {turnoOlvidado(t) && <small className="oro">Sin cerrar a tiempo</small>}</span>
              <span role="cell" className="rp-celda-accion">
                {t.estado === 'cerrado' && permisos.apruebaTurnos
                  ? <FormularioAccion accion={aprobarTurno.bind(null, t.id)} boton="Aprobar" claseBoton="boton boton-chico">{null}</FormularioAccion>
                  : <Link href={`/produccion/turnos/${t.id}`} className="boton secundario boton-chico">Ver</Link>}
              </span>
            </div>
          );
        })}
      </div>
      <p className="ayuda">Balance: diferencia no explicada del turno (en materia seca en la línea de harina). Es de referencia; el oficial es el del día.</p>
    </section>
  );
}
