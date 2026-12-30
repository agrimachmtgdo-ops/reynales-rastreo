import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaHoraBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { CARGOS_CALIDAD, type CargoCalidad } from '@/lib/calidadSalidas';
import SelectorCalidad from '@/componentes/SelectorCalidad';
import { candidatosCalidad } from '@/lib/calidadSalidasServidor';
import { asignarCargo, autorizarCalidad, autorizarRojoFenol, fijarControl, fijarValorControl } from './acciones';

import './controles.css';

export const dynamic = 'force-dynamic';

interface Control {
  clave: string; nombre: string; descripcion: string; fase: number; hallazgos: string | null; activo: boolean;
  /** Fase 2: umbral del control (horas, %, minutos); null si es solo un interruptor. */
  valor?: number | null; unidad?: string | null;
  ultimo: { activo: boolean | null; valor?: number | null; motivo: string; en: string; por: string | null } | null;
}

interface Revision { ok: boolean; texto: string }
interface PersonaCalidad { id: string; nombre: string; desde: string | null; motivo: string | null; cargo?: string | null }

const fecha = (s: string) => fechaHoraBo(s);

/**
 * Revisión de producción: controles que pueden frenar la planta. Nacen apagados; el administrador los enciende
 * uno por uno, con motivo, cuando la planta está lista (por ejemplo, la báscula de tolva pesando).
 */
