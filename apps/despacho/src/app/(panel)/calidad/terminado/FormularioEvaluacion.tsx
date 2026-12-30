'use client';
import { useMemo, useState } from 'react';
import CamposParametros, { sumaTamanos, valorEscrito } from '@/componentes/CamposParametros';
import { fueraDeLimite, type Momento as TipoAnalisis, type Parametro } from '@/lib/calidad';
import { pct } from '@/lib/composicion';
import type { AnalisisVersion } from '@/lib/calidadOperativaServidor';
import { camposBo, pasaDeCien, valoresEscritos, valoresParaCampos } from '@/lib/calidadOperativa';
import { dictaminar, evaluarLote, revisarFaltantes } from '../acciones';
import { useAvisoSalida, useBorrador } from '../borrador';
import { Adjuntos, AvisoBorrador, CampoMomento, errorMomento, MensajeEnvio, momentoBase, MOMENTO_VACIO, Req, subirACalidad, useEnvio, type Momento, Complementos } from '../piezas';

type Datos = { momento: Momento; cubre: string; nota_cubre: string; valores: Record<string, string>; laboratorio: string; informe: string; nota: string; motivo: string; quitados: string[] };
type Previa = Pick<AnalisisVersion, 'id' | 'parcial' | 'tomada_en' | 'tardio_motivo' | 'cubre_lote' | 'cobertura_nota' | 'version_lote' | 'valores' | 'laboratorio' | 'numero_informe' | 'nota' | 'archivos'>;

/**
 * Control de planta o informe externo de un lote. Se guarda completo o como avance; continuar un avance o corregir crea
 * otra versión y conserva la anterior. La muestra vale para la producción que la persona tiene a la vista (`version`).
 */
