'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useMemo, useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { cuadreConciliacion, fechaCorta, leerMonto, monto as dinero, type Moneda } from '@/lib/tesoreria';
import { guardarConciliacion } from '../accionesControl';

export interface LineaPrevia { id: string; fecha: string; numero: string; origen: string; detalle: string; direccion: 'entra' | 'sale'; monto: number; sugerido: boolean }
export interface PartidaPrevia { id: string; fecha: string; descripcion: string; direccion: 'entra' | 'sale'; monto: number; responsable: string | null; vence: string; vencida: boolean }

type Estado = { tipo: 'ok' | 'error' | 'avance'; texto: string } | null;
const cifra = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const conSigno = (n: number) => `${n < 0 ? '− ' : '+ '}${cifra(Math.abs(n))}`;

async function subirExtracto(archivo: File, fecha: string, avisar: (t: string) => void): Promise<string> {
  const { prepararArchivo } = await import('@/lib/comprimir');
  avisar('Preparando el extracto…');
  const listo = await prepararArchivo(archivo);
  const ruta = `conc/${fecha.slice(0, 4)}/${crypto.randomUUID()}.${listo.extension}`;
  await subirConAvance(ruta, listo.blob, listo.tipo, (p) => avisar(`Subiendo el extracto… ${p} %`), 'tesoreria');
  return ruta;
}

/**
 * E3 · Conciliación de banco (diseño «Tesorería - E3 conciliación de banco y control»): marcar lo que ya está en
 * el extracto, ver las partidas del banco y el cuadre en vivo; se guarda solo con diferencia 0.
 */
