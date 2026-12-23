'use client';
import Link from 'next/link';
import { useState, type FormEvent } from 'react';
import { fechaBo } from '@/lib/fechas';
import { leerCuf } from '@/lib/gd/lectura/cuf';
import { abrirReporte } from '@/lib/gd/sin/archivo';
import { filasSin, reconocer, type Celda, type FilaSin } from '@/lib/gd/sin/reporte';
import { ESTADO_FISCAL, HALLAZGO_SIN, importe } from '@/lib/gd/textos';
import { compararSin, type FilaComparada, type HojaSin } from '../../acciones';

const excel = async (f: File) => { const { default: leer } = await import('read-excel-file/browser'); const h = await leer(f); return { hojas: h.length, filas: (h[0]?.data ?? []) as Celda[][] }; };
const tres = (f: FilaComparada, k: 'fecha' | 'numero') => { const v = (x?: string) => (x ? (k === 'fecha' ? fechaBo(x) : x) : 'sin dato'); return `SIN ${v(f[`${k}_sin`])}, CUF ${v(f[`${k}_cuf`])}, aquí ${v(f[`${k}_aqui`])}`; };
const facturas = (n: number) => (n === 1 ? '1 factura' : `${n} facturas`);

export default function CompararSin({ mes }: { mes: string }) {
  const [nit, setNit] = useState(''); const [archivo, setArchivo] = useState<{ nombre: string; filas: FilaSin[]; nota: string } | null>(null);
  const [aviso, setAviso] = useState(''); const [hojas, setHojas] = useState<HojaSin[] | null>(null); const [ocupado, setOcupado] = useState(false);
  async function elegir(f: File | undefined) {
    setHojas(null); setArchivo(null); setAviso(''); if (!f) return;
    try {
      const t = reconocer((await abrirReporte(f, excel)).filas); if (!t) throw new Error('No se encontró el renglón de los títulos del Registro de Ventas del SIN.');
      if (t.faltan.length || t.repetidas.length) throw new Error(`${t.faltan.length ? `Faltan columnas: ${t.faltan.join(', ')}. ` : ''}${t.repetidas.length ? `Columnas repetidas: ${t.repetidas.join(', ')}. ` : ''}No se supone cuál es cada una.`);
      const { filas, sin_datos } = filasSin(t); const emisores = new Set(filas.flatMap((x) => leerCuf(x.autorizacion)?.nit ?? [])); if (emisores.size === 1 && !nit) setNit([...emisores][0]!);
      setArchivo({ nombre: f.name, filas, nota: `${facturas(filas.length)} en el archivo${sin_datos ? `; ${sin_datos === 1 ? 'un renglón no es una factura' : `${sin_datos} renglones no son facturas`}` : ''}.` });
    } catch (e) { setAviso(e instanceof Error ? e.message : 'No se pudo leer el archivo.'); }
  }
  async function comparar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault(); if (!archivo) return; const d = new FormData(e.currentTarget); setOcupado(true); setAviso('');
    const r = await compararSin(nit, String(d.get('mes')), String(d.get('parte')), archivo.filas).catch(() => ({ error: 'No se pudo comparar. Revise la conexión.', hojas: undefined })); setOcupado(false); setHojas(r.hojas ?? null); setAviso(r.error ?? '');
  }
  const detalle = (f: FilaComparada) => [f.hallazgos.includes('fecha_distinta') || f.hallazgos.includes('quincena_dudosa') ? `Fechas: ${tres(f, 'fecha')}` : '', f.hallazgos.includes('numero_distinto') ? `Números: ${tres(f, 'numero')}` : '', f.hallazgos.some((h) => h.startsWith('estado_')) ? `Estado: ${f.estado ? ESTADO_FISCAL[f.estado] ?? `«${f.estado}»` : 'vacío'}` : '', f.diferencia ? `SIN ${importe(f.importe_sin ?? null, 'BOB')}, aquí ${importe(f.importe_aqui ?? null, 'BOB')}` : ''].filter(Boolean).join(' · ');
  const lista = (filas: FilaComparada[]) => (
    <ul className="gd-lista">{filas.map((f, i) => (
      <li key={i}><span className="gd-texto"><strong>Factura {f.numero || 'sin número'}</strong>{f.fila ? ` · fila ${f.fila}` : ''}<br />{f.hallazgos.map((h) => HALLAZGO_SIN[h] ?? h).join(' · ')}{detalle(f) ? <><br /><small>{detalle(f)}</small></> : null}</span><span>{importe(f.importe_sin ?? f.importe_aqui ?? null, 'BOB')}</span></li>))}</ul>);
  return (
    <>
      <form className="erp-tarjeta gd-periodo" onSubmit={comparar}>
        <label className="erp-campo">Mes<input type="month" name="mes" defaultValue={mes} required /></label>
        <label className="erp-campo">Período<select name="parte" defaultValue="mes"><option value="mes">Mes completo, por quincenas</option><option value="1">Primera quincena</option><option value="2">Segunda quincena</option></select></label>
        <label className="erp-campo">NIT del emisor<input value={nit} onChange={(e) => setNit(e.target.value)} inputMode="numeric" maxLength={13} required /></label>
        <label className="erp-campo">Reporte de ventas del SIN<input type="file" accept=".xlsx,.csv,.txt" onChange={(e) => void elegir(e.target.files?.[0])} /></label>
        <button className="boton" disabled={!archivo || ocupado}>{ocupado ? 'Comparando…' : 'Comparar'}</button>
      </form>
      {archivo ? <p className="gd-pie" role="status">{archivo.nota}</p> : null}{aviso ? <p className="erp-aviso error" role="alert">{aviso}</p> : null}
      {hojas?.filter((h) => h.desde || h.filas.length).map((h) => {
        const de = (s: FilaComparada['situacion']) => h.filas.filter((f) => f.situacion === s); const redondeo = de('redondeo'); const revisar = de('por_revisar');
        return (
          <section key={h.desde ?? 'sin'} className="erp-tarjeta erp-tarjeta-tabla">
            <div className="erp-tarjeta-cabeza"><h2>{h.desde ? `Del ${fechaBo(h.desde)} al ${fechaBo(h.hasta)}` : 'Fuera de las quincenas'}</h2><span>{facturas(h.cuentas.del_reporte)} del reporte</span></div>
            {h.desde ? <p className="gd-pie">{h.cuentas.conciliadas} {h.cuentas.conciliadas === 1 ? 'coincide' : 'coinciden'} en CUF, fecha, número, estado e importe.</p> : <p className="gd-pie">Son de otro período, no tienen fecha legible o su CUF las pone en otra quincena. No entran en ninguna cuenta.</p>}
            {revisar.length ? <><h3 className="gd-subtitulo">Por revisar <span>{facturas(revisar.length)}</span></h3>{lista(revisar)}</> : h.desde ? <p className="erp-vacio">Nada por revisar.</p> : null}
            {redondeo.length ? <><h3 className="gd-subtitulo">Diferencias por redondeo <span>{facturas(redondeo.length)}</span></h3>{lista(redondeo)}</> : null}
          </section>);
      })}
      {hojas ? <p className="gd-pie">Para corregir una factura, ábrala desde su expediente. <Link href="/expedientes">Ir a los expedientes</Link></p> : null}
    </>
  );
}
