import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { SELECT_TURNO, ESTADO_TURNO, fechaLarga, horaBolivia, type TurnoPlanta } from '@/lib/turnos';
import { aprobarTurno } from '@/app/planta/acciones';

export const dynamic = 'force-dynamic';

/** Producción → Turnos (diseño Subframe «Turnos - v1 escritorio»): turnos del día por línea, para revisar y aprobar. */
export default async function PaginaTurnos({ searchParams }: { searchParams: Promise<{ fecha?: string }> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const fecha = /^\d{4}-\d{2}-\d{2}$/.test(sp.fecha ?? '') && sp.fecha! <= hoy ? sp.fecha! : hoy;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { count: porAprobar }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('turnos_planta').select(SELECT_TURNO).or(`fecha.eq.${fecha},estado.eq.abierto`).order('fecha', { ascending: false }).order('abierto_en', { ascending: false }),
    supabase.from('turnos_planta').select('id', { count: 'exact', head: true }).eq('estado', 'cerrado'),
  ]);

  const cabecera = (
    <div className="rp-cabecera rp-cabecera-fila">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <span>Turnos</span></p>
        <h1>Turnos</h1>
        <p className="rp-bajada">Cada línea abre su turno en la tableta con la firma del jefe de turno. Producción revisa y aprueba al cierre.</p>
      </div>
      <form className="rp-acciones" action="/produccion/turnos">
        <label><span className="solo-lector">Fecha</span><input type="date" name="fecha" defaultValue={fecha} max={hoy} /></label>
        <button className="boton secundario boton-chico">Ver</button>
        {permisos.operaPlanta && <Link className="boton" href="/planta">Abrir la tableta</Link>}
      </form>
    </div>
  );
  if (error) return <section className="rp-pagina">{cabecera}<div className="mensaje-error">Falta aplicar en Supabase la migración de turnos (20270312000100_turnos_planta.sql).</div></section>;
  const turnos = (data ?? []) as unknown as TurnoPlanta[];
  const ayerDe = (f: string) => new Date(Date.parse(`${f}T00:00:00Z`) - 86_400_000).toISOString().slice(0, 10);

  return (
    <section className="rp-pagina">
      {cabecera}
      <div className="rp-cifras rp-cifras-3">
        <div><small>Abiertos ahora</small><strong className="verde">{turnos.filter((t) => t.estado === 'abierto').length}</strong><span>En todas las líneas</span></div>
        <div><small>Por aprobar</small><strong className={porAprobar ? 'oro' : undefined}>{porAprobar ?? 0}</strong><span>Cerrados en cualquier fecha</span></div>
        <div><small>Turnos del día</small><strong>{turnos.filter((t) => t.fecha === fecha).length}</strong><span>{fechaLarga(fecha)}</span></div>
      </div>
      <p className="rp-dias">
        <Link href={`/produccion/turnos?fecha=${ayerDe(fecha)}`}>‹ Día anterior</Link>
        {fecha !== hoy && <Link href="/produccion/turnos">Hoy</Link>}
      </p>

      <div className="rp-tabla rp-tabla-turnos" role="table" aria-label="Turnos">
        <div className="rp-fila-tabla rp-encabezado" role="row">
          <span role="columnheader">Línea y turno</span><span role="columnheader">Jefe</span><span role="columnheader">Novedades</span>
          <span role="columnheader">Estado</span><span role="columnheader"><span className="solo-lector">Acciones</span></span>
        </div>
        {turnos.length === 0 ? (
          <p className="vacio-catalogo">No hay turnos este día. Las líneas los abren desde la tableta.</p>
        ) : turnos.map((t) => {
          const est = ESTADO_TURNO[t.estado];
          return (
            <div key={t.id} className={`rp-fila-tabla${t.estado === 'cerrado' ? ' por-aprobar' : ''}`} role="row">
              <span role="cell" data-etiqueta="Línea y turno"><Link href={`/produccion/turnos/${t.id}`}><strong>{t.linea?.nombre} · {t.turno?.nombre}</strong></Link>
                <small>{t.fecha !== fecha ? `${fechaLarga(t.fecha)} · ` : ''}{horaBolivia(t.abierto_en)}{t.cerrado_en ? ` a ${horaBolivia(t.cerrado_en)}` : ' · abierto'}</small></span>
              <span role="cell" data-etiqueta="Jefe">{t.jefe_apertura?.nombre}{t.jefe_cierre && t.jefe_cierre.nombre !== t.jefe_apertura?.nombre ? <small>Cerró {t.jefe_cierre.nombre}</small> : null}</span>
              <span role="cell" data-etiqueta="Novedades">{t.novedades ?? '—'}</span>
              <span role="cell" data-etiqueta="Estado"><span className={`rp-pildora ${est.clase}`}>{est.texto}{t.estado === 'aprobado' && t.aprobador ? ` · ${t.aprobador.nombre}` : ''}</span></span>
              <span role="cell" className="rp-celda-accion">
                {t.estado === 'cerrado' && permisos.apruebaTurnos
                  ? <FormularioAccion accion={aprobarTurno.bind(null, t.id)} boton="Aprobar" claseBoton="boton boton-chico">{null}</FormularioAccion>
                  : <Link href={`/produccion/turnos/${t.id}`} className="boton secundario boton-chico">Ver</Link>}
              </span>
            </div>
          );
        })}
      </div>
      <p className="ayuda">El consumo, el envasado, las mermas y las paradas de cada turno se suman aquí cuando la tableta registre eventos (siguiente entrega).</p>
    </section>
  );
}
