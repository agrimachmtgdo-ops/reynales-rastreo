'use client';
import { useRouter } from 'next/navigation';
import { useState, type FormEvent } from 'react';
import { fechaHoraBo } from '@/lib/fechas';
import { envases, kg } from '@/lib/almacenes';
import { leerKilos } from '@/lib/almacenesV22';
import { llamar, type FuncionAlmacen } from '../../almacen/v22/accion';

export interface SalidaPedida { id: string; codigo: string; producto: string; presentacion: string; kg: number; unidades: number | null; tipo: string; destinatario: string; motivo: string; pidio: string | null; pidio_id: string | null; estado: string; autorizo: string | null; referencia: string | null; creado_en: string }
const TIPOS: [string, string][] = [['muestra', 'Muestra'], ['merma', 'Merma'], ['rotura', 'Rotura'], ['reproceso', 'Reproceso'], ['otro', 'Otra']];

/** Salidas que no son venta ni despacho. Pedir y autorizar no mueve existencias: el egreso ocurre cuando Almacenes entrega. */
export default function SalidasEspeciales({ salidas, lotes, yo, autoriza, pide }: { salidas: SalidaPedida[]; lotes: { id: string; codigo: string; producto: string; granel: boolean }[]; yo: string | null; autoriza: boolean; pide: boolean }) {
  const router = useRouter(), vacio = { lote_id: '', tipo: '', cantidad: '', destinatario: '', motivo: '' }, [uid, setUid] = useState(() => crypto.randomUUID() as string), [v, setV] = useState(vacio), [ref, setRef] = useState<Record<string, string>>({}), [m, setM] = useState<{ mal: boolean; t: string } | null>(null), [va, setVa] = useState(false);
  const granel = lotes.find((l) => l.id === v.lote_id)?.granel ?? false;
  const hacer = async (fn: FuncionAlmacen, args: Record<string, unknown>, bien: string) => {
    if (va) return false;
    setVa(true); setM(null);
    try { const r = await llamar(fn, args); setM({ mal: !r.ok, t: r.ok ? bien : r.mensaje }); if (r.ok) router.refresh(); return r.ok; } catch { setM({ mal: true, t: 'No hay conexión. Pulse de nuevo: no se duplica.' }); return false; } finally { setVa(false); }
  };
  async function pedir(e: FormEvent) {
    e.preventDefault(); const n = leerKilos(v.cantidad);
    if (n == null || n <= 0) return setM({ mal: true, t: 'Escriba la cantidad.' });
    if (await hacer('alm_salida_pedir', { p_datos: { ...v, cantidad: n, uid } }, 'Salida pedida. La autoriza Gerencia o el administrador; Almacenes la entrega después.')) { setV(vacio); setUid(crypto.randomUUID()); }
  }
  return (<section id="salidas" aria-label="Salidas especiales"><h2>Salidas especiales</h2>
    <p className="detalle">Muestras, mermas, roturas y reprocesos. El saldo baja recién cuando Almacenes entrega lo autorizado.</p>
    {m && <p className={m.mal ? 'mensaje-error' : 'mensaje-ok'} role={m.mal ? 'alert' : 'status'}>{m.t}</p>}
    <div className="lista-solicitudes-ajuste">{salidas.map((s) => <article key={s.id} className="solicitud-ajuste pendiente"><div className="solicitud-cabeza"><div><strong>{s.codigo}</strong> · {s.producto}<div className="detalle">{TIPOS.find(([x]) => x === s.tipo)?.[1] ?? s.tipo} · {s.presentacion === 'granel' || s.unidades == null ? kg(Number(s.kg)) : `${envases(s.presentacion, s.unidades)} · ${kg(Number(s.kg))}`} · Recibe {s.destinatario}</div></div><span className="etiqueta">{s.estado === 'pedida' ? 'Por autorizar' : 'Por entregar'}</span></div>
      <p>«{s.motivo}»</p><p className="detalle">Pidió {s.pidio ?? 'sin dato'} el {fechaHoraBo(s.creado_en)}{s.autorizo ? ` · Autorizó ${s.autorizo} · ${s.referencia}` : ''}</p>
      {s.estado === 'pedida' && autoriza && s.pidio_id !== yo && <form className="fila-acciones" onSubmit={(e) => { e.preventDefault(); void hacer('alm_salida_autorizar', { p_id: s.id, p_referencia: (ref[s.id] ?? '').trim() }, 'Salida autorizada. Almacenes ya puede entregarla.'); }}><label>Referencia de la autorización<input required minLength={3} maxLength={80} value={ref[s.id] ?? ''} onChange={(e) => setRef({ ...ref, [s.id]: e.target.value })} /></label><button className="boton" disabled={va}>Autorizar</button></form>}</article>)}
      {!salidas.length && <p className="vacio-kx">No hay salidas especiales en curso.</p>}</div>
    {pide && <details><summary>Pedir una salida especial</summary><form className="formulario-rejilla" onSubmit={pedir}>
      <label>Lote<select required value={v.lote_id} onChange={(e) => setV({ ...v, lote_id: e.target.value })}><option value="">Seleccionar</option>{lotes.map((l) => <option key={l.id} value={l.id}>{l.codigo} · {l.producto}</option>)}</select></label>
      <label>Tipo<select required value={v.tipo} onChange={(e) => setV({ ...v, tipo: e.target.value })}><option value="">Seleccionar</option>{TIPOS.map(([id, n]) => <option key={id} value={id}>{n}</option>)}</select></label>
      <label>{granel ? 'Cantidad (kg)' : 'Envases completos'}<input required inputMode="decimal" autoComplete="off" value={v.cantidad} onChange={(e) => setV({ ...v, cantidad: e.target.value })} /></label>
      <label>Quién la recibe<input required minLength={3} maxLength={120} value={v.destinatario} onChange={(e) => setV({ ...v, destinatario: e.target.value })} /></label>
      <label>Motivo<input required minLength={10} maxLength={300} value={v.motivo} onChange={(e) => setV({ ...v, motivo: e.target.value })} /></label>
      <button className="boton" disabled={va}>{va ? 'Enviando…' : 'Pedir salida'}</button></form></details>}</section>);
}