export default function FormularioEvaluacion({ lote, usuario, tipo, etapa = null, parametros, version, kg, claseRegistrada, tolerancia, previa = null }: {
  lote: string; usuario: string; tipo: TipoAnalisis; etapa?: 'inicio' | 'medio' | 'final' | null; parametros: Parametro[]; version: string; kg: string; claseRegistrada: string | null; tolerancia: number; previa?: Previa | null;
}) {
  const lab = tipo === 'laboratorio';
  const corrige = !!previa && !previa.parcial;
  const inicial = useMemo<Datos>(() => ({
    momento: previa?.tomada_en ? { ...camposBo(previa.tomada_en), tardio: previa.tardio_motivo ?? '' } : MOMENTO_VACIO,
    // Lo que cubría la versión anterior solo se arrastra si el lote no recibió más producción.
    cubre: previa?.cubre_lote === false ? 'no' : previa?.cubre_lote && previa.version_lote === version ? 'si' : '', nota_cubre: previa?.cobertura_nota ?? '', valores: valoresParaCampos(previa?.valores ?? {}),
    laboratorio: previa?.laboratorio ?? '', informe: previa?.numero_informe ?? '', nota: previa?.nota ?? '', motivo: '', quitados: [],
  }), [previa, version]);
  const { datos: d, cambiar, limpiar, sucio, recuperado } = useBorrador<Datos>(`${usuario}:lote:${lote}:${tipo}:${etapa ?? '-'}:${previa?.id ?? 'nueva'}:${version}`, inicial);
  const [archivos, setArchivos] = useState<File[]>([]);
  const salida = useAvisoSalida(sucio || archivos.length > 0);
  const { estado, ocupado, enviar, error } = useEnvio();
  const conservados = (previa?.archivos ?? []).filter((r) => !d.quitados.includes(r));
  const suma = sumaTamanos(parametros, d.valores);
  const fuera = parametros.filter((p) => fueraDeLimite(p, valorEscrito(p, d.valores)) === true);

  const guardar = (parcial: boolean) => {
    const m = errorMomento(d.momento, tolerancia);
    if (m) return error(m);
    const malos = parametros.filter((p) => { const v = valorEscrito(p, d.valores); return typeof v === 'number' && (!Number.isFinite(v) || v < 0 || (p.unidad === '%' && v > 100)); });
    if (malos.length) return error(`Revise el número de: ${malos.map((p) => p.nombre).join(', ')}.`);
    if (pasaDeCien(suma)) return error(`La composición por tamaño suma ${pct(suma)}: no puede pasar de 100 %.`);
    const valores = valoresEscritos(parametros, d.valores);
    if (!Object.keys(valores).length) return error('No hay resultados que guardar: escriba al menos uno.');
    if (d.cubre === 'no' && d.nota_cubre.trim().length < 5) return error('Escriba qué parte del lote cubre la muestra.');
    if (!parcial) {
      const faltan = parametros.filter((p) => p.obligatorio && !(p.id in valores));
      if (faltan.length) return error(`Faltan valores obligatorios: ${faltan.map((p) => p.nombre).join(', ')}. Puede guardar un avance.`);
      if (!d.cubre) return error('Indique si la muestra representa todo el lote.');
      if (lab && (!d.laboratorio.trim() || !d.informe.trim() || !(archivos.length + conservados.length))) return error('El informe externo necesita laboratorio, número y archivo de respaldo. Puede guardar un avance.');
    }
    if (corrige && d.motivo.trim().length < 5) return error('Escriba el motivo de la corrección.');
    void enviar(async (avance) => evaluarLote(lote, {
      uid: d.uid, tipo, etapa, ...momentoBase(d.momento), parcial, cubre_lote: d.cubre ? String(d.cubre === 'si') : null, cobertura_nota: d.cubre === 'no' ? d.nota_cubre.trim() : null, version_lote: version, valores,
      laboratorio: lab ? d.laboratorio.trim() : null, numero_informe: lab ? d.informe.trim() : null, archivos: [...conservados, ...await subirACalidad(lote, lab ? 'lab' : 'fis', archivos, avance)], nota: d.nota.trim() || null,
      corrige_id: previa?.id ?? null, correccion_motivo: corrige ? d.motivo.trim() : null,
    }), () => { limpiar(); setArchivos([]); });
  };

  const adjuntos = <Adjuntos titulo={lab ? 'Respaldo del informe (foto o PDF)' : 'Foto de la muestra'} archivos={archivos} cambiar={setArchivos} maximo={10 - conservados.length} pdf={lab} obligatorio={lab && !conservados.length} ocupado={ocupado} />;
  return (
    <div className="cal-form">
      {salida}
      <AvisoBorrador recuperado={recuperado} descartar={limpiar} />
      <CampoMomento valor={d.momento} cambiar={(momento) => cambiar({ momento })} tolerancia={tolerancia} ocupado={ocupado} />
      <fieldset disabled={ocupado}>
        <legend>¿La muestra representa todo el lote? <span className="opcional">({kg} producidos hasta ahora)</span><Req /></legend>
        <div className="cal-opciones" role="radiogroup" aria-label="Representatividad de la muestra">
          <label className="cal-opcion"><input type="radio" name={`cubre-${tipo}-${etapa}`} checked={d.cubre === 'si'} onChange={() => cambiar({ cubre: 'si' })} /><span><strong>Sí, cubre toda la producción</strong><small>Si el lote recibe más producción, habrá que muestrear de nuevo.</small></span></label>
          <label className="cal-opcion"><input type="radio" name={`cubre-${tipo}-${etapa}`} checked={d.cubre === 'no'} onChange={() => cambiar({ cubre: 'no' })} /><span><strong>No, solo una parte</strong><small>Hay que retener y muestrear el resto, o separar la fracción.</small></span></label>
        </div>
      </fieldset>
      {d.cubre === 'no' && <label><span className="etiqueta-campo">¿Qué parte cubre?<Req /></span><input value={d.nota_cubre} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ nota_cubre: e.target.value })} placeholder="Ej. solo lo producido en el turno de la mañana" /></label>}
      {lab && <div className="cal-campos">
        <label><span className="etiqueta-campo">Laboratorio<Req /></span><input value={d.laboratorio} maxLength={80} disabled={ocupado} onChange={(e) => cambiar({ laboratorio: e.target.value })} /></label>
        <label><span className="etiqueta-campo">N.º de informe<Req /></span><input value={d.informe} maxLength={40} disabled={ocupado} onChange={(e) => cambiar({ informe: e.target.value })} placeholder="Ej. LAB-4471" /></label>
      </div>}
      <CamposParametros parametros={parametros} valores={d.valores} cambiar={(id, v) => cambiar({ valores: { ...d.valores, [id]: v } })} ocupado={ocupado} claseRegistrada={claseRegistrada} grupo={`${tipo}-${etapa ?? 'u'}`} />
      {fuera.length > 0 && <div className="aviso-fuera" role="status">Fuera de límite: {fuera.map((p) => p.nombre).join(', ')}. {fuera.some((p) => p.retiene) ? 'El lote quedará retenido al guardar.' : 'Para liberar habrá que escribir el motivo.'}</div>}
      {conservados.length > 0 && <div><span className="etiqueta-campo">Archivos ya guardados</span><ul className="cal-linea">{conservados.map((r, i) => <li key={r}><div className="fila-calidad"><span>{lab ? 'Informe' : 'Foto'} {i + 1}</span><button type="button" className="boton secundario boton-chico" disabled={ocupado} onClick={() => cambiar({ quitados: [...d.quitados, r] })}>No usar en esta versión</button></div></li>)}</ul></div>}
      {lab && adjuntos}
      <Complementos titulo={lab ? 'Nota (opcional)' : 'Foto y nota (opcional)'} conDatos={!!d.nota || (!lab && archivos.length > 0)}>
      {!lab && adjuntos}
      <label><span className="etiqueta-campo">Nota</span><input value={d.nota} maxLength={500} disabled={ocupado} onChange={(e) => cambiar({ nota: e.target.value })} /></label>
      </Complementos>
      {corrige && <label><span className="etiqueta-campo">Motivo de la corrección<Req /></span><input value={d.motivo} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ motivo: e.target.value })} /></label>}
      <MensajeEnvio estado={estado} />
      <div className="cal-pie">
        <button type="button" className="boton" disabled={ocupado} onClick={() => guardar(false)}>{ocupado ? 'Guardando…' : corrige ? 'Guardar corrección' : lab ? 'Guardar informe' : 'Guardar control'}</button>
        <button type="button" className="boton secundario" disabled={ocupado} onClick={() => guardar(true)}>Guardar avance</button>
      </div>
    </div>
  );
}

