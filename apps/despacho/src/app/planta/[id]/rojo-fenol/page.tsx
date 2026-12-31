import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { puntosProceso, TOLERANCIA_TARDIA_MIN } from '@/lib/calidadOperativa';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { nombreRojoFenol } from '@/lib/calidad';
import { FormularioRojo } from '@/app/(panel)/calidad/proceso/FormularioMuestra';
import '@/app/(panel)/calidad/calidad.css';
import { rojoFenolDelTurno } from '../../extrusoras';

export const dynamic = 'force-dynamic';

/** Rojo fenol desde la tableta: solo para quien tiene el permiso exclusivo, en su turno y mientras dura. La base lo vuelve a comprobar al guardar. */
export default async function PaginaRojoFenol({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ equipo?: string }> }) {
  const [{ id }, { equipo: pedido }] = [await params, await searchParams];
  const supabase = await crearClienteServidor();
  const [r, { data: sesion }] = await Promise.all([rojoFenolDelTurno(supabase, id), supabase.auth.getUser()]);
  if (!r) redirect(`/planta/${id}`);
  const puntos = puntosProceso([r.turno], new Date().getTime());
  const punto = puntos.find((p) => p.equipo?.id === pedido) ?? puntos[0]!;
  const e = punto.equipo!;
  return (
    <div className="cal-pagina">
      <AvisoLectura />
      <header className="cal-cabecera"><div>
        <p className="cal-migas"><Link href={`/planta/${id}`}>‹ Volver al turno</Link></p>
        <h1>Rojo fenol</h1>
        <p className="cal-bajada">{r.turno.linea_nombre} · {r.turno.turno} del {fechaBo(r.turno.fecha)} · una prueba por extrusora cada {r.turno.intervalo} min</p>
      </div></header>
      <nav className="cal-lista" aria-label="Extrusoras del turno"><ul>
        {puntos.map((p) => <li key={p.clave}><Link className={`cal-pendiente ${p.situacion.tipo === 'atrasado' ? 'pendiente' : p.situacion.tipo === 'al_dia' ? 'ok' : p.situacion.tipo === 'sin_horario' ? 'alerta' : ''}`} href={`/planta/${id}/rojo-fenol?equipo=${p.equipo!.id}`} aria-current={p === punto ? 'page' : undefined}>
          <strong>{p.equipo!.nombre}</strong><small>{p.situacion.texto}</small></Link></li>)}
      </ul></nav>
      <section className="cal-tarjeta" aria-label="Registrar prueba">
        <h2>{e.desviacion ? `Contramuestra de ${e.nombre}` : e.nombre}</h2>
        <p className="ayuda-campo">{e.ultima ? `Última prueba: ${fechaHoraBo(e.ultima)}, ${nombreRojoFenol(e.resultado ?? '')}.` : 'Todavía sin pruebas en este turno.'}</p>
        {e.desviacion && <p className="mensaje-aviso">La prueba anterior salió observada. Esta muestra queda como su contramuestra; la desviación la cierra Calidad.</p>}
        {e.sin_trabajo ? <p className="mensaje-aviso">El turno declaró que esta extrusora no trabajó.</p>
          : <FormularioRojo key={`${e.id}:${e.ultima ?? ''}`} usuario={sesion.user?.id ?? ''} turno={{ id, lotes: e.desviacion ? [] : r.turno.lotes, equipo: { id: e.id, nombre: e.nombre } }} tolerancia={r.tolerancia ?? TOLERANCIA_TARDIA_MIN} sinFotos
              desviacion={e.desviacion ?? null} />}
      </section>
    </div>
  );
}
