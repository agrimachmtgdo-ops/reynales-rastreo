import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { enCorreccion, horarioTurno, kgTexto, turnoAdmiteEventos } from '@/lib/turnos';
import { ASISTENCIA, ROL, hhTexto, type FilaPersonal, type OpcionesPersonal } from '@/lib/personalTurno';
import CamposPersonal from '../CamposPersonal';
import MarcoTurno, { cargarTurno, etapasEnProceso } from '../MarcoTurno';
import CamposEnProceso from '../CamposEnProceso';
import { guardarEnProcesoApertura, guardarPersonalTurno } from '../acciones';
import ExtrusorasTurno from '../ExtrusorasTurno';
import { cargarExtrusoras, rojoFenolDelTurno } from '../extrusoras';
import SeccionBorrador from '../SeccionBorrador';
import Link from 'next/link';
import TarjetaCancelar, { cargarCancelar } from '../TarjetaCancelar';
import { ofreceCancelar } from '@/lib/turnoCancelar';
import { cargarOperacion } from '../operacion/cargar';
import type { BorradorTurno } from '@/lib/borradorMermas';

export const dynamic = 'force-dynamic';

type Fila = { etapa_id: string; kg: number };

/**
 * Turno de la línea (diseño «Registro de turnos - v2 escritorio / celular (turno de la línea)»): cifras,
 * tipos de registro y lo registrado. T0: aviso amarillo desde 15 min después de la hora de fin; vencido a las 2 h.
 * T1b: producto en proceso al abrir (por etapa); si no se anota, vale lo que dejó el turno anterior al cerrar.
 */
