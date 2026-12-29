import Link from 'next/link';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { Permisos } from '@/lib/perfiles';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { horaConDia } from '@/lib/turnos';
import type { CancelarVer } from '@/lib/turnoCancelar';
import { cancelarTurno } from './acciones';
import './cancelarTurno.css';

/** Lo que hace falta para ofrecer «Cancelar turno». Null si el usuario no puede o la base todavía no lo tiene. */
export async function cargarCancelar(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, turnoId: string, estado: string, permisos: Permisos): Promise<CancelarVer | null> {
  if (estado === 'aprobado' || !(permisos.esAdmin || permisos.perfiles.includes('produccion'))) return null;
  const { data } = await supabase.rpc('turno_cancelar_ver', { p_turno: turnoId });
  return (data as CancelarVer | null) ?? null;
}

/**
 * «Cancelar turno»: para el que se abrió por error. Sin registros, pide el motivo; con registros, dice cuáles son y quién los
 * cargó, y no deja cancelar.
 */
export default function TarjetaCancelar({ turnoId, nombre, fecha, v, volver, registrado, abierto }: {
  turnoId: string; /** «Harina · Mañana» */ nombre: string; fecha: string; v: CancelarVer; volver: string; /** Dónde se anulan los registros. */ registrado: string; abierto: boolean;
}) {
  return (
    <section className="tarjeta ct-tarjeta no-imprimir" id="cancelar" aria-labelledby="ct-titulo">
      <h2 id="ct-titulo">{v.impide ? 'Este turno todavía no se puede cancelar' : 'Cancelar turno'}</h2>
      <p>{v.abierto_por ? `Lo abrió ${v.abierto_por}, ${horaConDia(v.abierto_en, fecha)}.` : `Se abrió ${horaConDia(v.abierto_en, fecha)}.`}{' '}
        {v.registros.length ? `Tiene ${v.registros.length === 1 ? '1 registro' : `${v.registros.length} registros`}:`
          : v.impide ?? 'No tiene registros. Cancélelo solo si se abrió por error y nadie trabajó.'}</p>
      {v.registros.length > 0 && (<>
        <ul className="ct-registros">
          {v.registros.map((r) => <li key={r.id}><strong>{r.texto}</strong><span>{r.usuario ?? 'Usuario sin nombre'} · {horaConDia(r.en, fecha)}</span></li>)}
        </ul>
        <p>Si son reales, {abierto ? 'cierre el turno' : 'el turno queda como está'}. Si son falsos, anúlelos uno por uno y vuelva aquí.</p>
      </>)}
      {v.impide ? (
        <div className="ct-botones">
          {v.registros.length > 0 && <Link href={registrado} className="boton secundario">Ver lo registrado</Link>}
          <Link href={volver} className="boton secundario">Volver al turno</Link>
        </div>
      ) : (<>
        <FormularioAccion accion={cancelarTurno.bind(null, turnoId)} boton="Cancelar turno" claseBoton="boton peligro"
          confirmar={{ titulo: `¿Cancelar el turno ${nombre}?`, texto: 'La línea y el horario quedan libres. El turno pasa a «Cancelados» con su motivo. No se puede deshacer.', accion: 'Sí, cancelar turno', peligro: true }}>
          <label>Motivo <Req /><textarea name="motivo" required minLength={10} maxLength={300} rows={2} placeholder="Ej.: se abrió para practicar, nadie trabajó" /></label>
        </FormularioAccion>
        <Link href={volver} className="ct-volver">Volver sin cancelar</Link>
      </>)}
    </section>
  );
}
