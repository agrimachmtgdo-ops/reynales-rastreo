'use client';
import { useMemo, useState } from 'react';
import DecisionCamion from '@/componentes/DecisionCamion';
import { ayudaRubro, avisoHumedad, castigoRubro, decisionVigente, errorRubro, esRubroFijo, gradoMuestra, problemasMuestra, problemasRubros, RUBROS, sobreTope, textoGrado, type DecisionCamion as Decision, type Valores } from '@/lib/recepciones';
import type { FichaRubros } from '@/lib/calidadOperativaServidor';
import { evaluarRecepcion } from '../acciones';
import { useAvisoSalida, useBorrador } from '../borrador';
import { AvisoBorrador, CampoMomento, errorMomento, MensajeEnvio, momentoBase, MOMENTO_VACIO, Req, useEnvio, type Momento, Complementos } from '../piezas';

const num = (t: string | undefined) => { const n = Number((t ?? '').replace(',', '.')); return !(t ?? '').trim() || !Number.isFinite(n) ? null : n; };
const NOMBRE_OLOR: Record<string, string> = { normal: 'Normal', moho: 'Moho', otro: 'Otro' };
type Datos = { momento: Momento; med: Record<string, string>; olor: string; insectos: string; decision: Decision; motivo: string; medida: string; responsable: string; seguimiento: string; cambio: string };

/**
 * Evaluación del camión que ya pesó la entrada, sobre el mismo registro de Báscula: los pesos no se vuelven a escribir.
 * Los rubros llegan con lo que se midió en la entrada; olor e insectos se responden siempre y la decisión no viene puesta.
 */
