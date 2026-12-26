import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { SELECT_EVENTO, fechaLarga, kgTexto, resumenEventos, turnoEstimado, unidadesTexto, type EventoTurno } from '@/lib/turnos';
import { cargarTurno } from '@/app/planta/MarcoTurno';
import ListaEventos from '@/app/planta/ListaEventos';
import OperacionTurno from '@/app/planta/operacion/OperacionTurno';
import { cargarOperacion } from '@/app/planta/operacion/cargar';
import '@/app/planta/turnoPlanta.css';

export const dynamic = 'force-dynamic';

/** Un turno visto por supervisión: la misma información del jefe, sin botones de registro. */
export default async function PaginaSupervisionTurno({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veBalance) redirect('/');
  const { t, vivo } = await cargarTurno(supabase, id);
  const [o, { data: ev }] = await Promise.all([cargarOperacion(supabase, id, t.linea_id), supabase.from('eventos_turno').select(SELECT_EVENTO).eq('turno_id', id).order('registrado_en')]);
  if (!o) redirect('/produccion/operacion');
  const eventos = (ev ?? []) as unknown as EventoTurno[], r = resumenEventos(eventos);
  const nombre = `${t.linea?.nombre ?? ''} · ${t.turno?.nombre?.split(' - ')[0] ?? ''}`;
  return (
    <>
    <AvisoLectura />
    <div className="tn-turno pt">
      <div className="rp-cabecera rp-cabecera-fila tn-cabeza"><div><p className="rp-migas"><Link href="/produccion/operacion">Operación en curso</Link> › <span>{nombre}</span></p><h1>{nombre}</h1>
        <p className="rp-bajada">{fechaLarga(t.fecha).replace(/^./, (c) => c.toUpperCase())} · Jefe de turno {t.jefe_apertura?.nombre} · Solo lectura</p></div>
        <div className="rp-acciones"><Link href={`/produccion/turnos/${id}`} className="boton secundario">Ver ficha</Link></div></div>
      <OperacionTurno datos={{ ...o, d: { ...o.d, puede: false } }} veFicha
        turno={{ id, linea_id: t.linea_id, fecha: t.fecha, linea: t.linea?.nombre ?? '', nombre: t.turno?.nombre?.split(' - ')[0] ?? '', abierto_en: t.abierto_en ?? null, jefe: t.jefe_apertura?.nombre ?? 'sin nombre', jefe_apertura_id: t.jefe_apertura_id ?? null, estado: t.estado, cerrado_en: t.cerrado_en ?? null, harina: turnoEstimado(t), factor: vivo?.est?.factor != null ? Number(vivo.est.factor) : null }}
        paradas={eventos.filter((e) => e.tipo === 'parada' && !e.anulado_en && e.parada_inicio).map((e) => ({ inicio: e.parada_inicio!, fin: e.parada_fin ?? null }))}
        cifras={{ envasado: kgTexto(r.envasadoKg), detalle: unidadesTexto(r) || 'Todavía sin envasado', paradaMin: r.paradaMin, paradas: r.paradas }}
        registro={null} bitacora={<section className="tarjeta ot-seccion"><div className="ot-cabeza"><h2>Bitácora del turno</h2></div><ListaEventos eventos={eventos} turnoId={id} anula={false} fecha={t.fecha} /></section>} />
    </div>
    </>
  );
}
