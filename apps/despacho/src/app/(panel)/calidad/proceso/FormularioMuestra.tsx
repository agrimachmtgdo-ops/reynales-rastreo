'use client';
import { useMemo, useState } from 'react';
import { RESULTADOS_ROJO_FENOL, fueraDeLimite, leerValor, textoLimite } from '@/lib/calidad';
import type { Desviacion, MuestraRojo, MuestraSeleccion, ProductoSeleccion } from '@/lib/calidadOperativaServidor';
import { camposBo, valoresEscritos, valoresParaCampos } from '@/lib/calidadOperativa';
import { registrarProceso } from '../acciones';
import { useAvisoSalida, useBorrador } from '../borrador';
import { Adjuntos, AvisoBorrador, CampoMomento, errorMomento, MensajeEnvio, momentoBase, MOMENTO_VACIO, Req, subirACalidad, useEnvio, type Momento, Complementos } from '../piezas';

export interface TurnoMuestra { id: string; lotes: { id: string; codigo: string }[]; equipo: { id: string; nombre: string } | null }
type Comun = {
  usuario: string; turno: TurnoMuestra; tolerancia: number;
  /** Contramuestra de esta desviación: turno, equipo o punto y lote son los de la prueba observada y no se eligen. */
  desviacion?: (Pick<Desviacion, 'id'> & { lote: { id: string; codigo: string } | null; seleccion?: { punto: string; producto: string; medir: string[] } }) | null;
};
const coma = (n: number | null | undefined) => (n === null || n === undefined ? '' : String(n).replace('.', ','));
const malNumero = (t: string, min: number, max: number) => { const n = leerValor(t); return n !== null && (!Number.isFinite(n) || n < min || n > max); };

function CampoLote({ lotes, valor, cambiar, ocupado }: { lotes: TurnoMuestra['lotes']; valor: string; cambiar: (v: string) => void; ocupado: boolean }) {
  if (!lotes.length) return <p className="mensaje-aviso">El turno todavía no tiene lote: la muestra queda unida al turno y al equipo, y se vincula después, antes del dictamen.</p>;
  return (
    <label><span className="etiqueta-campo">Lote de la muestra</span>
      <select value={valor} disabled={ocupado} onChange={(e) => cambiar(e.target.value)}>
        <option value="">Todavía sin lote: vincular después</option>
        {lotes.map((l) => <option key={l.id} value={l.id}>{l.codigo}</option>)}
      </select></label>
  );
}

/** Lote ya decidido por la prueba observada o por la muestra que se corrige: se muestra, no se elige. */
function LoteFijo({ lote, corrige }: { lote: string | null; corrige: boolean }) {
  return <p className="ayuda-campo">{lote ? `Lote de la muestra ${corrige ? 'original' : 'observada'}: ${lote}.` : corrige ? 'La muestra original todavía no tiene lote: se vinculan juntas.' : 'La prueba observada todavía no tiene lote: esta contramuestra se vinculará junto con ella.'}</p>;
}

type DatosRojo = { momento: Momento; lote: string; resultado: string; temperatura: string; humedad: string; aspecto: string; nota: string; motivo: string };

