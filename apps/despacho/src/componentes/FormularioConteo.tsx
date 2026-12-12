'use client';
import { mensajeFallo } from '@/lib/subir';
import { useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { PRESENTACIONES, nombrePresentacion } from '@/lib/lotes';
import type { LoteCamionTransbordo, LoteDisponible } from '@/lib/transbordo';
import type { DatosConteo, Resultado } from '@/app/transbordo/acciones';
import { SelectorFotos, subirFotosTransbordo, usarFotos } from './FotosTransbordo';

const kgPorUnidad = (p: string) => PRESENTACIONES.find((x) => x.id === p)?.kg ?? null;
const numero = (t: string) => (t.trim() === '' ? null : Number(t.replace(',', '.')));
const miles = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 1 });
const clave = (l: { producto_id: string; lote: string }) => `${l.producto_id}|${l.lote}`;

/**
 * Conteo de lo que el operador cargó en un camión suyo: cantidad, precinto, fotos y, si la carga
 * se divide en varios camiones, qué lotes lleva este. Con un solo camión, hereda todos los lotes.
 */
export default function FormularioConteo({
  asignacionId, misionId, camionesDelTramo, disponibles, repartidas, actual, lotesActuales, precinto, recibidoKg, registrar,
}: {
  asignacionId: string;
  misionId: string;
  camionesDelTramo: number;
  disponibles: LoteDisponible[];
  /** Unidades y kg de cada lote ya puestos en otros camiones. */
  repartidas: Record<string, { unidades: number; kg: number }>;
  actual: { presentacion: string | null; unidades: number | null; kg: number } | null;
  lotesActuales: LoteCamionTransbordo[];
  precinto: string | null;
  recibidoKg: number | null;
  registrar: (asignacionId: string, misionId: string, d: DatosConteo) => Promise<Resultado>;
}) {
  const router = useRouter();
  const presentaciones = [...new Set(disponibles.map((l) => l.presentacion))];
  const inicial = actual?.presentacion ?? (presentaciones.length === 1 ? presentaciones[0]! : 'granel');
  const [presentacion, setPresentacion] = useState(inicial);
  const porUnidad = kgPorUnidad(presentacion);
  const [cantidad, setCantidad] = useState(actual ? String(porUnidad && actual.unidades != null ? actual.unidades : actual.kg) : '');
  const [nuevoPrecinto, setNuevoPrecinto] = useState(precinto ?? '');
  const [lotes, setLotes] = useState<Record<string, string>>(() =>
    Object.fromEntries(lotesActuales.map((l) => [clave(l), String(l.presentacion === 'granel' ? l.kg : l.unidades ?? '')])));
  const fotos = usarFotos();
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const dividida = camionesDelTramo > 1 && disponibles.length > 0;

  const n = numero(cantidad);
  const kg = n == null || Number.isNaN(n) ? null : porUnidad ? n * porUnidad : n;

  /** Si el operador marca lotes, la cantidad del camión es la suma de ellos. */
  const sumaLotes = disponibles.reduce((t, l) => {
    const v = numero(lotes[clave(l)] ?? '');
    if (v == null || Number.isNaN(v)) return t;
    return t + (l.presentacion === 'granel' ? v : v * (kgPorUnidad(l.presentacion) ?? 0));
  }, 0);

  async function enviar(e: FormEvent) {
    e.preventDefault();
    setEstado(null);
    if (kg == null || kg <= 0) return setEstado({ tipo: 'error', texto: porUnidad ? 'Escriba cuántos sacos o big bags cargó.' : 'Escriba los kilos que cargó.' });
    if (porUnidad && !Number.isInteger(n)) return setEstado({ tipo: 'error', texto: 'La cantidad de sacos o big bags es un número entero.' });
    if (!nuevoPrecinto.trim()) return setEstado({ tipo: 'error', texto: 'Escriba el número de precinto del camión.' });
    const elegidos = dividida
      ? disponibles.flatMap((l) => {
          const v = numero(lotes[clave(l)] ?? '');
          if (v == null || Number.isNaN(v) || v <= 0) return [];
          return [{ producto_id: l.producto_id, lote: l.lote, unidades: l.presentacion === 'granel' ? null : v, kg: l.presentacion === 'granel' ? v : null }];
        })
      : [];
    if (dividida && elegidos.length === 0) return setEstado({ tipo: 'error', texto: 'Indique qué lotes lleva este camión y cuántos sacos o kilos de cada uno.' });
    if (fotos.fotos.length < 1) return setEstado({ tipo: 'error', texto: 'Tome al menos una foto de la carga en el camión.' });
    setOcupado(true);
    try {
      const rutas = await subirFotosTransbordo(misionId, fotos.fotos, (t) => setEstado({ tipo: 'avance', texto: t }));
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await registrar(asignacionId, misionId, {
        presentacion, unidades: porUnidad ? n : null, kg: porUnidad ? null : n,
        precinto: nuevoPrecinto.trim(), fotos: rutas, lotes: elegidos,
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) { fotos.limpiar(); router.refresh(); }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeFallo(err, 'No se pudo guardar el conteo.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <form className="inspeccion" onSubmit={enviar} noValidate>
      {estado && (
        <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>
      )}
      <fieldset disabled={ocupado} style={{ border: 0, padding: 0, margin: 0 }}>
        <div className="rejilla">
          <label><span className="etiqueta-campo">Presentación</span>
            <select value={presentacion} onChange={(e) => setPresentacion(e.target.value)}>
              {PRESENTACIONES.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
            </select>
          </label>
          <label><span className="etiqueta-campo">{porUnidad ? 'Cantidad cargada' : 'Kg cargados'} <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <input aria-required="true" value={cantidad} onChange={(e) => setCantidad(e.target.value)} inputMode="decimal" maxLength={8} placeholder={porUnidad ? 'Ej. 290' : 'Ej. 14500'} />
          </label>
          <label><span className="etiqueta-campo">N.º de precinto <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <input aria-required="true" value={nuevoPrecinto} onChange={(e) => setNuevoPrecinto(e.target.value)} maxLength={60} />
          </label>
        </div>
        {kg != null && <p className="ayuda">Este camión: {miles(kg)} kg{recibidoKg ? ` · recibido de fábrica: ${miles(recibidoKg)} kg en total` : ''}.</p>}

        {disponibles.length > 0 && !dividida && (
          <p className="ayuda">La carga pasa completa a este camión: lleva todos los lotes que llegaron ({disponibles.map((l) => l.lote).join(', ')}).</p>
        )}
        {dividida && (
          <div className="lotes-transbordo">
            <span className="etiqueta-campo">Lotes que lleva este camión <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <p className="ayuda">La carga va en {camionesDelTramo} camiones. Deje en blanco los lotes que no lleva.</p>
            {disponibles.map((l) => {
              const k = clave(l);
              const otros = repartidas[k];
              const granel = l.presentacion === 'granel';
              const quedan = granel ? l.kg - (otros?.kg ?? 0) : (l.unidades ?? 0) - (otros?.unidades ?? 0);
              return (
                <label key={k} className="lote-transbordo">
                  <span>
                    <strong>{l.lote}</strong> · {l.producto} · {nombrePresentacion(l.presentacion)}
                    <br /><span className="ayuda">Llegaron {granel ? `${miles(l.kg)} kg` : `${miles(l.unidades ?? 0)}`}{otros ? ` · quedan ${miles(Math.max(0, quedan))} sin repartir` : ''}</span>
                  </span>
                  <input value={lotes[k] ?? ''} onChange={(e) => setLotes((x) => ({ ...x, [k]: e.target.value }))}
                    inputMode="decimal" maxLength={8} placeholder={granel ? 'kg' : 'sacos'} aria-label={`${granel ? 'Kg' : 'Unidades'} del lote ${l.lote}`} />
                </label>
              );
            })}
            {sumaLotes > 0 && kg != null && Math.abs(sumaLotes - kg) > kg * 0.005 && (
              <p className="alerta">Los lotes suman {miles(sumaLotes)} kg y el camión lleva {miles(kg)} kg. Revise las cantidades.</p>
            )}
          </div>
        )}
      </fieldset>
      <SelectorFotos estado={fotos} texto="Fotos de la carga en el camión (1 a 4)" ocupado={ocupado} />
      <div className="acciones-inspeccion">
        <button className="boton" disabled={ocupado}>{ocupado ? 'Guardando…' : actual ? 'Guardar corrección' : 'Guardar conteo'}</button>
      </div>
    </form>
  );
}