export default function ConciliarBanco({ cuentaId, cuenta, moneda, fecha, saldoLibro, lineas, partidas }: {
  cuentaId: string; cuenta: string; moneda: Moneda; fecha: string; saldoLibro: number; lineas: LineaPrevia[]; partidas: PartidaPrevia[];
}) {
  const router = useRouter();
  const [marcados, setMarcados] = useState<Set<string>>(() => new Set(lineas.filter((l) => l.sugerido).map((l) => l.id)));
  const [extracto, setExtracto] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<Estado>(null);
  const [enviando, setEnviando] = useState(false);
  const valorExtracto = leerMonto(extracto);
  const c = useMemo(() => cuadreConciliacion(saldoLibro, lineas, marcados, partidas, valorExtracto), [saldoLibro, lineas, marcados, partidas, valorExtracto]);

  const alternar = (id: string) => setMarcados((m) => {
    const n = new Set(m);
    if (n.has(id)) n.delete(id); else n.add(id);
    return n;
  });

  async function guardar() {
    setEstado(null);
    if (valorExtracto === null) return setEstado({ tipo: 'error', texto: 'Escriba el saldo del extracto.' });
    if (!c.cuadra) return setEstado({ tipo: 'error', texto: `Queda una diferencia sin explicar de ${dinero(c.diferencia ?? 0, moneda)}. Revise lo marcado o agregue la partida que falta.` });
    setEnviando(true);
    try {
      const ruta = archivo ? await subirExtracto(archivo, fecha, (t) => setEstado({ tipo: 'avance', texto: t })) : null;
      const r = await guardarConciliacion({ cuenta_id: cuentaId, fecha, saldo_extracto: valorExtracto, marcados: [...marcados], extracto_ruta: ruta });
      if (!r.ok) return setEstado({ tipo: 'error', texto: r.mensaje });
      setEstado({ tipo: 'ok', texto: r.mensaje });
      router.refresh();
    } catch (e) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(e, 'No se pudo guardar la conciliación.') });
    } finally {
      setEnviando(false);
    }
  }

  return (
    <div className="teso-arqueo">
      <div className="teso-arqueo-col">
        <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="conc-libro">
          <div className="teso-tabla-cabeza">
            <div>
              <h2 id="conc-libro">{cuenta} · extracto al {fechaCorta(fecha)}</h2>
              <p className="ayuda">Marque lo que ya aparece en el extracto. Lo que no esté marcado queda como «en el libro, no en el banco».</p>
            </div>
            {lineas.length > 0 && (
              <div className="teso-botones-fila">
                <button type="button" className="boton secundario boton-chico" onClick={() => setMarcados(new Set(lineas.map((l) => l.id)))}>Marcar todo</button>
                <button type="button" className="boton secundario boton-chico" onClick={() => setMarcados(new Set())}>Quitar marcas</button>
              </div>
            )}
          </div>
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas teso-tabla">
              <thead><tr><th>Está</th><th>Fecha</th><th>Movimiento del libro</th><th className="num">Monto</th></tr></thead>
              <tbody>
                {lineas.map((l) => {
                  const esta = marcados.has(l.id);
                  return (
                    <tr key={l.id} className={esta ? undefined : 'teso-sin-marcar'}>
                      <td data-etiqueta="Está">
                        <input type="checkbox" className="teso-marca" checked={esta} onChange={() => alternar(l.id)} aria-label={`${l.numero} está en el extracto`} />
                      </td>
                      <td data-etiqueta="Fecha">{fechaCorta(l.fecha)}</td>
                      <td data-etiqueta="Movimiento"><strong>{l.detalle}</strong>
                        <span className="sub-celda">{l.numero}{l.sugerido ? ' · viene de una partida del banco' : ''}{esta ? '' : ' · todavía no en el banco: queda como partida'}</span></td>
                      <td className={`num ${l.direccion === 'sale' ? 'teso-rojo' : 'teso-verde'}`} data-etiqueta="Monto">{l.direccion === 'sale' ? '− ' : '+ '}{cifra(l.monto)}</td>
                    </tr>
                  );
                })}
                {!lineas.length && <tr><td colSpan={4} className="ayuda">No hay movimientos del libro pendientes de ver en el extracto hasta esta fecha.</td></tr>}
              </tbody>
            </table>
          </div>
        </section>
      </div>

      <div className="teso-arqueo-lado">
        <section className="tarjeta" aria-labelledby="conc-cuadre">
          <h2 id="conc-cuadre">Cuadre al {fechaCorta(fecha)}</h2>
          <dl className="teso-cuadre">
            <div><dt>Saldo del libro</dt><dd>{dinero(saldoLibro, moneda)}</dd></div>
            <div><dt>En el libro, no en el banco ({c.abiertas})</dt><dd>{conSigno(c.libroNoBanco)}</dd></div>
            <div><dt>En el banco, no en el libro ({partidas.length})</dt><dd>{conSigno(c.bancoNoLibro)}</dd></div>
            <div className="teso-cuadre-total"><dt>El extracto debería decir</dt><dd>{dinero(c.debeDecir, moneda)}</dd></div>
          </dl>
          <div className="teso-form teso-form-columna">
            <label>Saldo del extracto (escríbalo)<input inputMode="decimal" value={extracto} onChange={(e) => setExtracto(e.target.value)} placeholder="0,00" /></label>
            {c.diferencia !== null && (
              <p className={`teso-resultado ${c.cuadra ? 'cuadra' : 'diferencia'}`} role="status">
                <span>Diferencia sin explicar</span><strong>{c.cuadra ? '0,00' : conSigno(c.diferencia)}</strong>
              </p>
            )}
            <label>Extracto (PDF o foto)<input className="teso-archivo" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></label>
            <button type="button" className="boton" onClick={guardar} disabled={enviando || !c.cuadra}>{enviando ? 'Guardando…' : 'Guardar conciliación'}</button>
            {estado && <p className={estado.tipo === 'error' ? 'mensaje-error' : estado.tipo === 'ok' ? 'mensaje-ok' : 'ayuda'} role={estado.tipo === 'error' ? 'alert' : 'status'}>{estado.texto}</p>}
            <p className="ayuda">Se guarda solo con diferencia 0 y queda «por revisar» hasta que otra persona la mire. Las líneas y partidas abiertas pasan a la siguiente conciliación.</p>
          </div>
        </section>
      </div>
    </div>
  );
}