/** Rojo fenol de UNA extrusora: el equipo ya viene elegido y la hora es la de la muestra, no la del registro. */
export function FormularioRojo({ usuario, turno, tolerancia, desviacion = null, corrige = null, sinFotos = false }: Comun & { corrige?: MuestraRojo | null; /** El permiso exclusivo de rojo fenol no adjunta archivos. */ sinFotos?: boolean }) {
  const inicial = useMemo<DatosRojo>(() => (corrige
    ? { momento: corrige.tomada_en ? { ...camposBo(corrige.tomada_en), tardio: corrige.tardio_motivo ?? '' } : MOMENTO_VACIO, lote: corrige.lote_id ?? '', resultado: corrige.resultado, temperatura: coma(corrige.temperatura_c), humedad: coma(corrige.humedad_pct), aspecto: corrige.aspecto ?? '', nota: corrige.nota ?? '', motivo: '' }
    : { momento: MOMENTO_VACIO, lote: turno.lotes.length === 1 ? turno.lotes[0]!.id : '', resultado: '', temperatura: '', humedad: '', aspecto: '', nota: '', motivo: '' }), [corrige, turno]);
  const { datos: d, cambiar, limpiar, sucio, recuperado } = useBorrador<DatosRojo>(`${usuario}:rojo:${turno.id}:${turno.equipo!.id}:${corrige?.id ?? desviacion?.id ?? 'nueva'}`, inicial);
  const salida = useAvisoSalida(sucio);
  const { estado, ocupado, enviar, error } = useEnvio();
  const [fotos, setFotos] = useState<File[]>([]);
  // Un lote del borrador que ya no es del turno no se envía.
  const fijo = desviacion ? desviacion.lote : corrige ? (corrige.lote_id ? { id: corrige.lote_id, codigo: corrige.lote?.codigo ?? 'el de la original' } : null) : undefined;
  const lote = fijo !== undefined ? fijo?.id ?? '' : turno.lotes.some((l) => l.id === d.lote) ? d.lote : '';
  const guardar = () => {
    const m = errorMomento(d.momento, tolerancia);
    if (m) return error(m);
    if (!d.resultado) return error('Elija el resultado: Adecuado, Revisar o Crudo.');
    if (malNumero(d.temperatura, 0, 400)) return error('La temperatura va de 0 a 400 °C.');
    if (malNumero(d.humedad, 0, 100)) return error('La humedad va de 0 a 100 %.');
    if (corrige && d.motivo.trim().length < 5) return error('Escriba el motivo de la corrección.');
    void enviar(async (avance) => registrarProceso({
      uid: d.uid, tipo: 'rojo_fenol', turno_id: turno.id, equipo_id: turno.equipo!.id, lote_id: lote || null, ...momentoBase(d.momento), resultado: d.resultado,
      temperatura_c: leerValor(d.temperatura), humedad_pct: leerValor(d.humedad), aspecto: d.aspecto.trim() || null, nota: d.nota.trim() || null,
      fotos: lote ? await subirACalidad(lote, 'rf', fotos, avance) : [], corrige_id: corrige?.id ?? null, correccion_motivo: corrige ? d.motivo.trim() : null, desviacion_id: desviacion?.id ?? null,
    }), () => { limpiar(); setFotos([]); });
  };
  return (
    <div className="cal-form">
      {salida}
      <AvisoBorrador recuperado={recuperado} descartar={limpiar} />
      <CampoMomento valor={d.momento} cambiar={(momento) => cambiar({ momento })} tolerancia={tolerancia} ocupado={ocupado} />
      {fijo !== undefined ? <LoteFijo lote={fijo?.codigo ?? null} corrige={!desviacion} /> : <CampoLote lotes={turno.lotes} valor={lote} cambiar={(v) => cambiar({ lote: v })} ocupado={ocupado} />}
      <fieldset disabled={ocupado}>
        <legend>¿Qué se ve en la placa?<Req /></legend>
        <div className="opciones-resultado" role="radiogroup" aria-label="Resultado de rojo fenol">
          {RESULTADOS_ROJO_FENOL.map((r) => (
            <label key={r.id} className={`opcion-resultado ${r.clase}${d.resultado === r.id ? ' elegida' : ''}`}>
              <input type="radio" name="resultado" value={r.id} checked={d.resultado === r.id} onChange={() => cambiar({ resultado: r.id })} />
              <strong><i className="punto-resultado" aria-hidden="true" />{r.nombre}</strong><span>{r.ayuda}</span>
            </label>
          ))}
        </div>
      </fieldset>
      <Complementos titulo={`Datos complementarios${sinFotos ? '' : ' y foto'}`} conDatos={!!(d.temperatura || d.humedad || d.aspecto || d.nota)}><div className="cal-campos">
        <label><span className="etiqueta-campo">Temperatura (°C) <span className="opcional">(si se midió)</span></span><input inputMode="decimal" value={d.temperatura} disabled={ocupado} aria-invalid={malNumero(d.temperatura, 0, 400) || undefined} onChange={(e) => cambiar({ temperatura: e.target.value })} /></label>
        <label><span className="etiqueta-campo">Humedad (%) <span className="opcional">(si se midió)</span></span><input inputMode="decimal" value={d.humedad} disabled={ocupado} aria-invalid={malNumero(d.humedad, 0, 100) || undefined} onChange={(e) => cambiar({ humedad: e.target.value })} /></label>
        <label><span className="etiqueta-campo">Aspecto y olor <span className="opcional">(opcional)</span></span><input value={d.aspecto} maxLength={200} disabled={ocupado} onChange={(e) => cambiar({ aspecto: e.target.value })} placeholder="Ej. color parejo, olor tostado" /></label>
        <label><span className="etiqueta-campo">Nota <span className="opcional">(opcional)</span></span><input value={d.nota} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ nota: e.target.value })} /></label>
      </div>
      {sinFotos ? null : lote ? <Adjuntos titulo="Foto de la placa" archivos={fotos} cambiar={setFotos} maximo={4} ocupado={ocupado} /> : (fijo === undefined && turno.lotes.length > 0) && <p className="ayuda-campo">La foto se adjunta cuando la muestra tiene lote.</p>}
      </Complementos>
      {corrige && <label><span className="etiqueta-campo">Motivo de la corrección<Req /></span><input value={d.motivo} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ motivo: e.target.value })} /></label>}
      <MensajeEnvio estado={estado} />
      <div className="cal-pie"><button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : corrige ? 'Guardar corrección' : desviacion ? 'Guardar contramuestra' : 'Guardar control'}</button></div>
    </div>
  );
}