export default async function PaginaTurno({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string; personal?: string; cancelar?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase)]);
  const t = datos.t;

  const operacion = await cargarOperacion(supabase, id, t.linea_id);
  let extra: React.ReactNode = null;
  // J2a: equipo y horas del turno (se corrige mientras el turno no esté aprobado).
  const [{ data: pt }, { data: op }, { data: bm }] = await Promise.all([
    supabase.rpc('personal_turno', { p_turno: id }),
    t.estado === 'aprobado' ? Promise.resolve({ data: null }) : supabase.rpc('personal_turno_opciones', { p_linea: t.linea_id }),
    // J3: borrador de mermas (líneas con cierre del día).
    supabase.rpc('borrador_mermas_turno', { p_turno: id }),
  ]);
  const borrador = bm as BorradorTurno | null;
  const personal = pt as { equipo: { id: string; nombre: string } | null; horas_hombre: number; personas: number; filas: FilaPersonal[] } | null;
  const opciones = op as OpcionesPersonal | null;
  const horario = horarioTurno(t);
  const seccionPersonal = personal ? (
    <details className="pl-apertura" id="equipo" open={!!sp.personal || (!operacion && personal.filas.length === 0 && !!opciones)}>
      <summary>Equipo y horas
        <small>{personal.filas.length
          ? `${personal.equipo?.nombre ?? 'Sin equipo'} · ${personal.personas} ${personal.personas === 1 ? 'persona' : 'personas'} · ${hhTexto(Number(personal.horas_hombre))}`
          : 'Sin anotar'}</small>
      </summary>
      {sp.personal && <div className="mensaje-error" role="alert">El turno se abrió, pero no se guardó el equipo: {sp.personal}. Corríjalo aquí.</div>}
      {opciones && horario ? (
        <FormularioAccion accion={guardarPersonalTurno.bind(null, id)} boton="Guardar equipo y horas" claseBoton="boton secundario">
          <CamposPersonal opciones={opciones} fijo={horario} iniciales={personal.filas} equipoInicial={personal.equipo?.id ?? null} />
          {t.estado === 'cerrado' && !enCorreccion(t) && <label>Motivo de la corrección *<input name="motivo_personal" required minLength={10} maxLength={300} autoComplete="off" /><small className="ayuda">El turno ya se entregó con firma: queda el dato anterior, su nombre y este motivo.</small></label>}
        </FormularioAccion>
      ) : (
        <ul className="jt-lista">{personal.filas.map((f) => (
          <li key={f.trabajador} className="jt-fila"><div className="jt-fila-cabeza"><span><b>{f.nombre}</b><small>{ROL[f.rol]} · {ASISTENCIA[f.asistencia]}</small></span><em>{String(f.horas).replace('.', ',')} h</em></div></li>
        ))}</ul>
      )}
    </details>
  ) : null;
  // Con la operación de turno encendida, el producto en proceso se declara por etapa en su propia sección.
  if (!operacion && turnoAdmiteEventos(t)) {
    const [etapas, { data: ape }, { data: prev }] = await Promise.all([
      etapasEnProceso(supabase, t.linea_id),
      supabase.from('en_proceso_turno').select('etapa_id, kg').eq('turno_id', id).eq('momento', 'apertura'),
      supabase.from('turnos_planta').select('id').eq('linea_id', t.linea_id).lt('abierto_en', t.abierto_en)
        .order('abierto_en', { ascending: false }).limit(1).maybeSingle(),
    ]);
    let filas = (ape ?? []) as Fila[];
    let origen: 'anotado' | 'anterior' | 'nada' = filas.length ? 'anotado' : 'nada';
    if (!filas.length && prev) {
      const { data: c } = await supabase.from('en_proceso_turno').select('etapa_id, kg').eq('turno_id', (prev as { id: string }).id).eq('momento', 'cierre');
      filas = (c ?? []) as Fila[];
      if (filas.length) origen = 'anterior';
    }
    const total = filas.reduce((s, x) => s + Number(x.kg), 0);
    if (etapas.length) {
      extra = (
        <details className="pl-apertura">
          <summary>Producto en proceso al abrir
            <small>{origen === 'anotado' ? `${kgTexto(total)} anotados`
              : origen === 'anterior' ? `${kgTexto(total)} que dejó el turno anterior`
              : 'Sin anotar'}</small>
          </summary>
          <FormularioAccion accion={guardarEnProcesoApertura.bind(null, id)} boton="Guardar en proceso" claseBoton="boton secundario">
            <CamposEnProceso etapas={etapas} valores={new Map(filas.map((x) => [x.etapa_id, Number(x.kg)]))} titulo="¿Cuánto producto había en la línea al empezar?"
              ayuda="Viene del cierre del turno anterior. Corríjalo solo si al empezar había otra cantidad; un cálculo a ojo basta." />
          </FormularioAccion>
        </details>
      );
    }
  }
  // Arranque y parada de cada extrusora, a mano: con la operación de turno encendida se anotan en «Máquinas».
  const [marcha, rojo] = await Promise.all([operacion ? null : cargarExtrusoras(supabase, id), permisos.registraLotes || t.estado !== 'abierto' ? null : rojoFenolDelTurno(supabase, id)]);
  const cv = await cargarCancelar(supabase, id, t.estado, permisos);
  const cancelar = ofreceCancelar(t.estado, cv) ? {
    tarjeta: sp.cancelar === '1' ? <TarjetaCancelar turnoId={id} nombre={`${t.linea?.nombre ?? ''} · ${t.turno?.nombre?.split(' - ')[0] ?? ''}`} fecha={t.fecha} v={cv} volver={`/planta/${id}`} registrado={`/planta/${id}#registrado`} abierto={t.estado === 'abierto'} /> : null,
  } : undefined;
  return <><AvisoLectura /><MarcoTurno datos={datos} cancelar={cancelar} activo="inicio" operacion={operacion} ok={sp.ok} soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance} extra={<>{permisos.registraLotes && <p><Link className="boton secundario" href={`/calidad/proceso?turno=${id}`}>Registrar rojo fenol y controles</Link></p>}{rojo && <p><Link className="boton secundario" href={`/planta/${id}/rojo-fenol`}>Registrar rojo fenol</Link></p>}{marcha && <ExtrusorasTurno turnoId={id} v={marcha} edita={t.estado === 'abierto' || enCorreccion(t)} />}{seccionPersonal}{borrador?.aplica && <SeccionBorrador turnoId={id} b={borrador} abierta={t.estado !== 'abierto' && !borrador.guardado_en} />}{extra}</>} /></>;
}
