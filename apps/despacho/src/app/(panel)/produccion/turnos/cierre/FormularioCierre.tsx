'use client';
import { useMemo, useRef, useState, useTransition, type FormEvent, type ReactNode } from 'react';
import type { ResultadoFormulario } from '@/componentes/errorCampo';
import { previsualizarCierreDia, registrarCierreDeclarado } from '@/app/planta/acciones';
import { alertasCierre, balanceCaptura, faltaCierre, filasCierre, kgTexto as kg, pesoCierre, pesoConSigno, type ConceptoCierre, type PesajesDia, type ResumenCierre, type TramoSinTurno } from '@/lib/cierreCaptura';
import type { UnidadBorrador } from '@/lib/borradorMermas';
import BalanceDia from './BalanceDia';
import MovimientosCierre from './MovimientosCierre';
import RepartoVivo from './RepartoVivo';
import TablaCierre from './TablaCierre';

interface Props {
  lineaId: string; fecha: string; fechaTexto: string; hoy: string; uid: string;
  conceptos: ConceptoCierre[]; dia: PesajesDia; etapas: { id: string; nombre: string }[]; unidades: Record<string, UnidadBorrador>;
  envasadoKg: number; planPct: number | null; medir: boolean; conPesaje: boolean;
  turnos: { turno_id: string; nombre: string; envasado_kg: number; guardado_en: string | null; cantidades: Record<string, number> }[];
  sinTurno: TramoSinTurno[]; personal: { id: string; nombre: string; puesto: string | null }[]; jefes: { id: string; nombre: string }[];
  silos: { id: string; texto: string }[]; siloPorDefecto: string;
  /** Falso para quien solo consulta. `espera` dice por qué todavía no se puede firmar; los pesajes sí se pueden ir anotando. */
  opera: boolean; espera: string | null;
  antes: ReactNode; despues: ReactNode; control: ReactNode;
}
const ID = 'cierre-dia';
const ERROR_ENVIO: ResultadoFormulario = { ok: false, mensaje: 'No se pudo completar por un error de conexión. Sus datos siguen en el formulario; intente de nuevo.' };

/**
 * Cierre del día de Yacuiba. Los pesajes se guardan uno por uno en la base y no mueven inventario; para registrar, primero
 * se ven los movimientos que hará el cierre y luego se confirman.
 */
