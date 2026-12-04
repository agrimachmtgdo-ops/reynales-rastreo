import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { SELECT_TURNO, horaBolivia, kwh, tituloTurno, type TurnoPlanta } from '@/lib/turnos';
import { cerrarTurno } from '../../acciones';
import CamposFirma from '../../CamposFirma';

export const dynamic = 'force-dynamic';

/** Cerrar y entregar el turno (diseño «Cerrar turno - v1 tableta»). */
export default async function PaginaCerrarTurno({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('turnos_planta').select(SELECT_TURNO).eq('id', id).maybeSingle();
  if (!data) notFound();
  const t = data as unknown as TurnoPlanta;
  if (t.estado !== 'abierto') redirect(`/planta/${id}`);
  const [{ data: equ }, { data: lect }, { data: jef }] = await Promise.all([
    supabase.from('equipos_planta').select('id, nombre').eq('linea_id', t.linea_id).eq('activo', true).eq('medidor_energia', true).order('nombre'),
    supabase.from('lecturas_energia_turno').select('equipo_id, lectura').eq('turno_id', id).eq('momento', 'apertura'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
  ]);
  const equipos = (equ ?? []) as { id: string; nombre: string }[];
  const inicio = new Map(((lect ?? []) as { equipo_id: string; lectura: number }[]).map((l) => [l.equipo_id, Number(l.lectura)]));
  const jefes = (jef ?? []) as { id: string; nombre: string }[];

  return (
    <>
      <header className="pl-turno-cabeza oscuro">
        <Link href={`/planta/${id}`} className="pl-boton-borde">‹ Seguir registrando</Link>
        <div>
          <small>{tituloTurno(t)} · desde {horaBolivia(t.abierto_en)}</small>
          <h1>Cerrar y entregar el turno</h1>
        </div>
      </header>

      <FormularioAccion accion={cerrarTurno.bind(null, id)} boton="Cerrar y firmar" claseBoton="boton pl-boton-grande" clase="pl-form-cierre">
          <div className="pl-cierre-datos">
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
            <h2>Novedades para el turno siguiente</h2>
            <label className="pl-novedades"><span className="solo-lector">Novedades</span>
              <textarea name="novedades" rows={4} maxLength={1000} placeholder="Ej. Extrusora 1 con ruido en el rodamiento; mantenimiento avisado." />
            </label>
            <p className="ayuda">El resumen del turno (consumo, envasado, mermas y paradas) aparece aquí cuando se registren los eventos, en la siguiente entrega.</p>
            <h2>Firma del jefe de turno que entrega</h2>
            <CamposFirma jefes={jefes} jefe={jefes.some((j) => j.id === t.jefe_apertura_id) ? t.jefe_apertura_id : undefined} />
            <p className="ayuda">Al cerrar, producción revisa y aprueba el turno. Solo administración puede reabrirlo, con motivo.</p>
          </div>
      </FormularioAccion>
    </>
  );
}