export default function FormularioRecepcion({ id, usuario, ficha, medidos, olorPrevio, insectosPrevio, decisionPrevia, tolerancia }: {
  id: string; usuario: string; ficha: FichaRubros; medidos: Record<string, string>; olorPrevio: string | null; insectosPrevio: boolean | null; /** null = Báscula lo dejó para Calidad: esta es la primera y única evaluación. */ decisionPrevia: 'aceptar' | 'condicion' | 'rechazar' | null; tolerancia: number;
}) {
  const inicial = useMemo<Datos>(() => ({ momento: MOMENTO_VACIO, med: medidos, olor: '', insectos: '', decision: '', motivo: '', medida: '', responsable: '', seguimiento: '', cambio: '' }), [medidos]);
  const { datos: d, cambiar, limpiar, sucio, recuperado } = useBorrador<Datos>(`${usuario}:recepcion:${id}`, inicial);
  const salida = useAvisoSalida(sucio);
  const { estado, ocupado, enviar, error } = useEnvio();
  const [intento, setIntento] = useState(false);
  const { rubros, castigos, propios } = ficha;
  const valor = (r: string) => num(d.med[r]);
  const valores: Valores = Object.fromEntries(RUBROS.map((r) => [r, valor(r)]));
  const g0 = castigos.length && valor('humedad') != null && valor('impurezas') != null ? gradoMuestra(castigos, valores) : null;
  const g = g0 ? { ...g0, grado: Math.max(Math.round((g0.grado - propios.reduce((s, c) => s + castigoRubro(c.tramos, valor(c.rubro)), 0)) * 100) / 100, 0) } : null;
  const problemas = [...problemasMuestra(g, d.insectos === 'si', d.olor || null), ...problemasRubros(rubros, valor, propios, g?.sobreMaximo ?? [])];
  const decision = decisionVigente(d.decision, problemas);
  const cambio = decisionPrevia !== null && (rubros.some((r) => valor(r.rubro) !== num(medidos[r.rubro])) || (d.olor !== '' && olorPrevio !== null && d.olor !== olorPrevio) || (d.insectos !== '' && insectosPrevio !== null && (d.insectos === 'si') !== insectosPrevio) || (decision !== '' && decision !== decisionPrevia));
  const avisoH = avisoHumedad(castigos, valor('humedad'));

  const revisar = (): string | null => {
    const m = errorMomento(d.momento, tolerancia);
    if (m) return m;
    for (const r of rubros) { const t = d.med[r.rubro] ?? ''; const e = t.trim() && num(t) === null ? `Revise el número de ${r.nombre.toLowerCase()}.` : errorRubro(r, valor(r.rubro)); if (e) return e; }
    if (!d.olor) return 'Responda cómo es el olor de la muestra.';
    if (!d.insectos) return 'Responda si hay insectos vivos.';
    if (!decision) return 'Elija qué hacer con el camión: aceptar, aceptar con condición o rechazar.';
    if (decision !== 'aceptar' && d.motivo.trim().length < 5) return 'Escriba el motivo de la decisión.';
    if (decision === 'condicion' && (d.medida.trim().length < 5 || d.responsable.trim().length < 2 || d.seguimiento.trim().length < 5)) return 'Con condición, escriba la medida, quién responde y cómo se hará el seguimiento.';
    if (cambio && d.cambio.trim().length < 5) return 'Cambió lo que se había registrado en la entrada: escriba por qué.';
    return null;
  };
  const guardar = () => {
    setIntento(true);
    const e = revisar();
    if (e) return error(e);
    void enviar(() => evaluarRecepcion(id, {
      uid: d.uid, ...momentoBase(d.momento), ...Object.fromEntries(rubros.filter((r) => esRubroFijo(r.rubro)).map((r) => [`${r.rubro}_pct`, valor(r.rubro)])),
      calidad: Object.fromEntries(rubros.filter((r) => !esRubroFijo(r.rubro) && valor(r.rubro) !== null).map((r) => [r.rubro, valor(r.rubro)])),
      olor: d.olor, insectos_vivos: String(d.insectos === 'si'), decision, motivo: d.motivo.trim() || null, cambio_motivo: cambio ? d.cambio.trim() : null, medida: d.medida, responsable: d.responsable, seguimiento: d.seguimiento,
    }), () => { limpiar(); setIntento(false); });
  };
  const campo = (r: (typeof rubros)[number]) => {
    const v = valor(r.rubro); const e = intento || (d.med[r.rubro] ?? '') ? errorRubro(r, v) : null;
    const ay = ayudaRubro(castigos.find((c) => c.rubro === r.rubro), v); const tope = sobreTope(r, v);
    return (
      <label key={r.rubro}><span className="etiqueta-campo">{r.nombre} ({r.unidad}){r.obligatorio && <Req />}</span>
        <input inputMode="decimal" value={d.med[r.rubro] ?? ''} aria-invalid={!!e || undefined} onChange={(x) => cambiar({ med: { ...d.med, [r.rubro]: x.target.value } })} placeholder={r.obligatorio ? undefined : 'Sin medir'} />
        {e ? <span className="cal-error">{e}</span> : (ay || tope) && <span className="ayuda-campo">{tope ?? ay!.texto}</span>}</label>
    );
  };
  const otros = rubros.filter((r) => !r.obligatorio);

  return (
    <div className="cal-form">
      {salida}
      <AvisoBorrador recuperado={recuperado} descartar={limpiar} />
      <CampoMomento valor={d.momento} cambiar={(momento) => cambiar({ momento })} tolerancia={tolerancia} ocupado={ocupado} />
      <fieldset disabled={ocupado}>
        <legend>Muestra{decisionPrevia !== null && <span className="opcional"> (viene de la entrada; corrija solo lo que volvió a medir)</span>}</legend>
        <div className="cal-campos">
          {rubros.filter((r) => r.obligatorio).map(campo)}
        </div>
        {otros.length > 0 && <Complementos titulo={`Otros rubros de la muestra (${otros.length}), si se midieron`} conDatos={otros.some((r) => (d.med[r.rubro] ?? '') !== '')}><div className="cal-campos">{otros.map(campo)}</div></Complementos>}
      </fieldset>
      <div className="cal-campos">
        <div role="radiogroup" aria-label="Olor" aria-required="true">
          <span className="etiqueta-campo">Olor<Req /></span>
          <div><span className="rp-segmentos">
            {(['normal', 'moho', 'otro'] as const).map((o) => <label key={o} className={d.olor === o ? `activo${o === 'normal' ? '' : ' rojo'}` : ''}><input type="radio" name="olor" checked={d.olor === o} disabled={ocupado} onChange={() => cambiar({ olor: o })} />{NOMBRE_OLOR[o]}</label>)}
          </span></div>
          {olorPrevio && <span className="ayuda-campo">En la entrada se anotó: {NOMBRE_OLOR[olorPrevio] ?? olorPrevio}.</span>}
          {intento && !d.olor && <span className="cal-error">Responda cómo es el olor.</span>}
        </div>
        <div role="radiogroup" aria-label="Insectos vivos" aria-required="true">
          <span className="etiqueta-campo">Insectos vivos<Req /></span>
          <div><span className="rp-segmentos">
            {(['no', 'si'] as const).map((o) => <label key={o} className={d.insectos === o ? `activo${o === 'no' ? '' : ' rojo'}` : ''}><input type="radio" name="insectos" checked={d.insectos === o} disabled={ocupado} onChange={() => cambiar({ insectos: o })} />{o === 'si' ? 'Sí' : 'No'}</label>)}
          </span></div>
          {insectosPrevio !== null && <span className="ayuda-campo">En la entrada se anotó: {insectosPrevio ? 'Sí' : 'No'}.</span>}
          {intento && !d.insectos && <span className="cal-error">Responda si hay insectos vivos.</span>}
        </div>
      </div>
      {problemas.length > 0 && <div className="aviso-fuera" role="status">Desviaciones: {problemas.join(', ')}.</div>}
      {avisoH && <p className="mensaje-aviso">{avisoH}</p>}
      {g && <p className="ayuda-campo">Grado de la muestra {textoGrado(g.grado)}. El castigo y la liquidación los calcula Báscula.</p>}
      <fieldset disabled={ocupado}>
        <legend>Decisión antes de descargar<Req /></legend>
        <DecisionCamion decision={decision} onDecision={(x) => cambiar({ decision: x })} problemas={problemas} autorizan={[]} autoriza="" onAutoriza={() => {}} motivo={d.motivo} onMotivo={(motivo) => cambiar({ motivo })}
          sinAutoriza textoAceptar="Puede descargar. La liberación del lote es otra decisión." textoRechazar="No descarga y sale con su misma carga." />
      </fieldset>
      {decision === 'condicion' && (
        <div className="cal-campos">
          <label><span className="etiqueta-campo">Medida<Req /></span><input value={d.medida} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ medida: e.target.value })} placeholder="Ej. descargar en silo aparte y ventilar" /></label>
          <label><span className="etiqueta-campo">Responsable<Req /></span><input value={d.responsable} maxLength={80} disabled={ocupado} onChange={(e) => cambiar({ responsable: e.target.value })} placeholder="Nombre y función" /></label>
          <label><span className="etiqueta-campo">Seguimiento<Req /></span><input value={d.seguimiento} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ seguimiento: e.target.value })} placeholder="Ej. medir temperatura cada 8 h" /></label>
        </div>
      )}
      {cambio && <label><span className="etiqueta-campo">¿Por qué cambia lo registrado en la entrada?<Req /></span><input value={d.cambio} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ cambio: e.target.value })} placeholder="Ej. segunda muestra tomada del centro de la carga" /></label>}
      <MensajeEnvio estado={estado} />
      <div className="cal-pie"><button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : 'Guardar evaluación'}</button></div>
    </div>
  );
}
