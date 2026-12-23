'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useMemo, useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { BILLETES, MOTIVO_ARQUEO, leerMonto, monto as dinero, resultadoArqueo, totalContado, type Moneda } from '@/lib/tesoreria';
import { registrarArqueo } from '../accionesControl';

export interface PrevioArqueo {
  caja: string; moneda: Moneda; custodio_id: string | null; anterior: number; entra: number; sale: number; esperado: number;
  pendientes: number; pendientes_monto: number;
}
export interface PersonaOpcion { id: string; nombre: string }

type Estado = { tipo: 'ok' | 'error' | 'avance'; texto: string } | null;
const cifra = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

/** Sube la foto del conteo a «tesoreria/arq/AAAA/<uuid>.<ext>» y devuelve la ruta. */
async function subirFoto(archivo: File, fecha: string, avisar: (t: string) => void): Promise<string> {
  const { prepararArchivo } = await import('@/lib/comprimir');
  avisar('Preparando la foto…');
  const listo = await prepararArchivo(archivo);
  const ruta = `arq/${fecha.slice(0, 4)}/${crypto.randomUUID()}.${listo.extension}`;
  await subirConAvance(ruta, listo.blob, listo.tipo, (p) => avisar(`Subiendo la foto… ${p} %`), 'tesoreria');
  return ruta;
}

/**
 * E3 · Arqueo de caja (diseño «Tesorería - E3 arqueo de caja»): quién cuenta y cuándo, conteo por billete,
 * resultado contra el libro y explicación de la diferencia.
 */
