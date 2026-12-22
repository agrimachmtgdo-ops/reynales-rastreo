'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { leerMonto, monto as dinero, type Moneda } from '@/lib/tesoreria';
import { TIPO_DOC, type TipoDoc } from '@/lib/fondos';
import { corregirGastoCaja, guardarGastoFondo, registrarGastoCaja } from './acciones';

export interface OpcionConcepto { id: string; codigo: string; nombre: string; pide_centro: boolean }
export interface OpcionCentro { id: string; codigo: string; nombre: string }
type Estado = { tipo: 'ok' | 'error' | 'avance'; texto: string } | null;

/** Sube la foto o PDF del comprobante a la carpeta fon/ del almacenamiento privado de Tesorería. */
async function subirFoto(archivo: File, fecha: string, avisar: (t: string) => void): Promise<string> {
  const { prepararArchivo } = await import('@/lib/comprimir');
  avisar('Preparando la foto…');
  const listo = await prepararArchivo(archivo);
  const ruta = `fon/${fecha.slice(0, 4)}/${crypto.randomUUID()}.${listo.extension}`;
  await subirConAvance(ruta, listo.blob, listo.tipo, (p) => avisar(`Subiendo la foto… ${p} %`), 'tesoreria');
  return ruta;
}

/**
 * E6b · Cargar un comprobante: en la rendición de un fondo por rendir o como gasto de una caja chica (diseños «E6 fondos
 * por rendir» y «E6 caja chica de fondo fijo»). Sin foto queda observado.
 */
export default function FormGasto({ modo, destinoId, moneda, conceptos, centros, hoy, desde, tope, centroDefecto }: {
  modo: 'fondo' | 'caja'; destinoId: string; moneda: Moneda; conceptos: OpcionConcepto[]; centros: OpcionCentro[]; hoy: string;
  desde?: string; tope?: number; centroDefecto?: string | null;
}) {
  const router = useRouter();
  const [fecha, setFecha] = useState(hoy);
  const [texto, setTexto] = useState('');
  const [tipo, setTipo] = useState<TipoDoc>('factura');
  const [concepto, setConcepto] = useState('');
  const [centro, setCentro] = useState(centroDefecto ?? '');
  const [montoTxt, setMontoTxt] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [clave, setClave] = useState(() => crypto.randomUUID());
  const [estado, setEstado] = useState<Estado>(null);
  const [ocupado, setOcupado] = useState(false);
  const valor = leerMonto(montoTxt);
  const k = conceptos.find((c) => c.id === concepto) ?? null;

  async function guardar() {
    setEstado(null);
    if (texto.trim().length < 3) return setEstado({ tipo: 'error', texto: modo === 'fondo' ? 'Escriba el comprobante (por ejemplo «Fac. 881 Repuestos Oriente»).' : 'Escriba en qué se gastó.' });
    if (!k) return setEstado({ tipo: 'error', texto: 'Elija el concepto del gasto.' });
    if (k.pide_centro && !centro) return setEstado({ tipo: 'error', texto: 'Elija el centro de costo.' });
    if (valor === null || valor <= 0) return setEstado({ tipo: 'error', texto: 'Escriba el monto.' });
    if (modo === 'caja' && tope && moneda === 'BOB' && valor > tope) {
      return setEstado({ tipo: 'error', texto: `El tope por gasto es ${dinero(tope, 'BOB')}: más que eso se registra en Por pagar.` });
    }
    setOcupado(true);
    try {
      const ruta = archivo ? await subirFoto(archivo, fecha, (t) => setEstado({ tipo: 'avance', texto: t })) : null;
      const r = modo === 'fondo'
        ? await guardarGastoFondo({ fondo_id: destinoId, fecha, comprobante: texto.trim(), tipo_doc: tipo, concepto_id: k.id, centro_id: centro || null, monto: valor, foto_ruta: ruta })
        : await registrarGastoCaja({ clave, caja_id: destinoId, fecha, descripcion: texto.trim(), tipo_doc: tipo, concepto_id: k.id, centro_id: centro || null, monto: valor, foto_ruta: ruta });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje ?? (r.ok ? 'Listo.' : 'No se pudo guardar.') });
      if (r.ok) {
        setTexto(''); setMontoTxt(''); setArchivo(null); setClave(crypto.randomUUID());
        router.refresh();
      }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo guardar el comprobante.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="fondo-form-gasto">
      <div className="teso-form">
        <label>Fecha<input type="date" value={fecha} min={desde} max={hoy} onChange={(e) => setFecha(e.target.value)} /></label>
        <label>{modo === 'fondo' ? 'Comprobante' : 'En qué se gastó'}
          <input value={texto} maxLength={160} onChange={(e) => setTexto(e.target.value)}
            placeholder={modo === 'fondo' ? 'Ej.: Fac. 881 Repuestos Oriente' : 'Ej.: Ferretería Sucre · Fac. 552'} /></label>
        <label>Tipo
          <select value={tipo} onChange={(e) => setTipo(e.target.value as TipoDoc)}>
            {(Object.keys(TIPO_DOC) as TipoDoc[]).map((t) => <option key={t} value={t}>{TIPO_DOC[t]}</option>)}
          </select></label>
        <label>Concepto
          <select value={concepto} onChange={(e) => setConcepto(e.target.value)}>
            <option value="">Elija…</option>
            {conceptos.map((c) => <option key={c.id} value={c.id}>{c.codigo} · {c.nombre}</option>)}
          </select></label>
        <label>Centro de costo{k && !k.pide_centro ? ' (opcional)' : ''}
          <select value={centro} onChange={(e) => setCentro(e.target.value)}>
            <option value="">{modo === 'fondo' ? 'El del fondo' : 'Elija…'}</option>
            {centros.map((c) => <option key={c.id} value={c.id}>{c.codigo} · {c.nombre}</option>)}
          </select></label>
        <label>Monto ({moneda === 'USD' ? 'USD' : 'Bs'})<input inputMode="decimal" value={montoTxt} onChange={(e) => setMontoTxt(e.target.value)} /></label>
        <label>Foto del comprobante<input className="teso-archivo" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></label>
      </div>
      {!archivo && <p className="ayuda">Sin foto se guarda, pero queda observado: {modo === 'fondo' ? 'la rendición no se envía' : 'no entra a la reposición'} hasta adjuntarla.</p>}
      {estado && <p className={estado.tipo === 'error' ? 'mensaje-error' : estado.tipo === 'ok' ? 'mensaje-ok' : 'ayuda'} role={estado.tipo === 'error' ? 'alert' : 'status'}>{estado.texto}</p>}
      <button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : modo === 'fondo' ? 'Agregar comprobante' : 'Registrar gasto'}</button>
    </div>
  );
}

