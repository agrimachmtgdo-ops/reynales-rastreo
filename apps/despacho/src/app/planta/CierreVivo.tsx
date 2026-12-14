'use client';
import { useEffect, useMemo, useState } from 'react';
import { numeroHorometro } from '@/lib/turnos';
import { duracionTexto, energiaVivo, estimadoVivo, horaLaPaz, horometroImposible, instanteHora, maxHorasHorometro } from '@/lib/turnoPlanta';

export interface ExtrusoraCierre { id: string; nombre: string; apertura: number | null; capacidad_kg_h: number; potencia_kw: number | null }
export interface AvisoCierre { texto: string; tono: 'rojo' | 'oro' | 'verde' }

/** Datos del cierre (todo serializable: lo arma la página del servidor). */
export interface DatosCierre {
  /** Desde cuándo cuenta el turno (duracion_turno.desde) y la hora del servidor al armar la página. */
  desde: string; ahora: number; abiertoEn: string | null;
  /** Control «horometro_dentro_turno»: bloquea y con cuántos minutos de tolerancia. */
  bloquea: boolean; toleranciaMin: number;
  /** Línea estimada (harina): estimado a silo, materia prima y energía en vivo. */
  harina: boolean; extrusoras: ExtrusoraCierre[]; factor: number; factorCarga: number;
  siloLlenado: string | null; estimadoKg: number; materiaPrimaKg: number | null; materiaPrimaDe: string;
  /** Si se pregunta la hora desde la que corrió la línea (harina). */
  pideMarcha: boolean;
  /** Resumen fijo (de los eventos). */
  resumen: { etiqueta: string; valor: string; detalle?: string; tono?: 'oro' | 'verde' }[];
  avisos: AvisoCierre[];
}

const h2 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const kgT = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const lecturaT = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 });

/**
 * Cerrar el turno (diseño «Cerrar el turno», obs. 19 a 27): a la izquierda el horómetro (con el máximo que permite el
 * tiempo del turno), aditivos, producto en proceso y nota; a la derecha el resumen en vivo y lo que falta antes de cerrar.
 * Si un horómetro marca más horas que el turno abierto, el botón de cerrar queda apagado (la base también lo rechaza).
 */