type DatosSeleccion = { momento: Momento; lote: string; producto: string; punto: string; valores: Record<string, string>; evaluacion: string; nota: string; motivo: string };

/** Control físico de selección de soya para leche, con los parámetros de planta de la plantilla autorizada. */
export function FormularioSeleccion({ usuario, turno, tolerancia, productos, puntos, desviacion = null, corrige = null }: Comun & { productos: ProductoSeleccion[]; puntos: string[]; corrige?: MuestraSeleccion | null }) {
  const inicial = useMemo<DatosSeleccion>(() => (corrige
    ? { momento: { ...camposBo(corrige.tomada_en), tardio: corrige.tardio_motivo ?? '' }, lote: corrige.lote_id ?? '', producto: productos.find((p) => p.parametros.some((x) => corrige.limites.some((l) => l.id === x.id)))?.id ?? '', punto: corrige.punto, valores: valoresParaCampos(corrige.valores), evaluacion: corrige.evaluacion, nota: corrige.nota ?? '', motivo: '' }
    : { momento: MOMENTO_VACIO, lote: turno.lotes.length === 1 ? turno.lotes[0]!.id : '', producto: desviacion?.seleccion?.producto ?? (productos.length === 1 ? productos[0]!.id : ''), punto: desviacion?.seleccion?.punto ?? '', valores: {}, evaluacion: '', nota: '', motivo: '' }), [corrige, turno, productos, desviacion]);
  const { datos: d, cambiar, limpiar, sucio, recuperado } = useBorrador<DatosSeleccion>(`${usuario}:seleccion:${turno.id}:${corrige?.id ?? desviacion?.id ?? 'nueva'}`, inicial);
  const salida = useAvisoSalida(sucio);
  const { estado, ocupado, enviar, error } = useEnvio();
  const producto = productos.find((p) => p.id === d.producto);
  const fijo = desviacion ? desviacion.lote : corrige ? (corrige.lote_id ? { id: corrige.lote_id, codigo: corrige.lote?.codigo ?? 'el de la original' } : null) : undefined;
  const lote = fijo !== undefined ? fijo?.id ?? '' : turno.lotes.some((l) => l.id === d.lote) ? d.lote : '';
  const fuera = (producto?.parametros ?? []).filter((p) => fueraDeLimite(p, leerValor(d.valores[p.id] ?? '')) === true);
  const guardar = () => {
    const m = errorMomento(d.momento, tolerancia);
    if (m) return error(m);
    if (!producto) return error('Elija el producto.');
    if (d.punto.trim().length < 2) return error('Escriba el punto de muestreo.');
    const mal = producto.parametros.filter((p) => malNumero(d.valores[p.id] ?? '', 0, p.unidad === '%' ? 100 : Infinity));
    if (mal.length) return error(`Revise el número de: ${mal.map((p) => p.nombre).join(', ')}.`);
    const valores = valoresEscritos(producto.parametros, d.valores);
    if (!Object.keys(valores).length) return error('Escriba al menos un valor medido.');
    if (!d.evaluacion) return error('Indique si la selección está conforme o desviada.');
    if (fuera.length && d.evaluacion === 'conforme') return error(`Está fuera de límite: ${fuera.map((p) => p.nombre).join(', ')}. Márquela como desviada.`);
    if (corrige && d.motivo.trim().length < 5) return error('Escriba el motivo de la corrección.');
    void enviar(() => registrarProceso({
      uid: d.uid, tipo: 'seleccion', turno_id: turno.id, lote_id: lote || null, ...momentoBase(d.momento), producto_id: d.producto, punto: d.punto.trim(), valores, evaluacion: d.evaluacion, nota: d.nota.trim() || null,
      corrige_id: corrige?.id ?? null, correccion_motivo: corrige ? d.motivo.trim() : null, desviacion_id: desviacion?.id ?? null,
    }), limpiar);
  };
  if (!productos.length) return <p className="mensaje-aviso">Ningún producto con control físico tiene parámetros de planta. Agréguelos en Lotes → Plantillas de análisis.</p>;
  return (
    <div className="cal-form">
      {salida}
      <AvisoBorrador recuperado={recuperado} descartar={limpiar} />
      <CampoMomento valor={d.momento} cambiar={(momento) => cambiar({ momento })} tolerancia={tolerancia} ocupado={ocupado} />
      <div className="cal-campos">
        {productos.length > 1 && !desviacion?.seleccion && <label><span className="etiqueta-campo">Producto<Req /></span>
          <select value={d.producto} disabled={ocupado} onChange={(e) => cambiar({ producto: e.target.value, valores: {} })}><option value="">— Elija —</option>{productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>}
        {desviacion?.seleccion ? <p className="ayuda-campo">Punto de muestreo: {desviacion.seleccion.punto}. Vuelva a medir {desviacion.seleccion.medir.join(', ')}.</p> : <label><span className="etiqueta-campo">Punto de muestreo<Req /></span><input value={d.punto} maxLength={80} list="cal-puntos" disabled={ocupado} onChange={(e) => cambiar({ punto: e.target.value })} placeholder="Ej. salida de la seleccionadora" />
          <datalist id="cal-puntos">{puntos.map((p) => <option key={p} value={p} />)}</datalist></label>}
        {fijo !== undefined ? <LoteFijo lote={fijo?.codigo ?? null} corrige={!desviacion} /> : <CampoLote lotes={turno.lotes} valor={lote} cambiar={(v) => cambiar({ lote: v })} ocupado={ocupado} />}
      </div>
      {producto && <div className="valores-analisis">
        {producto.parametros.map((p) => {
          const malo = fuera.includes(p);
          return <label key={p.id} className={`valor-analisis${malo ? ' fuera' : ''}`}><span className="etiqueta-campo">{p.nombre}{p.unidad ? ` (${p.unidad})` : ''}</span>
            <input inputMode="decimal" value={d.valores[p.id] ?? ''} disabled={ocupado} aria-invalid={malo || undefined} onChange={(e) => cambiar({ valores: { ...d.valores, [p.id]: e.target.value } })} placeholder="Sin medir" />
            <span className="ayuda-campo">{textoLimite(p)}{malo && <strong> · fuera de límite</strong>}</span></label>;
        })}
      </div>}
      <fieldset disabled={ocupado}>
        <legend>Evaluación de la selección<Req /></legend>
        <div className="cal-opciones" role="radiogroup" aria-label="Evaluación de la selección">
          <label className="cal-opcion"><input type="radio" name="evaluacion" checked={d.evaluacion === 'conforme'} disabled={fuera.length > 0} onChange={() => cambiar({ evaluacion: 'conforme' })} /><span><strong>Conforme</strong><small>{fuera.length ? `Fuera de límite: ${fuera.map((p) => p.nombre).join(', ')}.` : 'La selección trabaja bien.'}</small></span></label>
          <label className="cal-opcion"><input type="radio" name="evaluacion" checked={d.evaluacion === 'desviado'} onChange={() => cambiar({ evaluacion: 'desviado' })} /><span><strong>Desviada</strong><small>Abre una desviación para darle seguimiento.</small></span></label>
        </div>
      </fieldset>
      <label><span className="etiqueta-campo">Nota <span className="opcional">(opcional)</span></span><input value={d.nota} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ nota: e.target.value })} /></label>
      {corrige && <label><span className="etiqueta-campo">Motivo de la corrección<Req /></span><input value={d.motivo} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ motivo: e.target.value })} /></label>}
      <MensajeEnvio estado={estado} />
      <div className="cal-pie"><button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : corrige ? 'Guardar corrección' : desviacion ? 'Guardar contramuestra' : 'Guardar control'}</button></div>
    </div>
  );
}
