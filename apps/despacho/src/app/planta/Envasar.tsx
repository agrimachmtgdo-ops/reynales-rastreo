'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useState, useTransition } from 'react';
import { envasar } from './acciones';
import Teclado, { leerNumero, mostrarNumero, nuevoUid } from './Teclado';
import { PRESENTACIONES, type Presentacion } from '@/lib/turnos';

export interface ProductoEnvasado { id: string; nombre: string; codigo: string | null; clase_tamano: string | null }
export interface LoteTurno { id: string; codigo: string; producto_id: string; presentacion: Presentacion; estado: string; clase: string; silo_id: string | null; unidades: number | null; kg: number }
interface Jefe { id: string; nombre: string }

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');

/** Envasado del turno (diseño «Registro de turnos - v2»): producto, presentación, sacos y PIN del jefe. */
export default function Envasar({ turnoId, linea, productos, lotes, jefes, jefeInicial }: {
  turnoId: string; linea: string; productos: ProductoEnvasado[]; lotes: LoteTurno[]; jefes: Jefe[]; jefeInicial: string;
}) {
  const router = useRouter();
  const [uid] = useState(nuevoUid);
  const [productoId, setProductoId] = useState(productos.length === 1 ? productos[0]!.id : '');
  const [pres, setPres] = useState<Presentacion>('saco_50');
  const [valor, setValor] = useState('');
  const [jefeId, setJefeId] = useState(jefeInicial);
  const [pin, setPin] = useState('');
  const [nota, setNota] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();

  const p = PRESENTACIONES.find((x) => x.id === pres)!;
  const granel = pres === 'granel';
  const n = leerNumero(valor);
  const kg = n == null ? 0 : granel ? n : n * p.kg!;
  const producto = productos.find((x) => x.id === productoId);
  // Lote del turno al que se suma (mismo producto y presentación, sin liberar).
  const lote = [...lotes].reverse().find((l) => l.clase === 'terminado' && l.producto_id === productoId && l.presentacion === pres
    && (l.estado === 'en_analisis' || l.estado === 'en_produccion'));
  const cantidad = (x: number) => (granel ? `${n0(x)} kg` : `${n0(x)} ${p.unidad}`);

  const falta = !productoId ? 'Elija el producto.'
    : !n || n <= 0 ? (granel ? 'Escriba los kg.' : `Escriba cuántos ${p.unidad}.`)
    : !granel && !Number.isInteger(n) ? `Escriba ${p.unidad} enteros.`
    : !jefeId ? 'Elija el jefe de turno que firma.'
    : !/^[0-9]{4,6}$/.test(pin) ? 'Escriba el PIN del jefe de turno (4 a 6 números).'
    : null;

  function registrar() {
    if (falta) return setError(falta);
    iniciar(async () => {
      try {
        const r = await envasar(turnoId, {
          uid, producto_id: productoId, presentacion: pres, unidades: granel ? null : n, kg: granel ? n : null,
          jefe_id: jefeId, pin, nota: nota.trim() || null,
        });
        if (!r.ok) { setPin(''); return setError(r.mensaje); }
        router.push(`/planta/${turnoId}?ok=${encodeURIComponent(`${cantidad(n!)} al lote ${r.codigo ?? ''}`.trim())}`);
      } catch {
        setError(typeof navigator !== 'undefined' && !navigator.onLine
          ? 'Sin conexión: envasar necesita señal. Vuelva a tocar «Registrar» cuando tenga señal; no se duplica.'
          : 'No se pudo registrar. Vuelva a intentar; no se duplica.');
      }
    });
  }

  return (
    <div className="pl-dos">
      <div className="pl-columna">
        <h2 className="pl-paso">1. ¿Qué producto sale?</h2>
        <div className="pl-silos">
          {productos.map((x) => (
            <button key={x.id} type="button" className={`pl-silo${productoId === x.id ? ' activo' : ''}`} aria-pressed={productoId === x.id}
              onClick={() => { setProductoId(x.id); setError(null); }}>
              <strong>{x.clase_tamano ?? x.nombre}</strong>
              <span>{x.clase_tamano ? x.nombre : x.codigo ?? ''}</span>
            </button>
          ))}
          {productos.length === 0 && <p className="ayuda">La línea no tiene producto asignado. Asígnelo en Catálogos → Planta → Líneas.</p>}
        </div>

        <h2 className="pl-paso">2. ¿En qué presentación?</h2>
        <div className="pl-chips pl-chips-anchos">
          {PRESENTACIONES.map((x) => (
            <button key={x.id} type="button" className={pres === x.id ? 'activo' : undefined} aria-pressed={pres === x.id}
              onClick={() => { setPres(x.id); setValor(''); setError(null); }}>{x.texto}</button>
          ))}
        </div>

        {producto && (<>
          <h2 className="pl-paso">3. Lote de este turno</h2>
          <div className="pl-lote-turno">
            <span>
              <strong>{lote ? `${lote.codigo} · ` : 'Lote nuevo · '}{producto.nombre} · {p.texto}</strong>
              <small>{lote
                ? `Ya tiene ${cantidad(granel ? Number(lote.kg) : Number(lote.unidades ?? 0))} de este turno · se suman · queda «en análisis» hasta que Calidad lo libere`
                : 'Se crea con el código de siempre · queda «en análisis» hasta que Calidad lo libere'}</small>
            </span>
            <em className="pl-etiqueta-oro">En análisis</em>
          </div>
        </>)}

        <details className="pl-nota-extra">
          <summary>Agregar una nota (opcional)</summary>
          <textarea value={nota} onChange={(e) => setNota(e.target.value)} rows={2} maxLength={500} />
        </details>

        {n != null && n > 0 && producto && (
          <div className="pl-va-registrar">
            <small>Va a registrar</small>
            <strong>{granel ? `${mostrarNumero(valor)} kg` : `${mostrarNumero(valor)} ${p.unidad} · ${n0(kg)} kg`}</strong>
            <span>de {producto.nombre} {granel ? 'a granel' : `en ${p.texto.toLowerCase()}`} {lote ? `al lote ${lote.codigo} (total ${cantidad((granel ? Number(lote.kg) : Number(lote.unidades ?? 0)) + n)})` : `en un lote nuevo de ${linea}`}</span>
          </div>
        )}
      </div>

      <aside className="pl-panel pl-teclado">
        <Teclado etiqueta={granel ? 'Kilos' : `Cantidad de ${p.unidad}`} sufijo={granel ? 'kg' : p.unidad} valor={valor} decimales={granel}
          onCambio={(v) => { setError(null); setValor(v); }} />
        <div className="pl-firma-envasado">
          <label>Jefe de turno que firma
            <select value={jefeId} onChange={(e) => { setJefeId(e.target.value); setError(null); }}>
              {jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}
            </select>
          </label>
          <label>PIN
            <input type="password" inputMode="numeric" autoComplete="off" maxLength={6} value={pin} className="pl-pin"
              onChange={(e) => { setPin(e.target.value.replace(/\D/g, '')); setError(null); }} />
          </label>
        </div>
        {error && <div role="alert" className="mensaje-error">{error}</div>}
        <button type="button" className="boton pl-boton-grande" onClick={registrar} disabled={pendiente}>
          {pendiente ? 'Registrando…' : `Registrar ${n ? (granel ? `${mostrarNumero(valor)} kg` : `${mostrarNumero(valor)} ${p.unidad}`) : ''}`}
        </button>
        <p className="ayuda">{granel ? 'A granel se anotan los kg.' : `Kilos = ${p.unidad} × ${n0(p.kg!)} kg.`} Envasar necesita conexión y el PIN del jefe. Un error se anula con motivo y se resta del lote.</p>
        <Link href={`/planta/${turnoId}`} className="enlace-cancelar">Cancelar</Link>
      </aside>
    </div>
  );
}
