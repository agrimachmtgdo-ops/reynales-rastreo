'use client';
import { useId, useState, useTransition } from 'react';
import { aplicarCorreccion, previaCorreccion, type DatosCorreccion, type DatosHis } from '@/app/planta/accionesRevision';
import { cambia, lineasImpacto, resumenImpacto, textoMaximo, type HorasMaximas, type LineaImpacto, type PreviaLista } from '@/lib/previaCorreccion';
import { kg1 } from '@/lib/revisionHise';

const HIS: DatosHis = { metodo: '', kg: '', unidades: '', peso_unidad_kg: '', fundamento: '', es_total: '1' };
const GRUPOS: LineaImpacto['grupo'][] = ['Materia prima', 'Harina', 'Envasado', 'Despachos'];
const valor = (n: number | null) => (n == null ? '—' : kg1(n));

/**
 * Calcula una corrección antes de hacerla: horas de cada extrusora, HIS-EXT y silo de la soya. Muestra lo que cambiaría en
 * materia prima, harina, lotes, envasado y despachos. Solo registra si el turno está en corrección, y solo lo que se vio.
 */
export default function VistaPreviaCorreccion({ turnoId, equipos, hisPendiente, soya, enCorreccion }: {
  turnoId: string; equipos: HorasMaximas[]; hisPendiente: boolean; /** Un solo tramo confirmado y a qué silos podría pasar. */ soya: { fila: string; actual: string; opciones: { id: string; codigo: string }[] } | null; enCorreccion: boolean;
}) {
  const vacio = (): DatosCorreccion => ({ horas: Object.fromEntries(equipos.map((e) => [e.equipo_id, { horas: '', arranque: '', parada: '' }])), his: HIS, soya: soya ? { fila: soya.fila, silo: '', motivo: '' } : null });
  const [d, setD] = useState<DatosCorreccion>(vacio), [p, setP] = useState<PreviaLista | null>(null), [aviso, setAviso] = useState<{ ok: boolean; mensaje: string } | null>(null), [ocupado, empezar] = useTransition();
  const id = useId(), cambiar = (x: Partial<DatosCorreccion>) => { setD((y) => ({ ...y, ...x })); setP(null); setAviso(null); };
  const hora = (e: string, k: 'horas' | 'arranque' | 'parada', v: string) => cambiar({ horas: { ...d.horas, [e]: { ...d.horas[e]!, [k]: v } } });
  const pedir = (tarea: () => Promise<void>) => empezar(async () => { try { await tarea(); } catch { setAviso({ ok: false, mensaje: 'No se pudo completar y no se registró nada. Lo escrito sigue aquí.' }); } });
  const ver = () => pedir(async () => { const r = await previaCorreccion(turnoId, d); if (r.ok) { setP(r.previa); setAviso(null); } else { setP(null); setAviso(r); } });
  const aplicar = () => pedir(async () => { const r = await aplicarCorreccion(turnoId, d, p!.huella); setAviso(r); setP(null); if (r.ok) setD(vacio()); });
  const lineas = p ? lineasImpacto(p) : [], excede = p?.horas.filter((h) => h.definitivo && Number(h.exceso_h) > 0) ?? [], provisional = p?.horas.some((h) => !h.definitivo);
  return (
    <section className="rv-tarjeta vp no-imprimir" id="vista-previa" aria-labelledby={`${id}-t`}>
      <div className="rv-tarjeta-cabeza"><h3 id={`${id}-t`}>Vista previa de una corrección</h3><span className="rv-nota">Calcula sin registrar nada</span></div>
      <fieldset disabled={ocupado}><legend>Horas de cada extrusora</legend>
        {equipos.map((e) => (
          <div key={e.equipo_id} className="vp-equipo"><p><strong>{e.nombre}</strong> <span className="hs-suave">Anotadas {e.horas == null ? 'sin dato' : `${Number(e.horas).toLocaleString('es-BO')} h`}. {textoMaximo(e)}</span></p>
            <label>Horas corregidas<input value={d.horas[e.equipo_id]!.horas} onChange={(x) => hora(e.equipo_id, 'horas', x.target.value)} inputMode="decimal" maxLength={5} autoComplete="off" placeholder={`Ej. ${Number(e.maximo_h).toLocaleString('es-BO')}`} /></label>
            <label>Arranque (opcional)<input type="time" value={d.horas[e.equipo_id]!.arranque} onChange={(x) => hora(e.equipo_id, 'arranque', x.target.value)} /></label>
            <label>Parada (opcional)<input type="time" value={d.horas[e.equipo_id]!.parada} onChange={(x) => hora(e.equipo_id, 'parada', x.target.value)} /></label>
          </div>
        ))}
      </fieldset>
      {hisPendiente && (
        <fieldset disabled={ocupado}><legend>HIS-EXT del turno</legend>
          <div className="vp-equipo">
            <label>Qué se declararía<select value={d.his.metodo} onChange={(x) => cambiar({ his: { ...d.his, metodo: x.target.value } })}><option value="">No calcular</option><option value="no_usado">No se usó</option><option value="pesado">Se pesó</option><option value="estimado">Estimado</option></select></label>
            {(d.his.metodo === 'pesado' || d.his.metodo === 'estimado') && <label>Kilos<input value={d.his.kg} onChange={(x) => cambiar({ his: { ...d.his, kg: x.target.value } })} inputMode="decimal" maxLength={9} autoComplete="off" /></label>}
            {d.his.metodo && <label className="vp-ancho">Cómo se sabe<input value={d.his.fundamento} onChange={(x) => cambiar({ his: { ...d.his, fundamento: x.target.value } })} maxLength={200} autoComplete="off" /></label>}
          </div>
        </fieldset>
      )}
      {soya && d.soya && soya.opciones.length > 0 && (
        <fieldset disabled={ocupado}><legend>Silo de la soya</legend>
          <div className="vp-equipo">
            <label>Hoy sale de {soya.actual}<select value={d.soya.silo} onChange={(x) => cambiar({ soya: { ...d.soya!, silo: x.target.value } })}><option value="">No cambiar</option>{soya.opciones.map((o) => <option key={o.id} value={o.id}>{o.codigo}</option>)}</select></label>
            {d.soya.silo && <label className="vp-ancho">Motivo *<input value={d.soya.motivo} onChange={(x) => cambiar({ soya: { ...d.soya!, motivo: x.target.value } })} minLength={5} maxLength={300} autoComplete="off" /></label>}
          </div>
        </fieldset>
      )}
      {aviso && <p role={aviso.ok ? 'status' : 'alert'} className={aviso.ok ? 'mensaje-ok' : 'mensaje-error'}>{aviso.mensaje}</p>}
      {p && (
        <div className="vp-resultado" role="region" aria-label="Resultado de la vista previa">
          <ul className="vp-resumen">{resumenImpacto(p).map((x) => <li key={x}>{x}</li>)}</ul>
          {excede.map((h) => <p key={h.equipo_id} className="rv-alerta-linea rojo">{h.nombre}: aun corregidas, las horas pasan lo posible. {textoMaximo(h)}.</p>)}
          {provisional && <p className="rv-alerta-linea ambar">Resultado provisional: hay paradas sin su inicio o su fin. Complételas antes de registrar la corrección.</p>}
          <table className="hs-libro"><thead><tr><th scope="col">Cantidad</th><th scope="col" className="num">Ahora</th><th scope="col" className="num">Después</th></tr></thead>
            {GRUPOS.map((g) => { const xs = lineas.filter((l) => l.grupo === g); return (
              <tbody key={g}><tr><th scope="rowgroup" colSpan={3} className="vp-grupo">{g}</th></tr>
                {xs.length ? xs.map((l) => <tr key={l.concepto} className={cambia(l) ? 'vp-cambia' : undefined}><th scope="row">{l.concepto}</th><td className="num">{valor(l.antes)}</td><td className="num">{valor(l.despues)}</td></tr>) : <tr><td colSpan={3} className="hs-suave">Sin registros de este turno</td></tr>}</tbody>); })}
          </table>
          {p.devolver && <p className="rv-nota">Para registrarla, el turno se devuelve primero a su jefe. Vuelva a calcular después: si algo cambió, no se registra.</p>}
        </div>
      )}
      <div className="dh-botones">
        <button type="button" className={p && !p.devolver ? 'boton secundario' : 'boton'} disabled={ocupado} onClick={ver}>{ocupado && !p ? 'Calculando…' : p ? 'Calcular de nuevo' : 'Calcular el impacto'}</button>
        {p && !p.devolver && enCorreccion && <button type="button" className="boton" disabled={ocupado} onClick={aplicar}>{ocupado ? 'Registrando…' : 'Registrar esta corrección'}</button>}
      </div>
    </section>
  );
}