/** Adjuntar la foto que faltaba a un comprobante observado (fondo o caja chica). */
export function AdjuntarFoto({ modo, gasto, hoy }: {
  modo: 'fondo' | 'caja';
  gasto: { id: string; fondo_id?: string; fecha: string; comprobante: string; tipo_doc: string; concepto_id: string; centro_id: string | null; monto: number };
  hoy: string;
}) {
  const router = useRouter();
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<Estado>(null);
  const [ocupado, setOcupado] = useState(false);

  async function adjuntar() {
    if (!archivo) return setEstado({ tipo: 'error', texto: 'Elija la foto o el PDF del comprobante.' });
    setOcupado(true);
    try {
      const ruta = await subirFoto(archivo, gasto.fecha || hoy, (t) => setEstado({ tipo: 'avance', texto: t }));
      const r = modo === 'fondo'
        ? await guardarGastoFondo({ id: gasto.id, fondo_id: gasto.fondo_id ?? '', fecha: gasto.fecha, comprobante: gasto.comprobante, tipo_doc: gasto.tipo_doc,
            concepto_id: gasto.concepto_id, centro_id: gasto.centro_id, monto: gasto.monto, foto_ruta: ruta })
        : await corregirGastoCaja({ id: gasto.id, foto_ruta: ruta });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje ?? '' });
      if (r.ok) router.refresh();
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo adjuntar la foto.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <span className="fondo-adjuntar">
      <input className="teso-archivo" type="file" aria-label="Foto del comprobante" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} />
      <button type="button" className="boton secundario" disabled={ocupado} onClick={adjuntar}>{ocupado ? 'Subiendo…' : 'Adjuntar foto'}</button>
      {estado && <span className={estado.tipo === 'error' ? 'mensaje-error' : 'ayuda'} role="status">{estado.texto}</span>}
    </span>
  );
}