export default function CierreVivo({ datos, onBloqueo, aditivos, enProceso, novedades, firma, extra }: {
  datos: DatosCierre; onBloqueo: (b: boolean) => void;
  aditivos?: React.ReactNode; enProceso?: React.ReactNode; novedades: React.ReactNode; firma: React.ReactNode; extra?: React.ReactNode;
}) {
  const [ahora, setAhora] = useState(datos.ahora);
  useEffect(() => {
    const t = window.setInterval(() => setAhora(Date.now()), 30_000);
    return () => window.clearInterval(t);
  }, []);
  const [cierre, setCierre] = useState<Record<string, string>>({});
  const [apertura, setApertura] = useState<Record<string, string>>({});
  const [marcha, setMarcha] = useState(horaLaPaz(datos.desde));

  // Desde: la marcha anotada (si se cambia) o la apertura real.
  const desdeMs = (datos.pideMarcha && marcha ? instanteHora(marcha, ahora) : null) ?? Date.parse(datos.desde);
  const desdeIso = new Date(desdeMs).toISOString();
  const minutosTurno = Math.max(0, Math.round((ahora - desdeMs) / 60_000));
  const maxH = maxHorasHorometro(desdeIso, ahora, datos.toleranciaMin);
  const maxSinTol = maxHorasHorometro(desdeIso, ahora, 0);

  const filas = useMemo(() => datos.extrusoras.map((e) => {
    const c = numeroHorometro(cierre[e.id] ?? '');
    const aEscrita = numeroHorometro(apertura[e.id] ?? '');
    const a = aEscrita != null && !Number.isNaN(aEscrita) ? aEscrita : e.apertura;
    const valida = c != null && !Number.isNaN(c);
    const marchaH = valida && a != null && c >= a ? Math.round((c - a) * 100) / 100 : null;
    const menor = valida && a != null && c < a;
    return { e, marchaH, menor, kwh: marchaH != null ? Math.round(marchaH * Number(e.potencia_kw ?? 0) * datos.factorCarga) : null };
  }), [datos.extrusoras, datos.factorCarga, cierre, apertura]);

  const excedidas = filas.filter((f) => horometroImposible(f.marchaH, maxH));
  const bloqueo = datos.bloquea && excedidas.length > 0;
  useEffect(() => { onBloqueo(bloqueo); }, [bloqueo, onBloqueo]);

  const todasLeidas = filas.length > 0 && filas.every((f) => f.marchaH != null);
  const estimado = todasLeidas
    ? estimadoVivo(filas.map((f) => ({ capacidad_kg_h: f.e.capacidad_kg_h, marcha_h: f.marchaH! })), datos.factor)
    : datos.estimadoKg;
  const energia = todasLeidas
    ? energiaVivo(filas.map((f) => ({ capacidad_kg_h: f.e.capacidad_kg_h, marcha_h: f.marchaH!, potencia_kw: f.e.potencia_kw })), datos.factorCarga)
    : null;
  const mp = datos.materiaPrimaKg != null && datos.estimadoKg > 0 ? datos.materiaPrimaKg * (estimado / datos.estimadoKg) : datos.materiaPrimaKg;

  // Un solo aviso agrupado (obs. 21): lo que bloquea en rojo, lo que conviene revisar en ámbar, lo que está bien en verde.
  const avisos: { texto: string; tono: 'rojo' | 'oro' | 'verde' }[] = [];
  if (filas.length) {
    if (excedidas.length) {
      avisos.push({ tono: datos.bloquea ? 'rojo' : 'oro', texto: `${excedidas.map((f) => `${f.e.nombre} marca ${h2(f.marchaH!)} h`).join(' y ')}: el turno lleva ${duracionTexto(minutosTurno)} desde las ${horaLaPaz(desdeIso)} (máximo ${h2(maxH)} h). Corrija la lectura${datos.pideMarcha ? ' o la hora desde la que corrió la línea' : ''}.` });
    } else if (filas.some((f) => f.menor)) {
      avisos.push({ tono: 'rojo', texto: 'Una lectura al cerrar es menor que la de apertura: revísela.' });
    } else if (!todasLeidas) {
      avisos.push({ tono: 'oro', texto: 'Falta la lectura del horómetro al cerrar.' });
    } else {
      avisos.push({ tono: 'verde', texto: 'Horómetros dentro del tiempo del turno.' });
    }
  }
  avisos.push(...datos.avisos);

  return (
    <div className="pt-cierre-cuerpo">
      <div className="pt-cierre-izq">
        {filas.length > 0 && (
          <section className="pt-seccion">
            <h2><span className="pt-num">1</span> Horómetro de cada extrusora</h2>
            <p className="pt-sub">Turno abierto {duracionTexto(minutosTurno)} (desde las {horaLaPaz(desdeIso)}). Máximo por extrusora: {h2(maxSinTol)} h{datos.toleranciaMin ? ` + ${datos.toleranciaMin} min de tolerancia` : ''}.</p>
            <div className="pt-tabla-horometro" role="table" aria-label="Horómetro de cada extrusora">
              <div role="row" className="pt-fila pt-fila-cabeza">
                <span role="columnheader">Extrusora</span><span role="columnheader">Al abrir</span><span role="columnheader">Al cerrar</span>
                <span role="columnheader">En marcha</span>{datos.harina && <span role="columnheader">Energía</span>}
              </div>
              {filas.map(({ e, marchaH, kwh, menor }) => {
                const mal = horometroImposible(marchaH, maxH) || menor;
                return (
                  <div role="row" key={e.id} className={`pt-fila${mal ? ' mal' : ''}`}>
                    <strong role="cell">{e.nombre}</strong>
                    <span role="cell" data-etiqueta="Al abrir">
                      <input name={`horometro_ab_${e.id}`} inputMode="decimal" autoComplete="off" required placeholder="Al abrir" aria-label={`${e.nombre}: horómetro al abrir`}
                        className={e.apertura != null && apertura[e.id] === undefined ? 'pt-previo' : undefined}
                        value={apertura[e.id] ?? (e.apertura != null ? lecturaT(e.apertura) : '')}
                        onChange={(ev) => setApertura({ ...apertura, [e.id]: ev.target.value })} />
                    </span>
                    <span role="cell" data-etiqueta="Al cerrar">
                      <input name={`horometro_${e.id}`} inputMode="decimal" autoComplete="off" required placeholder="Al cerrar" aria-label={`${e.nombre}: horómetro al cerrar`}
                        aria-invalid={mal || undefined} value={cierre[e.id] ?? ''} onChange={(ev) => setCierre({ ...cierre, [e.id]: ev.target.value })} />
                    </span>
                    <span role="cell" className={mal ? 'rojo' : marchaH != null ? 'verde' : undefined}>{marchaH != null ? `${h2(marchaH)} h` : '—'}<small> máx. {h2(maxH)}</small></span>
                    {datos.harina && <span role="cell">{kwh != null ? `${kwh.toLocaleString('es-BO')} kWh` : '—'}</span>}
                  </div>
                );
              })}
            </div>
            {excedidas.length > 0 && (
              <p role="alert" className={datos.bloquea ? 'pt-alerta rojo' : 'pt-alerta oro'}>
                <strong>Las horas de marcha superan el tiempo del turno.</strong> {datos.bloquea ? 'No se puede cerrar hasta corregir la lectura.' : 'Revise la lectura.'}
              </p>
            )}
            <p className="ayuda">«Al abrir» viene del cierre anterior; cámbielo solo si el horómetro se reinició o se cambió. Horas con coma decimal: 4.523,6.</p>
            {datos.pideMarcha && (
              <details className="pt-marcha" open={marcha !== horaLaPaz(datos.desde) || undefined}>
                <summary>¿La línea arrancó a otra hora que las {horaLaPaz(datos.desde)}?</summary>
                <label>La línea corrió desde
                  {/* Solo se envía si se cambió: sin cambio, el turno cuenta desde la apertura real. */}
                  <input name={marcha !== horaLaPaz(datos.desde) ? 'marcha_desde' : undefined} type="time" value={marcha} onChange={(e) => setMarcha(e.target.value)} />
                </label>
                <small>La producción estimada y el máximo del horómetro cuentan desde esta hora.</small>
              </details>
            )}
          </section>
        )}
        {aditivos && <section className="pt-seccion"><h2><span className="pt-num">{filas.length ? 2 : 1}</span> Aditivos pesados</h2>{aditivos}</section>}
        {enProceso && <section className="pt-seccion">{enProceso}</section>}
        {extra}
        <section className="pt-seccion"><h2>Nota para el turno siguiente</h2>{novedades}</section>
        <section className="pt-seccion"><h2>Firma del jefe que entrega</h2>{firma}</section>
      </div>

      <aside className="pt-cierre-der" aria-label="Resumen del turno">
        <section className="pt-seccion pt-resumen">
          <h2>Resumen</h2>
          {datos.harina && (
            <div className="pt-resumen-marca">
              <small>Harina estimada a silo{datos.siloLlenado ? ` · ${datos.siloLlenado}` : ''}</small>
              <strong>{kgT(estimado)}</strong>
              <span>{todasLeidas ? 'Con las horas del horómetro' : 'Por el tiempo del turno; se ajusta con el horómetro'}</span>
            </div>
          )}
          <dl className="pt-resumen-lista">
            {datos.harina && (
              <div><dt>Materia prima a descontar</dt><dd>{mp != null ? kgT(mp) : '—'}{datos.materiaPrimaDe ? <small>{datos.materiaPrimaDe}</small> : null}</dd></div>
            )}
            {datos.resumen.map((r) => (
              <div key={r.etiqueta}><dt>{r.etiqueta}</dt><dd className={r.tono}>{r.valor}{r.detalle ? <small>{r.detalle}</small> : null}</dd></div>
            ))}
            {datos.harina && energia != null && (
              <div><dt>Energía</dt><dd>{energia.toLocaleString('es-BO')} kWh<small>horómetro × kW × {datos.factorCarga.toLocaleString('es-BO')}</small></dd></div>
            )}
          </dl>
        </section>
        <section className="pt-seccion pt-antes">
          <h2>Antes de cerrar</h2>
          <ul>
            {avisos.map((a) => <li key={a.texto} className={a.tono}>{a.texto}</li>)}
          </ul>
        </section>
      </aside>
    </div>
  );
}
