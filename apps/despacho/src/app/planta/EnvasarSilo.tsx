'use client';
import { useActionState, useEffect, useState } from 'react';
import { envasarDesdeSilo } from './acciones';
import CamposFirma from './CamposFirma';
import { nuevoUid } from './Teclado';
import { PRESENTACIONES } from '@/lib/turnos';
import { repartoFifo, type LoteSilo } from '@/lib/estimado';
export type { LoteSilo };
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

export interface SiloHarina { id: string; codigo: string; nombre: string | null; linea_id: string; linea: string; lotes: LoteSilo[] }
export interface ProductoHarina { id: string; nombre: string; linea_id: string }

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');
const fechaCorta = (d: string) => d.split('-').reverse().slice(0, 2).join('/');
const PRES = PRESENTACIONES.filter((p) => p.id !== 'granel');

/** «yyyy-mm-ddThh:mm» de ahora en La Paz (UTC−4) para el campo de fecha y hora. */
function ahoraLaPaz(): string {
  return new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 16);
}

/**
 * Harina · envasado desde silo sin turno de producción (diseño «H2 envasado desde silo»):
 * silo, producto, presentación y cantidad; sale el lote más antiguo primero; firma del encargado con su PIN.
 */
export default function EnvasarSilo({ silos, productos, jefes, siloInicial }: {
  silos: SiloHarina[]; productos: ProductoHarina[]; jefes: { id: string; nombre: string }[]; siloInicial?: string;
}) {
  const [estado, accion, pendiente] = useActionState<Resultado | null, FormData>(envasarDesdeSilo, null);
  const [uid, setUid] = useState(nuevoUid);
  const [siloId, setSiloId] = useState(siloInicial ?? (silos.filter((s) => s.lotes.length).length === 1 ? silos.find((s) => s.lotes.length)!.id : ''));
  const silo = silos.find((s) => s.id === siloId);
  const deLinea = productos.filter((p) => p.linea_id === silo?.linea_id);
  const [productoId, setProductoId] = useState('');
  const producto = deLinea.find((p) => p.id === productoId) ?? (deLinea.length === 1 ? deLinea[0] : undefined);
  const [pres, setPres] = useState<string>('saco_50');
  const [unidades, setUnidades] = useState('');
  const [balanza, setBalanza] = useState('');
  const [fecha, setFecha] = useState(ahoraLaPaz);
  const p = PRES.find((x) => x.id === pres)!;
  const n = Number(unidades.replace(/\./g, '')) || 0;
  const kgBalanza = pres === 'big_bag_1200' && balanza.trim() ? Number(balanza.replace(/\./g, '').replace(',', '.')) || 0 : 0;
  const kg = kgBalanza || n * (p.kg ?? 0);
  const saldo = silo ? silo.lotes.reduce((a, l) => a + l.saldo_kg, 0) : 0;
  const fifo = silo && kg > 0 ? repartoFifo(silo.lotes, kg) : null;

  // Registrado: nuevo identificador y cantidad en blanco para el siguiente envasado.
  useEffect(() => {
    if (estado?.ok) { setUid(nuevoUid()); setUnidades(''); setBalanza(''); setFecha(ahoraLaPaz()); }
  }, [estado]);

  return (
    <form action={accion} className="pl-dos es-form">
      <input type="hidden" name="uid" value={uid} />
      <input type="hidden" name="silo_id" value={siloId} />
      <input type="hidden" name="producto_id" value={producto?.id ?? ''} />
      <input type="hidden" name="presentacion" value={pres} />
      <div className="pl-columna">
        <h2 className="pl-paso">1. ¿De qué silo sale?</h2>
        <div className="pl-silos">
          {silos.map((s) => {
            const kgS = s.lotes.reduce((a, l) => a + l.saldo_kg, 0);
            return (
              <button key={s.id} type="button" className={`pl-silo${siloId === s.id ? ' activo' : ''}`} aria-pressed={siloId === s.id}
                onClick={() => { setSiloId(s.id); setProductoId(''); }}>
                <strong>{s.codigo}</strong>
                <span>{kgS > 0 ? `≈ ${n0(kgS)} kg · ${s.lotes.length} ${s.lotes.length === 1 ? 'lote' : 'lotes'}` : 'Vacío'}</span>
              </button>
            );
          })}
          {silos.length === 0 && <p className="ayuda">No hay silos de producto de una línea con producción estimada (Catálogos → Planta → Silos).</p>}
        </div>
        {silo && silo.lotes.length > 0 && (
          <p className="ayuda">Lotes en {silo.codigo}, del más antiguo: {silo.lotes.map((l) => `${l.codigo} (${fechaCorta(l.fecha_produccion)}, ${n0(l.saldo_kg)} kg)`).join(' · ')}</p>
        )}

        {deLinea.length > 1 && (<>
          <h2 className="pl-paso">2. ¿Qué producto?</h2>
          <div className="pl-chips pl-chips-anchos">
            {deLinea.map((x) => (
              <button key={x.id} type="button" className={producto?.id === x.id ? 'activo' : undefined} aria-pressed={producto?.id === x.id}
                onClick={() => setProductoId(x.id)}>{x.nombre}</button>
            ))}
          </div>
        </>)}

        <h2 className="pl-paso">{deLinea.length > 1 ? 3 : 2}. Presentación y cantidad</h2>
        <div className="pl-chips pl-chips-anchos">
          {PRES.map((x) => (
            <button key={x.id} type="button" className={pres === x.id ? 'activo' : undefined} aria-pressed={pres === x.id}
              onClick={() => setPres(x.id)}>{x.texto}</button>
          ))}
        </div>
        <div className="es-fila">
          <label>{p.unidad === 'big bags' ? 'Big bags' : 'Sacos'}
            <input name="unidades" inputMode="numeric" required value={unidades} onChange={(e) => setUnidades(e.target.value)} placeholder="Ej. 100" />
          </label>
          {pres === 'big_bag_1200' && (
            <label>Peso de balanza (kg, opcional)
              <input name="kg_balanza" inputMode="decimal" value={balanza} onChange={(e) => setBalanza(e.target.value)} placeholder="Ej. 2.410" />
            </label>
          )}
          <label>Fecha y hora
            <input type="datetime-local" name="envasado_en" required value={fecha} onChange={(e) => setFecha(e.target.value)} />
          </label>
        </div>
        <div className="es-fila">
          <label>Destino (opcional)<input name="destino" maxLength={120} placeholder="Ej. Almacén PT, pedido de Molinorte" /></label>
          <label>Nota (opcional)<input name="nota" maxLength={500} /></label>
        </div>
      </div>

      <aside className="pl-panel es-resumen">
        <h2>Resumen</h2>
        <p className="es-total"><strong>{n0(kg)} kg</strong> {n > 0 && <span>· {n.toLocaleString('es-BO')} {p.unidad}</span>}</p>
        {silo && <p className="ayuda">En {silo.codigo} hay ≈ {n0(saldo)} kg estimados.</p>}
        {fifo && (
          <ul className="es-fifo">
            {fifo.partes.map((x) => <li key={x.codigo}><span>{x.codigo} · {fechaCorta(x.fecha)}</span><strong>{n0(x.kg)} kg</strong></li>)}
            {fifo.falta > 0 && <li className="es-falta"><span>Más de lo estimado (ajuste)</span><strong>{n0(fifo.falta)} kg</strong></li>}
          </ul>
        )}
        {fifo && fifo.falta > 0 && <p className="ayuda">El silo tiene menos de lo estimado: la diferencia se anota como ajuste y se revisa en el corte quincenal.</p>}
        <p className="ayuda">Los sacos llevan la fecha de producción del lote del que salen.</p>
        <CamposFirma jefes={jefes} />
        {estado && <div role="status" className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
        <button type="submit" className="boton pl-boton-grande" disabled={pendiente || !silo || !producto || kg <= 0}>
          {pendiente ? 'Registrando…' : 'Registrar envasado'}
        </button>
      </aside>
    </form>
  );
}