export default async function PaginaControles() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { data: prep }, { data: cal }, { data: rf }] = await Promise.all([consultarPermisos(supabase), supabase.rpc('controles_produccion_lista'), supabase.rpc('turnos_02b_preparacion'), supabase.rpc('calidad_autorizados_lista'), supabase.rpc('calidad_rojo_fenol_autorizados_lista')]);
  if (!permisos.operaPlanta) redirect('/produccion/turnos');
  const historia = permisos.esAdmin ? await supabase.rpc('calidad_cargos_historia') : null;
  // Sin la migración 20280820000100 no hay cargos y la lista queda como antes.
  const cargos = historia && !historia.error && Array.isArray(historia.data) ? historia.data as CargoCalidad[] : null;
  const candidatos = permisos.esAdmin ? await candidatosCalidad(supabase) : null;
  const controles = (data ?? []) as Control[];
  const esAdmin = permisos.esAdmin;
  // Sin la migración 20280812000100 no vienen y no se muestran.
  const preparacion = (prep ?? {}) as Record<string, Revision[]>;
  // Permiso exclusivo de rojo fenol: hasta que la base lo tenga, no hay tarjeta.
  const deRojo = Array.isArray(rf) ? rf as { id: string; nombre: string; desde: string | null; motivo: string | null; ficha: boolean }[] : [];
  const conRojo = deRojo.filter((p) => p.desde), sinRojo = deRojo.filter((p) => !p.desde);
  const personas = Array.isArray(cal) ? cal as PersonaCalidad[] : [], autorizadas = personas.filter((p) => p.desde), libres = personas.filter((p) => !p.desde);
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <h1>Controles de producción</h1>
        <p className="rp-bajada">Cada control obliga a registrar algo que hoy se deduce. Nacen apagados: enciéndalos cuando la planta esté lista para cumplirlos. Cada cambio queda con nombre, fecha y motivo.</p>
      </div>
      {error ? <div className="mensaje-error">{error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div> : null}
      {controles.map((c) => (
        <article key={c.clave} className="tarjeta">
          <h2>{c.nombre} <span className={`etiqueta ${c.activo ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{c.activo ? 'Encendido' : 'Apagado'}</span></h2>
          <p>{c.descripcion}</p>
          {c.unidad ? <p><strong>Umbral: {c.valor == null ? '—' : c.valor.toLocaleString('es-BO')} {c.unidad}</strong> {c.activo ? '' : '(apagado: la alerta solo avisa)'}</p> : null}
          {(preparacion[c.clave]?.length ?? 0) > 0 && <div className="cp-antes"><h3>{c.activo ? 'Cómo está hoy' : 'Antes de encender'}</h3>
            <ul>{preparacion[c.clave]!.map((r) => <li key={r.texto} className={r.ok ? 'listo' : 'revisar'}><span aria-hidden="true">{r.ok ? '✓' : '!'}</span><span><span className="solo-lector">{r.ok ? 'Listo: ' : 'Por revisar: '}</span>{r.texto}</span></li>)}</ul>
            <p className="sf-gris">Rige solo para los turnos que se abran después de encenderlo.</p></div>}
          <p className="sf-gris">Fase {c.fase}{c.hallazgos ? ` · hallazgo ${c.hallazgos} de la revisión` : ''}
            {c.ultimo ? ` · ${c.ultimo.activo == null ? `umbral ${c.ultimo.valor?.toLocaleString('es-BO') ?? '—'}` : c.ultimo.activo ? 'encendido' : 'apagado'} el ${fecha(c.ultimo.en)} por ${c.ultimo.por ?? '—'}: «${c.ultimo.motivo}»` : ''}</p>
          {esAdmin && (
            <FormularioAccion accion={fijarControl.bind(null, c.clave, !c.activo)} boton={c.activo ? 'Apagar' : 'Encender'} clase="formulario-linea">
              <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder={c.activo ? 'Ej. La báscula de tolva está en reparación' : 'Ej. La báscula de tolva ya pesa cada día'} /></label>
            </FormularioAccion>
          )}
          {esAdmin && c.unidad && (
            <FormularioAccion accion={fijarValorControl.bind(null, c.clave)} boton="Cambiar umbral" clase="formulario-linea">
              <label>Umbral ({c.unidad})<input name="valor" required inputMode="decimal" defaultValue={c.valor ?? ''} /></label>
              <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Los turnos de la extrusora son de 12 h" /></label>
            </FormularioAccion>
          )}
        </article>
      ))}
      {esAdmin && personas.length > 0 && (
        <article className="tarjeta" id="calidad">
          <h2>Quién dictamina el HIS-EXT</h2>
          <p>Producción anota incidencias. El dictamen y la liberación de un lote de HIS-EXT son de las personas de esta lista.</p>
          {autorizadas.length === 0 ? <p className="mensaje-aviso">Todavía no hay nadie autorizado: ningún lote de HIS-EXT se puede dictaminar ni liberar.</p> : <ul className="cp-personas">{autorizadas.map((p) => (
            <li key={p.id}><p><strong>{p.nombre}</strong>{p.cargo ? ` · ${CARGOS_CALIDAD[p.cargo as keyof typeof CARGOS_CALIDAD] ?? p.cargo}` : ''} <span className="sf-gris">desde el {fecha(p.desde!)}: «{p.motivo}»</span></p>
              <FormularioAccion accion={autorizarCalidad.bind(null, false)} boton="Retirar" claseBoton="boton secundario" clase="formulario-linea"><input type="hidden" name="usuario" value={p.id} /><label>Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></li>))}</ul>}
          {libres.length > 0 && <FormularioAccion accion={autorizarCalidad.bind(null, true)} boton="Autorizar" clase="formulario-linea">
            <SelectorCalidad etiqueta="Persona" nombre="usuario" personas={libres} candidatos={candidatos} />
            <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Responsable de Calidad de la planta" /></label>
          </FormularioAccion>}
          {cargos && (
            <>
              <h3 className="cp-cargos">Titular y suplente de Calidad</h3>
              <p>Hay una sola persona por cargo. Los dos cargos hacen falta para encender «Calidad obligatoria» en Existencias. Para reemplazar a alguien, primero retírelo. Nadie libera ni dictamina un lote en cuya producción trabajó, aunque tenga el cargo.</p>
              {(Object.keys(CARGOS_CALIDAD) as (keyof typeof CARGOS_CALIDAD)[]).map((c) => {
                const actual = autorizadas.find((p) => p.cargo === c);
                return actual ? <p key={c}><strong>{CARGOS_CALIDAD[c]}:</strong> {actual.nombre}</p> : (
                  <FormularioAccion key={c} accion={asignarCargo.bind(null, c)} boton={`Designar ${CARGOS_CALIDAD[c].toLowerCase()}`} clase="formulario-linea">
                    <SelectorCalidad etiqueta={CARGOS_CALIDAD[c]} nombre="usuario" personas={personas.filter((p) => !p.cargo)} candidatos={candidatos} />
                    <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Designación de Gerencia" /></label>
                  </FormularioAccion>);
              })}
              {cargos.length > 0 && <details className="agregar"><summary>Historia de los cargos</summary><ul className="cp-personas">{cargos.map((h) => (
                <li key={`${h.cargo}-${h.desde}`}><p><strong>{CARGOS_CALIDAD[h.cargo as keyof typeof CARGOS_CALIDAD] ?? h.cargo}: {h.nombre}</strong> desde el {fecha(h.desde)}{h.designo ? `, designó ${h.designo}` : ''}: «{h.motivo}»
                  {h.hasta ? ` · hasta el ${fecha(h.hasta)}${h.retiro ? `, retiró ${h.retiro}` : ''}${h.motivo_retiro ? `: «${h.motivo_retiro}»` : ''}` : ' · vigente'}</p></li>))}</ul></details>}
            </>
          )}
        </article>
      )}
      {esAdmin && deRojo.length > 0 && (
        <article className="tarjeta" id="rojo-fenol">
          <h2>Quién anota rojo fenol desde la tableta</h2>
          <p>Permiso exclusivo para el jefe de turno o el personal que solo usa la tableta: anota pruebas de rojo fenol en su turno y mientras está en curso. No libera lotes, no corrige y no da otro acceso.</p>
          {conRojo.length === 0 ? <p className="mensaje-aviso">Todavía no hay nadie con este permiso.</p> : <ul className="cp-personas">{conRojo.map((p) => (
            <li key={p.id}><p><strong>{p.nombre}</strong> <span className="sf-gris">desde el {fecha(p.desde!)}: «{p.motivo}»</span></p>
              {!p.ficha && <p className="mensaje-aviso">No tiene ficha en Personal: sin ella no se sabe cuál es su turno y no podrá anotar.</p>}
              <FormularioAccion accion={autorizarRojoFenol.bind(null, false)} boton="Retirar" claseBoton="boton secundario" clase="formulario-linea"><input type="hidden" name="usuario" value={p.id} /><label>Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></li>))}</ul>}
          {sinRojo.length > 0 && <FormularioAccion accion={autorizarRojoFenol.bind(null, true)} boton="Dar permiso" clase="formulario-linea">
            <label>Persona<select name="usuario" required defaultValue=""><option value="" disabled>— Elija —</option>{sinRojo.map((p) => <option key={p.id} value={p.id}>{p.nombre}{p.ficha ? '' : ' (sin ficha en Personal)'}</option>)}</select></label>
            <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Jefe de turno de harina" /></label>
          </FormularioAccion>}
        </article>
      )}
      {!esAdmin && <p className="sf-gris">Solo el administrador enciende o apaga los controles.</p>}
    </section>
    </>
  );
}