export default function ArqueoCaja({ cuentaId, fecha, previo, personas }: {
  cuentaId: string; fecha: string; previo: PrevioArqueo; personas: PersonaOpcion[];
}) {
  const router = useRouter();
  const billetes = BILLETES[previo.moneda];
  const [cantidades, setCantidades] = useState<Record<string, string>>({});
  const [monedas, setMonedas] = useState('');
  const [motivo, setMotivo] = useState('cierre_dia');
  const [custodio, setCustodio] = useState(previo.custodio_id ?? '');
  const [explicacion, setExplicacion] = useState('');
  const [responsable, setResponsable] = useState('');
  const [vence, setVence] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<Estado>(null);
  const [enviando, setEnviando] = useState(false);

  const contado = useMemo(() => totalContado(cantidades, monedas), [cantidades, monedas]);
  const tocado = Object.values(cantidades).some((v) => v.trim() !== '') || monedas.trim() !== '';
  const res = resultadoArqueo(contado, previo.esperado);
  const hayDiferencia = tocado && res.texto !== 'Cuadra';
  const corta = previo.moneda === 'USD' ? 'USD' : 'Bs';

  async function guardar() {
    setEstado(null);
    if (!tocado) return setEstado({ tipo: 'error', texto: 'Escriba cuántos billetes hay (o el total de monedas).' });
    for (const [b, v] of Object.entries(cantidades)) {
      if (v.trim() !== '' && !/^\d+$/.test(v.trim())) return setEstado({ tipo: 'error', texto: `La cantidad de billetes de ${corta} ${b} debe ser un número entero.` });
    }
    if (hayDiferencia) {
      if (explicacion.trim().length < 10) return setEstado({ tipo: 'error', texto: 'Explique qué pasó (al menos 10 letras).' });
      if (!responsable) return setEstado({ tipo: 'error', texto: 'Elija quién resuelve la diferencia.' });
      if (!vence) return setEstado({ tipo: 'error', texto: 'Elija hasta cuándo se resuelve.' });
    }
    setEnviando(true);
    try {
      const ruta = archivo ? await subirFoto(archivo, fecha, (t) => setEstado({ tipo: 'avance', texto: t })) : null;
      const denominaciones: Record<string, number> = {};
      for (const [b, v] of Object.entries(cantidades)) if (v.trim() !== '' && Number(v) > 0) denominaciones[b] = Number(v);
      const m = leerMonto(monedas);
      if (m && m > 0) denominaciones.monedas = m;
      const r = await registrarArqueo({
        cuenta_id: cuentaId, fecha, motivo, custodio_id: custodio || null, denominaciones,
        explicacion: hayDiferencia ? explicacion.trim() : null, responsable_id: hayDiferencia ? responsable : null,
        vence: hayDiferencia ? vence : null, evidencia_ruta: ruta,
      });
      if (!r.ok) return setEstado({ tipo: 'error', texto: r.mensaje });
      setEstado({ tipo: 'ok', texto: r.mensaje });
      setCantidades({}); setMonedas(''); setExplicacion(''); setResponsable(''); setVence(''); setArchivo(null);
      router.refresh();
    } catch (e) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(e, 'No se pudo guardar el arqueo.') });
    } finally {
      setEnviando(false);
    }
  }

  return (
    <div className="teso-arqueo">
      <div className="teso-arqueo-col">
        <section className="tarjeta" aria-labelledby="arq-quien">
          <h2 id="arq-quien">1 · Quién cuenta y cuándo</h2>
          <div className="teso-form teso-arqueo-datos">
            <label>Custodio (quien entrega)
              <select value={custodio} onChange={(e) => setCustodio(e.target.value)}>
                <option value="">Sin custodio asignado</option>
                {personas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            </label>
            <label>Motivo
              <select value={motivo} onChange={(e) => setMotivo(e.target.value)}>
                {Object.entries(MOTIVO_ARQUEO).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select>
            </label>
          </div>
        </section>

        <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="arq-conteo">
          <div className="teso-tabla-cabeza"><h2 id="arq-conteo">2 · Conteo por billete y moneda</h2><span className="ayuda">Escriba cuántos hay de cada uno</span></div>
          <div className="teso-billetes">
            {billetes.map((b) => {
              const v = cantidades[b] ?? '';
              const n = /^\d+$/.test(v.trim()) ? Number(v) : 0;
              return (
                <div key={b} className="teso-billetes-fila">
                  <label htmlFor={`billete-${b}`}>{corta} {b}</label>
                  <input id={`billete-${b}`} inputMode="numeric" value={v} placeholder="0"
                    onChange={(e) => setCantidades((c) => ({ ...c, [b]: e.target.value }))} />
                  <span className="num">{cifra(b * n)}</span>
                </div>
              );
            })}
            <div className="teso-billetes-fila">
              <label htmlFor="monedas">Monedas (total)</label>
              <input id="monedas" inputMode="decimal" value={monedas} placeholder="0,00" onChange={(e) => setMonedas(e.target.value)} />
              <span className="num">{cifra(leerMonto(monedas) ?? 0)}</span>
            </div>
            <div className="teso-billetes-total"><span>Contado</span><strong>{dinero(contado, previo.moneda)}</strong></div>
          </div>
        </section>
      </div>

      <div className="teso-arqueo-lado">
        <section className="tarjeta" aria-labelledby="arq-resultado">
          <h2 id="arq-resultado">3 · Resultado</h2>
          <dl className="teso-cuadre">
            <div><dt>Saldo al abrir</dt><dd>{dinero(previo.anterior, previo.moneda)}</dd></div>
            <div><dt>Entró este día (confirmado)</dt><dd className="teso-verde">+ {cifra(previo.entra)}</dd></div>
            <div><dt>Salió este día (confirmado)</dt><dd className="teso-rojo">− {cifra(previo.sale)}</dd></div>
            <div className="teso-cuadre-total"><dt>Debería haber (libro)</dt><dd>{dinero(previo.esperado, previo.moneda)}</dd></div>
            <div><dt>Contado</dt><dd>{tocado ? dinero(contado, previo.moneda) : '—'}</dd></div>
          </dl>
          {tocado && (
            <p className={`teso-resultado ${res.texto === 'Cuadra' ? 'cuadra' : 'diferencia'}`} role="status">
              <span>{res.texto}</span>
              <strong>{res.texto === 'Cuadra' ? '0,00' : `${res.diferencia < 0 ? '− ' : '+ '}${dinero(Math.abs(res.diferencia), previo.moneda)}`}</strong>
            </p>
          )}
          {previo.pendientes > 0 && (
            <p className="ayuda">Hay {previo.pendientes} movimiento{previo.pendientes === 1 ? '' : 's'} de esta caja por revisar o aprobar
              ({previo.pendientes_monto < 0 ? '− ' : '+ '}{cifra(Math.abs(previo.pendientes_monto))}): no se cuenta{previo.pendientes === 1 ? '' : 'n'} en «debería haber» hasta confirmarlo{previo.pendientes === 1 ? '' : 's'}.</p>
          )}
        </section>

        <section className="tarjeta" aria-labelledby="arq-explicar">
          <h2 id="arq-explicar">4 · {hayDiferencia ? 'Explicar la diferencia' : 'Guardar'}</h2>
          <div className="teso-form teso-form-columna">
            {hayDiferencia && (
              <>
                <label>Qué pasó (al menos 10 letras)<textarea rows={3} value={explicacion} onChange={(e) => setExplicacion(e.target.value)} maxLength={500} /></label>
                <label>Quién lo resuelve
                  <select value={responsable} onChange={(e) => setResponsable(e.target.value)}>
                    <option value="">Elija…</option>
                    {personas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
                  </select>
                </label>
                <label>Hasta cuándo<input type="date" value={vence} min={fecha} onChange={(e) => setVence(e.target.value)} /></label>
              </>
            )}
            <label>Foto del conteo (opcional)<input className="teso-archivo" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></label>
            <button type="button" className="boton" onClick={guardar} disabled={enviando}>
              {enviando ? 'Guardando…' : hayDiferencia ? `Guardar arqueo con ${res.texto.toLowerCase()}` : 'Guardar arqueo'}
            </button>
            {estado && <p className={estado.tipo === 'error' ? 'mensaje-error' : estado.tipo === 'ok' ? 'mensaje-ok' : 'ayuda'} role={estado.tipo === 'error' ? 'alert' : 'status'}>{estado.texto}</p>}
            <p className="ayuda">El conteo no cambia el libro. Si la diferencia no se recupera, se pide un ajuste («Faltante de caja» o «Sobrante de caja») que aprueba otra persona.</p>
          </div>
        </section>
      </div>
    </div>
  );
}
