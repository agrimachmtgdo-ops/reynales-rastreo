'use client';
import { useEffect, useMemo, useState } from 'react';
import { numeroHorometro } from '@/lib/turnos';
import { duracionTexto, energiaVivo, estimadoVivo, horaLaPaz, horometroImposible, instanteHora, maxHorasHorometro } from '@/lib/turnoPlanta';

export interface ExtrusoraCierre { id: string; nombre: string; apertura: number | null; capacidad_kg_h: number; potencia_kw: number | null }
export interface EquipoHoras { id: string; nombre: string; capacidad_kg_h: number; potencia_kw: number | null; horas: number | null }
export interface AvisoCierre { texto: string; tono: 'rojo' | 'oro' | 'verde' }

/** Datos del cierre (todo serializable: lo arma la página del servidor). */
export interface DatosCierre {
  /** Desde cuándo cuenta el turno (duracion_turno.desde) y la hora del servidor al armar la página. */
  desde: string; ahora: number; abiertoEn: string | null;
  /** Control «horometro_dentro_turno»: bloquea y con cuántos minutos de tolerancia. */
  bloquea: boolean; toleranciaMin: number;
  /** Línea estimada (harina): estimado a silo, materia prima y energía en vivo. */
  harina: boolean; extrusoras: ExtrusoraCierre[]; factor: number; factorCarga: number;
  /** Extrusión continua: los ingredientes ya se descontaron al registrarlos. */
  ingredientes?: boolean;
  siloLlenado: string | null; estimadoKg: number; materiaPrimaKg: number | null; materiaPrimaDe: string;
  /** Plan de datos reales (interruptor «Cierre con horas y aditivos anotados»): horas efectivas de cada extrusora
   *  anotadas a mano en lugar del horómetro, y los aditivos de la línea que aún no se pesaron en el turno. */
  manual: boolean; equiposHoras: EquipoHoras[]; faltanAditivos: string[];
  /** Si se pregunta la hora desde la que corrió la línea (harina). */
  pideMarcha: boolean;
  /** Resumen fijo (de los eventos). */
  resumen: { etiqueta: string; valor: string; detalle?: string; tono?: 'oro' | 'verde' }[];
  avisos: AvisoCierre[];
}