/** Dictamen: liberar solo si la base no pone reparos; retener con motivo está siempre a mano. */
export function FormularioDictamen({ lote, version, estado: estadoLote, faltan, pideMotivo, impedido }: { lote: string; version: string; estado: string; faltan: number; pideMotivo: boolean; impedido: string | null }) {
  const { estado, ocupado, enviar, error } = useEnvio();
  const [motivo, setMotivo] = useState('');
  const salida = useAvisoSalida(motivo.trim() !== '' && estado?.tipo !== 'ok');
  const decidir = (que: 'liberar' | 'retener') => {
    if ((que === 'retener' || pideMotivo) && motivo.trim().length < 5) return error(que === 'retener' ? 'Escriba por qué se retiene.' : 'Escriba el motivo: queda en el certificado.');
    void enviar(() => dictaminar(lote, que, motivo, version), () => setMotivo(''));
  };
  return (
    <div className="cal-form">
      {salida}
      {impedido && <p className="mensaje-aviso">{impedido}</p>}
      <label><span className="etiqueta-campo">Motivo o fundamento {pideMotivo ? <Req /> : <span className="opcional">(obligatorio para retener)</span>}</span><input value={motivo} maxLength={300} disabled={ocupado} onChange={(e) => setMotivo(e.target.value)} /></label>
      <MensajeEnvio estado={estado} />
      <div className="cal-pie">
        <button type="button" className="boton" disabled={ocupado || faltan > 0 || !!impedido} onClick={() => decidir('liberar')}>Liberar lote</button>
        {estadoLote !== 'retenido' && <button type="button" className="boton peligro" disabled={ocupado} onClick={() => decidir('retener')}>Retener lote</button>}
      </div>
      {faltan > 0 && <p className="ayuda-campo">«Liberar» se habilita cuando se {faltan === 1 ? 'cumpla el requisito que falta' : `cumplan los ${faltan} requisitos que faltan`}. Retener se puede siempre.</p>}
    </div>
  );
}

/** Una sola nota para todos los controles que faltaron en los turnos del lote. */
export function RevisionFaltantes({ lote }: { lote: string }) {
  const { estado, ocupado, enviar, error } = useEnvio();
  const [nota, setNota] = useState('');
  const salida = useAvisoSalida(nota.trim() !== '' && estado?.tipo !== 'ok');
  return (
    <div className="cal-form">
      {salida}
      <label><span className="etiqueta-campo">¿Qué se verificó?<Req /></span><input value={nota} maxLength={300} disabled={ocupado} onChange={(e) => setNota(e.target.value)} placeholder="Ej. bitácora de temperatura y ureasa del lote" /></label>
      <MensajeEnvio estado={estado} />
      <div className="cal-pie"><button type="button" className="boton secundario" disabled={ocupado} onClick={() => (nota.trim().length < 5 ? error('Escriba qué se verificó.') : void enviar(() => revisarFaltantes(lote, nota), () => setNota('')))}>{ocupado ? 'Guardando…' : 'Dar por revisados'}</button></div>
    </div>
  );
}
