'use client';
import { useRouter } from 'next/navigation';
import { useRef, useState, useTransition } from 'react';
import { leerPlantilla, type Lectura, type ResultadoCarga } from '@/lib/apertura';
import type { Celda } from '@/lib/importarPedidos';
import { Chip } from '../Controles';
import { cargarApertura } from '../acciones';

const TEXTO = { nueva: 'Nueva', cambia: 'Corrige la anterior', igual: 'Ya estaba cargada', error: 'Con error' } as const;
const TONO = { nueva: 'ok', cambia: 'espera', igual: 'neutral', error: 'error' } as const;
const plural = (n: number, uno: string, varios: string) => `${n} ${n === 1 ? uno : varios}`;

/** Carga de la plantilla: se lee en el navegador, la base la revisa entera y recién después se guarda. */
export default function Cargar({ id }: { id: string }) {
  const [archivo, setArchivo] = useState('');
  const [lectura, setLectura] = useState<Lectura | null>(null);
  const [previa, setPrevia] = useState<ResultadoCarga | null>(null);
  const [aviso, setAviso] = useState<{ tono: 'error' | 'ok'; texto: string } | null>(null);
  const [ocupado, iniciar] = useTransition();
  const campo = useRef<HTMLInputElement>(null);
  const router = useRouter();
  const limpiar = () => { setLectura(null); setPrevia(null); if (campo.current) campo.current.value = ''; };

  const elegir = (e: React.ChangeEvent<HTMLInputElement>) => {
    const f = e.target.files?.[0];
    setLectura(null); setPrevia(null); setAviso(null);
    if (!f) return;
    if (f.size > 5_000_000) { setAviso({ tono: 'error', texto: 'El archivo pasa de 5 MB. Use la plantilla sin imágenes ni otras hojas.' }); return; }
    setArchivo(f.name);
    iniciar(async () => {
      let l: Lectura;
      try {
        const { default: leer } = await import('read-excel-file/browser');
        l = leerPlantilla((await leer(f)) as { sheet: string; data: Celda[][] }[]);
      } catch {
        setAviso({ tono: 'error', texto: 'No se pudo leer el archivo. Debe ser la plantilla guardada como .xlsx.' });
        return;
      }
      setLectura(l);
      if (l.errores.length || !l.filas.length) return;
      const r = await cargarApertura(id, l.filas, false);
      if (r.error) setAviso({ tono: 'error', texto: r.error }); else setPrevia(r.resultado!);
    });
  };
  const guardar = () => iniciar(async () => {
    const r = await cargarApertura(id, lectura!.filas, true);
    if (r.error) { setAviso({ tono: 'error', texto: r.error }); return; }
    const x = r.resultado!;
    setAviso({ tono: 'ok', texto: `Guardado: ${plural(x.nuevas, 'nueva', 'nuevas')}, ${plural(x.cambian, 'corregida', 'corregidas')} y ${plural(x.iguales, 'sin cambios', 'sin cambios')}.` });
    limpiar();
    router.refresh();
  });

  const errores = lectura ? [
    ...lectura.errores,
    ...(previa?.filas ?? []).filter((x) => x.estado === 'error').map((x) => ({ hoja: lectura.filas[x.n - 1]!.hoja, fila: lectura.filas[x.n - 1]!.fila, mensaje: x.mensaje ?? '' })),
  ] : [];
  return (
    <section className="erp-tarjeta erp-no-imprimir">
      <div className="erp-seccion-cabeza"><h2>Cargar la plantilla completa</h2></div>
      <div className="erp-filtros">
        <label className="erp-campo">Archivo Excel<input ref={campo} type="file" accept=".xlsx" onChange={elegir} disabled={ocupado} /></label>
        {previa && previa.errores === 0 ? <button type="button" className="boton" onClick={guardar} disabled={ocupado || previa.nuevas + previa.cambian === 0}>{ocupado ? 'Guardando…' : `Guardar ${plural(previa.nuevas + previa.cambian, 'fila', 'filas')}`}</button> : null}
        {lectura ? <button type="button" className="boton secundario" onClick={() => { limpiar(); setAviso(null); }} disabled={ocupado}>Descartar</button> : null}
      </div>
      {ocupado && !previa ? <p className="erp-secundario" role="status">Revisando el archivo…</p> : null}
      {aviso ? <p className={`erp-aviso ${aviso.tono}`} role={aviso.tono === 'error' ? 'alert' : 'status'}>{aviso.texto}</p> : null}
      {lectura && !lectura.errores.length && !lectura.filas.length ? <p className="erp-aviso espera">La plantilla no tiene ningún importe completado.</p> : null}
      {errores.length > 0 ? (
        <>
          <p className="erp-aviso error" role="alert">{plural(errores.length, 'fila por corregir', 'filas por corregir')} en {archivo}. No se guardó nada: corrija el archivo y vuelva a cargarlo.</p>
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
            <thead><tr><th>Hoja</th><th className="num">Fila</th><th>Qué corregir</th></tr></thead>
            <tbody>{errores.slice(0, 200).map((x, i) => <tr key={i}><td>{x.hoja}</td><td className="num">{x.fila || ''}</td><td>{x.mensaje}</td></tr>)}</tbody>
          </table></div>
        </>
      ) : previa && lectura ? (
        <>
          <p className="erp-aviso ok" role="status">Revisado sin errores: {plural(previa.nuevas, 'nueva', 'nuevas')}, {plural(previa.cambian, 'corregida', 'corregidas')} y {plural(previa.iguales, 'ya cargada', 'ya cargadas')}.
            {lectura.sinImporte > 0 ? ` ${plural(lectura.sinImporte, 'fila sin importe no se carga', 'filas sin importe no se cargan')}.` : ''}</p>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Hoja</th><th className="num">Fila</th><th>Titular</th><th>Documento</th><th>Moneda</th><th className="num">Importe</th><th>Resultado</th></tr></thead>
            <tbody>{lectura.filas.slice(0, 500).map((x, i) => {
              const e = previa.filas[i]?.estado ?? 'nueva';
              return <tr key={i}><td>{x.hoja}</td><td className="num">{x.fila}</td><td>{x.nombre ?? x.nit ?? x.cuenta}</td><td>{x.documento ?? 'Saldo'}</td><td>{x.moneda}</td>
                <td className="num">{x.importe?.toLocaleString('es-BO', { minimumFractionDigits: 2 })}</td><td><Chip tono={TONO[e]}>{TEXTO[e]}</Chip></td></tr>;
            })}</tbody>
          </table></div>
        </>
      ) : null}
    </section>
  );
}