const h2 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const kgT = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const horasT = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 2 });
/** «11,5» → 11.5; vacío → null; mal escrito → NaN. */
const numeroHoras = (t: string): number | null => {
  const v = t.trim().replace(/\s*h$/i, '');
  if (!v) return null;
  return /^\d{1,2}([.,]\d{1,2})?$/.test(v) ? Number(v.replace(',', '.')) : NaN;
};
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

  // Horas efectivas anotadas a mano (plan de datos reales): tope = tiempo del turno + 30 min, como en la base.
  const [arranque, setArranque] = useState<Record<string, string>>({});
  const [parada, setParada] = useState<Record<string, string>>({});
  const [horas, setHoras] = useState<Record<string, string>>(() =>
    Object.fromEntries(datos.equiposHoras.map((e) => [e.id, e.horas != null ? horasT(e.horas) : ''])));
  const maxManual = Math.min(24, maxHorasHorometro(desdeIso, ahora, 30));
  const filasH = datos.equiposHoras.map((e) => {
    const v = numeroHoras(horas[e.id] ?? '');
    const mal = v != null && (Number.isNaN(v) || v > maxManual + 1e-9);
    return { e, horasH: v != null && !Number.isNaN(v) ? v : null, mal };
  });
  const faltanHoras = filasH.filter((f) => f.horasH == null);
  const malHoras = filasH.filter((f) => f.mal);
  const bloqueoManual = datos.manual && (faltanHoras.length > 0 || malHoras.length > 0 || datos.faltanAditivos.length > 0);
  const bloqueo = (datos.bloquea && excedidas.length > 0) || bloqueoManual;
  useEffect(() => { onBloqueo(bloqueo); }, [bloqueo, onBloqueo]);

  const todasLeidas = filas.length > 0 && filas.every((f) => f.marchaH != null);
  const todasAnotadas = datos.manual && filasH.length > 0 && faltanHoras.length === 0 && malHoras.length === 0;
  const marchas = todasAnotadas
    ? filasH.map((f) => ({ capacidad_kg_h: f.e.capacidad_kg_h, marcha_h: f.horasH!, potencia_kw: f.e.potencia_kw }))
    : todasLeidas ? filas.map((f) => ({ capacidad_kg_h: f.e.capacidad_kg_h, marcha_h: f.marchaH!, potencia_kw: f.e.potencia_kw })) : null;
  const estimado = marchas ? estimadoVivo(marchas, datos.factor) : datos.estimadoKg;
  const energia = marchas ? energiaVivo(marchas, datos.factorCarga) : null;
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
  if (datos.manual) {
    if (malHoras.length) {
      avisos.push({ tono: 'rojo', texto: `Revise las horas de ${malHoras.map((f) => f.e.nombre).join(' y de ')}: máximo ${h2(maxManual)} h (el turno lleva ${duracionTexto(minutosTurno)}).` });
    } else if (faltanHoras.length) {
      avisos.push({ tono: 'rojo', texto: `Faltan las horas efectivas de ${faltanHoras.map((f) => f.e.nombre).join(' y de ')}.` });
    } else if (filasH.length) {
      avisos.push({ tono: 'verde', texto: 'Horas efectivas anotadas.' });
    }
    if (datos.faltanAditivos.length) avisos.push({ tono: 'rojo', texto: `Falta el peso real de ${datos.faltanAditivos.join(', ')}.` });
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
        {datos.manual && filasH.length > 0 && (
          <section className="pt-seccion">
            <h2><span className="pt-num">1</span> Horas efectivas de cada extrusora</h2>
            <p className="pt-sub">Anote las horas que trabajó cada extrusora en el turno (lleva {duracionTexto(minutosTurno)} desde las {horaLaPaz(desdeIso)}). La producción se calcula con estas horas.</p>
            <div className="pt-tabla-horometro" role="table" aria-label="Horas efectivas de cada extrusora">
              <div role="row" className="pt-fila pt-fila-cabeza">
                <span role="columnheader">Extrusora</span><span role="columnheader">Arranque y parada</span><span role="columnheader">Horas efectivas</span>
                <span role="columnheader">Producción</span><span role="columnheader">Energía</span>
              </div>
              {filasH.map(({ e, horasH, mal }) => (
                <div role="row" key={e.id} className={`pt-fila${mal ? ' mal' : ''}`}>
                  <strong role="cell">{e.nombre}</strong>
                  <span role="cell" data-etiqueta="Arranque y parada" className="pt-arranque">
                    <input name={`arranque_${e.id}`} type="time" aria-label={`${e.nombre}: hora de arranque`} required={!!parada[e.id]} value={arranque[e.id] ?? ''} onChange={(ev) => setArranque({ ...arranque, [e.id]: ev.target.value })} />
                    <input name={`parada_${e.id}`} type="time" aria-label={`${e.nombre}: hora de parada`} required={!!arranque[e.id]} value={parada[e.id] ?? ''} onChange={(ev) => setParada({ ...parada, [e.id]: ev.target.value })} />
                  </span>
                  <span role="cell" data-etiqueta="Horas efectivas">
                    <input name={`horas_${e.id}`} inputMode="decimal" autoComplete="off" required placeholder="Ej. 11,5" aria-label={`${e.nombre}: horas efectivas`}
                      aria-invalid={mal || undefined} value={horas[e.id] ?? ''} onChange={(ev) => setHoras({ ...horas, [e.id]: ev.target.value })} />
                  </span>
                  <span role="cell" className={mal ? 'rojo' : undefined}>{horasH != null && !mal ? kgT(estimadoVivo([{ capacidad_kg_h: e.capacidad_kg_h, marcha_h: horasH }], datos.factor)) : '—'}<small> máx. {h2(maxManual)} h</small></span>
                  <span role="cell">{horasH != null && !mal ? `${energiaVivo([{ capacidad_kg_h: e.capacidad_kg_h, marcha_h: horasH, potencia_kw: e.potencia_kw }], datos.factorCarga).toLocaleString('es-BO')} kWh` : '—'}</span>
                </div>
              ))}
            </div>
            <p className="ayuda">Horas con coma decimal: 11,5. Si una extrusora no trabajó, anote 0. El arranque y la parada son opcionales: escríbalos solo si los conoce.</p>
            {datos.pideMarcha && (
              <details className="pt-marcha" open={marcha !== horaLaPaz(datos.desde) || undefined}>
                <summary>¿La línea arrancó a otra hora que las {horaLaPaz(datos.desde)}?</summary>
                <label>La línea corrió desde
                  <input name={marcha !== horaLaPaz(datos.desde) ? 'marcha_desde' : undefined} type="time" value={marcha} onChange={(e) => setMarcha(e.target.value)} />
                </label>
                <small>El máximo de horas cuenta desde esta hora.</small>
              </details>
            )}
          </section>
        )}
        {aditivos && <section className="pt-seccion"><h2><span className="pt-num">{filas.length || (datos.manual && filasH.length) ? 2 : 1}</span> {datos.ingredientes ? 'Ingredientes del turno' : 'Aditivos pesados'}</h2>{aditivos}</section>}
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
              <span>{todasAnotadas ? 'Con las horas efectivas anotadas' : todasLeidas ? 'Con las horas del horómetro' : datos.manual ? 'Por el tiempo del turno; se ajusta con las horas anotadas' : 'Por el tiempo del turno; se ajusta con el horómetro'}</span>
            </div>
          )}
          <dl className="pt-resumen-lista">
            {datos.harina && (
              <div><dt>{datos.ingredientes ? 'Mezcla del turno (estimada)' : 'Materia prima a descontar'}</dt><dd>{mp != null ? kgT(mp) : '—'}{datos.materiaPrimaDe ? <small>{datos.materiaPrimaDe}</small> : null}</dd></div>
            )}
            {datos.resumen.map((r) => (
              <div key={r.etiqueta}><dt>{r.etiqueta}</dt><dd className={r.tono}>{r.valor}{r.detalle ? <small>{r.detalle}</small> : null}</dd></div>
            ))}
            {datos.harina && energia != null && (
              <div><dt>Energía</dt><dd>{energia.toLocaleString('es-BO')} kWh<small>{todasAnotadas ? 'horas' : 'horómetro'} × kW × {datos.factorCarga.toLocaleString('es-BO')}</small></dd></div>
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