export default function FormularioCierre(p: Props) {
  const { medir, envasadoKg } = p;
  const form = useRef<HTMLFormElement>(null);
  const [uid] = useState(p.uid);
  const [medidoTexto, setMedidoTexto] = useState('');
  const [procesoTexto, setProcesoTexto] = useState('');
  const [intento, setIntento] = useState(false);
  const [estado, setEstado] = useState<ResultadoFormulario | null>(null);
  const [errores, setErrores] = useState<Record<string, string>>({});
  const [resumen, setResumen] = useState<ResumenCierre | null>(null);
  const [ocupado, empezar] = useTransition();

  const filas = useMemo(() => filasCierre(p.conceptos, p.dia), [p.conceptos, p.dia]);
  const medidoKg = medir ? pesoCierre(medidoTexto) : null;
  const procesoKg = medir ? pesoConSigno(procesoTexto) : null;
  const b = balanceCaptura(filas, envasadoKg, medidoKg != null && medidoKg > 0 ? medidoKg : null, medir, Number.isNaN(procesoKg) ? null : procesoKg);
  const alertas = alertasCierre(filas, b, envasadoKg, p.planPct);
  const sinPesajes = b.confirmados === b.total && filas.every((x) => x.pesajes.length === 0);

  const enfocar = (nombre: string) => { const c = form.current?.elements.namedItem(nombre); if (c instanceof HTMLElement) c.focus(); };
  /** Mensaje y, si se sabe cuál es, junto al campo. Nada de lo escrito se borra. */
  const avisar = (r: ResultadoFormulario) => {
    setEstado(r);
    setErrores(!r.ok && r.campo ? { [r.campo]: r.errorCampo ?? r.mensaje } : {});
    if (r.campo) enfocar(r.campo); else form.current?.scrollIntoView?.({ block: 'start' });
  };
  const enviar = (accion: (d: FormData) => Promise<void>) => {
    const datos = new FormData(form.current!);
    setEstado(null);
    setErrores({});
    empezar(async () => { try { await accion(datos); } catch { setResumen(null); avisar(ERROR_ENVIO); } });
  };

  function revisar(e: FormEvent) {
    e.preventDefault();
    const falta = faltaCierre(filas);
    if (falta) {
      setIntento(true);
      setErrores({});
      setEstado(null);
      document.getElementById(`agregar-${falta.id}`)?.focus();
      return;
    }
    const vacios = Array.from(form.current!.querySelectorAll<HTMLInputElement | HTMLSelectElement>('input[required], select[required]')).filter((c) => c.value.trim() === '').map((c) => c.name);
    const sinPrueba = b.grupos.merma_real.kg > 0 && String(new FormData(form.current!).get('novedades') ?? '').trim().length < 10;
    if (vacios.length || sinPrueba) {
      setErrores({ ...Object.fromEntries(vacios.map((c) => [c, 'Dato obligatorio.'])), ...(sinPrueba ? { novedades: 'Escriba cómo se comprobó la merma real (pesaje, humedad, acta).' } : {}) });
      setEstado({ ok: false, mensaje: 'Complete los datos marcados.' });
      enfocar(vacios[0] ?? 'novedades');
      return;
    }
    enviar(async (d) => {
      const r = await previsualizarCierreDia(p.lineaId, p.fecha, d);
      if (r.ok && r.resumen) setResumen(r.resumen); else avisar(r);
    });
  }
  const confirmar = () => {
    const huella = resumen!.huella;
    enviar(async (d) => {
      const r = await registrarCierreDeclarado(p.lineaId, p.fecha, huella, d);
      setResumen(null);
      avisar(r);
    });
  };
  const inv = (campo: string) => (errores[campo] ? { 'aria-invalid': true as const, 'aria-describedby': `error-${campo}` } : {});
  const falta = (campo: string) => errores[campo] && <span id={`error-${campo}`} className="error-campo">{errores[campo]}</span>;

  const firma = p.opera && !p.espera;
  let n = 2;
  return (
    <div className="cd-columnas cd-captura">
      <div className="cd-principal">
        <div className="cd-tira" aria-hidden="true">
          <span>Envasado <strong>{kg(envasadoKg)}</strong></span>
          <span>Confirmados <strong>{b.confirmados} de {b.total}</strong></span>
          <span>Consumo <strong>{b.completo ? kg(b.base) : 'Pendiente'}</strong></span>
        </div>
        {p.antes}
        <TablaCierre titulo="2. Subproductos, descartes y mermas" filas={filas} b={b} hoy={p.hoy} falta={intento ? faltaCierre(filas)?.mensaje ?? null : null} edita={p.opera ? { lineaId: p.lineaId, fecha: p.fecha, etapas: p.etapas, personal: p.personal } : undefined} />
        {!firma && <p className="mensaje-aviso">{p.espera ?? 'El cierre del día lo registra el jefe de día (tableta de planta, producción o el administrador).'}</p>}
        {firma && <form ref={form} id={ID} className="cd-form" onSubmit={revisar} noValidate
          onChange={(ev) => { const c = (ev.target as unknown as { name?: string }).name; if (c && errores[c]) setErrores(({ [c]: _, ...resto }) => resto); }}>
          <input type="hidden" name="uid" value={uid} />
          {medir && (
            <section className="cd-tarjeta">
              <h2>{++n}. Soya medida <small>· obligatoria</small></h2>
              <div className="cd-tres">
                <label>Kg que salieron del silo
                  <span className="cd-kg"><input name="consumo_kg" inputMode="decimal" autoComplete="off" required value={medidoTexto} onChange={(e) => setMedidoTexto(e.target.value)} {...inv('consumo_kg')} /><small>kg</small></span>{falta('consumo_kg')}
                </label>
                <label>Cómo se midió
                  <select name="consumo_fuente" defaultValue="tolva">
                    <option value="tolva">Báscula de tolva</option>
                    <option value="nivel_silo">Nivel del silo (altura)</option>
                    <option value="bascula">Báscula</option>
                    <option value="otro">Otra forma (escríbala)</option>
                  </select>
                </label>
                <label>Variación de producto en proceso (opcional)
                  <span className="cd-kg"><input name="consumo_proceso" autoComplete="off" value={procesoTexto} onChange={(e) => setProcesoTexto(e.target.value)} placeholder="+ quedó más, − quedó menos" {...inv('consumo_proceso')} /><small>kg</small></span>{falta('consumo_proceso')}
                </label>
                <label>Nota de la medición (opcional)<input name="consumo_nota" maxLength={300} autoComplete="off" /></label>
              </div>
              <small className="ayuda">Lo medido es lo que se descuenta del silo. La diferencia con lo calculado queda pendiente de investigación: no es merma. La variación en proceso solo la explica, no mueve inventario.</small>
            </section>
          )}
          {p.conPesaje && (
            <RepartoVivo formId={ID} pesos={filas.filter((x) => x.kg).map((x) => ({ motivo_id: x.id, kg: x.kg! }))}
              motivos={Object.fromEntries(filas.map((c) => [c.id, { nombre: c.nombre, unidad: p.unidades[c.id] ?? 'bolsa', reproceso: c.clase === 'reproceso' }]))} turnos={p.turnos} />
          )}
          <section className="cd-tarjeta">
            <h2>{++n}. Respaldo y firma del jefe de día</h2>
            <div className="cd-tres">
              {sinPesajes && p.conPesaje && <label>Quién comprobó los ceros
                <select name="pesado_por" required defaultValue="" {...inv('pesado_por')}>
                  <option value="">Elija…</option>
                  {p.personal.map((x) => <option key={x.id} value={x.id}>{x.nombre}{x.puesto ? ` · ${x.puesto}` : ''}</option>)}
                </select>{falta('pesado_por')}
              </label>}
              {sinPesajes && p.conPesaje && <label>Cuándo se comprobó<input type="datetime-local" name="pesado_en" required min={`${p.fecha}T00:00`} {...inv('pesado_en')} />{falta('pesado_en')}</label>}
              <label>Silo del que salió la soya
                <select name="silo_id" defaultValue={p.siloPorDefecto} required {...inv('silo_id')}>
                  <option value="">Elija…</option>
                  {p.silos.map((s) => <option key={s.id} value={s.id}>{s.texto}</option>)}
                </select>{falta('silo_id')}
              </label>
              <label className="cd-ancho">Novedades <small>{b.grupos.merma_real.kg > 0 ? 'Obligatorio: cómo se comprobó la merma real' : 'Opcional, salvo que haya merma real'}</small>
                <textarea name="novedades" rows={2} maxLength={500} placeholder="Por ejemplo: polvo pesado en balanza de piso." {...inv('novedades')} />{falta('novedades')}
              </label>
              <label>Jefe de día<select name="jefe_id" required defaultValue="" {...inv('jefe_id')}><option value="">Elija…</option>{p.jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}</select>{falta('jefe_id')}</label>
              <label>PIN<input name="pin" type="password" inputMode="numeric" autoComplete="off" pattern="[0-9]{4,8}" required {...inv('pin')} />{falta('pin')}</label>
            </div>
            {p.conPesaje && <small className="ayuda">Si quien registra también pesó algún subproducto, el día lo aprueba gerencia o el administrador.</small>}
          </section>
          {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
          <div className="cd-acciones">
            <button className="boton" disabled={ocupado}>{ocupado && !resumen ? 'Revisando…' : 'Revisar movimientos'}</button>
          </div>
        </form>}
        {p.despues}
      </div>
      <aside className="cd-lateral">
        <BalanceDia b={b} envasadoKg={envasadoKg} medir={medir} alertas={alertas} />
        {p.control}
      </aside>
      <MovimientosCierre r={resumen} fecha={p.fechaTexto} envasadoKg={envasadoKg} sinTurno={p.sinTurno} ocupado={ocupado} volver={() => setResumen(null)} confirmar={confirmar} />
    </div>
  );
}
