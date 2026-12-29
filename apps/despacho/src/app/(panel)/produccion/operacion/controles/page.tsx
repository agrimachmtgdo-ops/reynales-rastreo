import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { rangoTexto } from '@/lib/operacionTurno';
import { EditarControl, NuevoControl, type ControlLista } from './Formulario';
import '@/app/planta/operacion/operacionTurno.css';

export const dynamic = 'force-dynamic';

/** Catálogo de controles técnicos por línea. Cada cambio es una versión nueva. */
export default async function PaginaControlesTecnicos() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veBalance) redirect('/');
  const [{ data, error }, { data: li }, { data: eq }] = await Promise.all([
    supabase.rpc('op_controles_lista'),
    supabase.from('lineas_planta').select('id, nombre').eq('activo', true).order('orden'),
    supabase.from('equipos_planta').select('id, nombre, linea_id').eq('activo', true).order('nombre'),
  ]);
  const todos = (data ?? []) as ControlLista[], lineas = (li ?? []) as { id: string; nombre: string }[], equipos = (eq ?? []) as { id: string; nombre: string; linea_id: string }[];
  const vigentes = todos.filter((c) => !c.vigente_hasta), anteriores = todos.filter((c) => c.vigente_hasta);
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina ot">
      <div className="rp-cabecera"><p className="rp-migas"><Link href="/produccion/operacion">Operación en curso</Link> › <span>Controles técnicos</span></p><h1>Controles técnicos</h1><p className="rp-bajada">Qué se mide en cada línea, con qué instrumento y qué documento lo autoriza. Un valor fuera de rango advierte y pide la acción tomada; no detiene el turno.</p></div>
      {error ? <p className="tarjeta">Esta función todavía no está habilitada.</p> : <>
        <section className="tarjeta ot-seccion"><div className="ot-cabeza"><h2>Agregar un control</h2></div><NuevoControl lineas={lineas} equipos={equipos} /></section>
        <section className="tarjeta ot-seccion"><div className="ot-cabeza"><h2>Vigentes</h2></div>
          {!vigentes.length ? <p className="ayuda">Todavía no hay controles configurados.</p> : <ul className="ot-lista">{vigentes.map((c) => (
            <li key={c.id}><div><b>{c.nombre}</b> · {c.linea}{c.equipo ? ` · ${c.equipo}` : ''}<small>{c.instrumento} · {rangoTexto(c)} · {c.frecuencia_min ? `cada ${c.frecuencia_min} min` : 'sin frecuencia aprobada'} · {c.procedimiento} · desde el {fechaHoraBo(c.vigente_desde)}{c.creado_por ? `, ${c.creado_por}` : ''}</small></div>
              <EditarControl c={c} lineas={lineas} equipos={equipos} /></li>))}</ul>}</section>
        {anteriores.length > 0 && <section className="tarjeta ot-seccion"><details className="ot-historial"><summary>Versiones anteriores ({anteriores.length})</summary><ul>{anteriores.map((c) => <li key={c.id}><span><b>{c.nombre}</b> · {c.linea} · {rangoTexto(c)}</span><small>Del {fechaHoraBo(c.vigente_desde)} al {fechaHoraBo(c.vigente_hasta)} · {c.motivo_retiro}</small></li>)}</ul></details></section>}
      </>}
    </section>
    </>
  );
}
