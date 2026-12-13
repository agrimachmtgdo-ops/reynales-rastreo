import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import {
  dec, desvioFactor, factorVelocidad, kg, METAS, tonoSilo, ultimoFactorReal, type Metas, type MetasPorLinea, type ResumenLinea,
} from '@/lib/resumenProduccion';
import { diaSemana, fechaCorta, plural, type TurnoProduccion } from '@/lib/reportesProduccion';
import { silosLlenos, type SiloProducto } from '@/lib/estimado';
import { MOTIVOS_CONCILIACION, type Cuadre, type FilaConciliacion, type LoteEnSilos } from '@/lib/conciliacionProduccion';
import { guardarMotivoConciliacion } from './acciones';

const Vacio = ({ texto }: { texto: string }) => <p className="vacio-catalogo">{texto}</p>;
const estadoTurno = (e: string) => (e === 'abierto' ? ' (abierto)' : e === 'cerrado' ? ' (por aprobar)' : '');

/* ---------------- Silos y factor ---------------- */

export interface LineaSilos { r: ResumenLinea; silos: SiloProducto[]; lotes: LoteEnSilos[] }

function EstadoSilo({ s }: { s: SiloProducto }) {
  const cap = Number(s.capacidad_kg ?? 0);
  if (s.en_uso && !(cap > 0 && Number(s.saldo_kg) >= cap)) return <span className="tb-tono-bien">● llenando</span>;
  if (Number(s.saldo_kg) <= 0) return <span className="sf-gris">vacío</span>;
  if (cap > 0 && Number(s.saldo_kg) >= cap) return <span className="sf-gris">lleno{s.lotes[0] ? ` · ${s.lotes[0].codigo}` : ''}</span>;
  return <span className="sf-gris">con harina</span>;
}

function TarjetaExistencia({ l }: { l: LineaSilos }) {
  const orden = [...l.silos].sort((a, b) => a.codigo.localeCompare(b.codigo));
  const enUso = orden.find((s) => s.en_uso);
  const total = orden.reduce((s, x) => s + Number(x.saldo_kg), 0);
  const cap = orden.reduce((s, x) => s + Number(x.capacidad_kg ?? 0), 0);
  const llenos = silosLlenos(orden);
  const factor = Number(l.r.harina?.factor_en_uso ?? 0);
  const real = ultimoFactorReal(l.r.harina?.cortes);
  return (
    <div className="tarjeta sf-tarjeta">
      <div className="sf-cab"><h2>Existencia en silos de {l.r.linea.toLowerCase()}</h2><small>Est. = estimado con el factor en uso · sale primero el lote más antiguo</small></div>
      <div className="sf-cascada">
        <span><strong>Llenado automático:</strong> {orden.map((s) => s.codigo).join(' → ')}. Al llenarse uno, pasa solo al siguiente; el operador no elige.</span>
        <strong>{llenos ? 'Todos llenos' : enUso ? `Llenando: ${enUso.codigo}` : ''}</strong>
      </div>
      {orden.length === 0 ? <Vacio texto="La línea no tiene silos de producto (Catálogos → Planta → Silos)." /> : (
        <ul className="sf-silos">
          {orden.map((s) => {
            const c = Number(s.capacidad_kg ?? 0);
            const pct = c > 0 ? Math.min(100, (Number(s.saldo_kg) / c) * 100) : 0;
            return (
              <li key={s.id}>
                <strong>{s.codigo}</strong>
                <div className="tb-barra"><div className={c > 0 && Number(s.saldo_kg) > c ? 'rojo' : 'oro'} style={{ width: `${pct}%` }} /></div>
                <span className={Number(s.saldo_kg) > 0 ? 'sf-kg' : 'sf-kg sf-gris'}>{Number(s.saldo_kg) > 0 ? `Est. ${kg(s.saldo_kg).replace(' kg', '')}` : '0'}{c > 0 ? ` de ${kg(c).replace(' kg', '')}` : ''}</span>
                <small><EstadoSilo s={s} /></small>
              </li>
            );
          })}
        </ul>
      )}
      <p className="sf-nota">
        Total est. {kg(total).replace(' kg', '')}{cap > 0 ? ` de ${kg(cap)}` : ' kg'}.
        {factor > 0 && real && Math.abs(real.factor - factor) > 0.01 ? ` Con factor ${dec(factor)}; con ${dec(real.factor)} serían ≈ ${kg(total * real.factor / factor)}.` : factor > 0 ? ` Con factor ${dec(factor)}.` : ''}
        {llenos ? ' Los silos están llenos: envase desde silo.' : ` Si ${orden.length > 1 ? `los ${orden.length} están llenos` : 'se llena'}, aviso «Silos de harina llenos».`}
      </p>
    </div>
  );
}

function TarjetaFactor({ r, m }: { r: ResumenLinea; m: Metas }) {
  const h = r.harina!;
  const real = ultimoFactorReal(h.cortes);
  const pendiente = (h.cortes ?? []).find((c) => c.estado === 'por_aprobar');
  const desvio = desvioFactor(h.factor_en_uso, real?.factor, m);
  return (
    <div className="tarjeta sf-factor">
      <h2><i className="tb-marca oro" aria-hidden />Factor de {r.linea.toLowerCase()}</h2>
      <div className="sf-factor-cifras">
        <div><small>En uso</small><strong>{dec(h.factor_en_uso)}</strong></div>
        <div><small>Último real</small><strong className={real ? `tb-tono-${desvio.tono}` : 'sf-gris'}>{real ? dec(real.factor) : 'Sin medir'}</strong></div>
      </div>
      <p className="sf-nota">{real ? `Corte al ${fechaCorta(real.hasta)}${real.aprobado ? '' : ' (por aprobar)'} · desvío ${desvio.pct === null ? '—' : `${desvio.pct.toLocaleString('es-BO')} %`}.`
        : 'Aún no hay corte aprobado. El primero es el 15/12: real envasado y medido ÷ estimado.'}</p>
      <div className="sf-propuesta">
        <strong>● {pendiente?.factor_propuesto != null ? `Corte al ${fechaCorta(pendiente.hasta)}: propone ${dec(pendiente.factor_propuesto)}` : 'Propuesta al aprobar el corte'}</strong>
        <p>{pendiente?.factor_propuesto != null
          ? `Producción lo acepta (${dec(pendiente.factor_propuesto)}) o mantiene ${dec(pendiente.factor_actual)} con motivo. No cambia solo y no reescribe turnos pasados.`
          : 'El sistema propone el factor real. Producción lo acepta o lo deja, con motivo. No cambia solo y no reescribe turnos pasados.'}</p>
        {pendiente && <Link className="boton boton-chico" href="/produccion/balance/corte">Revisar y decidir ›</Link>}
      </div>
      <p className="sf-nota">Aviso en «Por atender» si el factor en uso se aparta del último real (más de {m.factorDesvio.atencion} % atención, más de {m.factorDesvio.bajo} % bajo).</p>
    </div>
  );
}

function TablaLotes({ lineas, turnos, porLinea }: { lineas: LineaSilos[]; turnos: TurnoProduccion[]; porLinea: MetasPorLinea }) {
  const filas = lineas.flatMap((l) => l.lotes.map((x) => ({ l, x })));
  const total = filas.reduce((s, f) => s + Number(f.x.saldo_kg), 0);
  const m = METAS;
  return (
    <div className="tarjeta rpp-tarjeta">
      <div className="tb-dias-cab"><h2>Lotes en silos (sale primero el más antiguo)</h2><span>Antigüedad: ámbar más de {m.siloDias.atencion} días · rojo más de {m.siloDias.bajo}</span></div>
      {filas.length === 0 ? <Vacio texto="Los silos de producto están vacíos." /> : (
        <div className="tabla-desplazable">
          <table className="rpp-tabla">
            <thead><tr><th>Silo</th><th>Lote</th><th>Turnos que lo llenaron</th><th className="num">Entró (est.)</th><th className="num">Salió</th><th className="num">Saldo (est.)</th><th className="num">Antigüedad</th><th>Estado</th></tr></thead>
            <tbody>
              {filas.map(({ l, x }) => {
                const mm = porLinea[l.r.linea_id] ?? METAS;
                const tono = tonoSilo({ kg: x.saldo_kg, dias: x.dias, capacidad_kg: null }, mm);
                const ts = turnos.filter((t) => t.linea_id === l.r.linea_id && t.fecha === x.fecha && Number(t.llenado_kg) > 0);
                return (
                  <tr key={`${l.r.linea_id}-${x.fecha}`}>
                    <td className="fuerte">{x.silos.map((s, i) => (i === 0 ? s : s.replace(/^.*?-/, ''))).join(' + ')}</td>
                    <td>Lote del {fechaCorta(x.fecha)}<small> · {x.lotes.join(', ')}</small></td>
                    <td className="sf-gris">{ts.length ? ts.map((t) => `${diaSemana(t.fecha)} ${fechaCorta(t.fecha)} ${t.turno ?? ''}${estadoTurno(t.estado)}`).join(' · ') : '—'}</td>
                    <td className="num">{kg(x.entro_kg)}</td>
                    <td className="num">{kg(x.salio_kg)}</td>
                    <td className="num fuerte">{kg(x.saldo_kg)}</td>
                    <td className={`num tb-tono-${tono}`}>{plural(x.dias, 'día', 'días')}</td>
                    <td>{x.cerrado ? <span className="sf-gris">Cerrado</span> : <span className="tb-tono-atencion">● Sin cerrar</span>}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
      <div className="sf-pie"><span>Un día de llenado puede repartirse en varios silos por el llenado automático. Se envasa primero el silo con harina más antigua. En el corte, el saldo medido reemplaza al estimado.</span><strong>Total est. {kg(total)}</strong></div>
    </div>
  );
}

function HistorialFactor({ harina, pesadas, porLinea, desde, hasta }: { harina: LineaSilos[]; pesadas: ResumenLinea[]; porLinea: MetasPorLinea; desde: string; hasta: string }) {
  type Fila = { k: string; linea: string; periodo: string; enUso: string; real: React.ReactNode; meta: string; decision: string };
  const filas: Fila[] = [];
  for (const r of pesadas) {
    const f = factorVelocidad(r);
    const m = porLinea[r.linea_id] ?? METAS;
    filas.push({
      k: r.linea_id, linea: r.linea, periodo: `${fechaCorta(desde)} – ${fechaCorta(hasta)}`, enUso: '—',
      real: f === null ? '—' : <span className={f > 1.05 ? 'tb-tono-atencion' : undefined}>{f > 1.05 ? '● ' : ''}{dec(f)}</span>,
      meta: m.velocidad === null ? 'Calibrando' : dec(m.velocidad),
      decision: f !== null && f > 1.05 ? `Pasa la capacidad (${kg(r.capacidad_kg_h).replace(' kg', ' kg/h')}): revise los kg/h de la línea en Metas` : 'Velocidad del OEE: real ÷ capacidad (no se edita)',
    });
  }
  for (const { r } of harina) {
    const cortes = r.harina?.cortes ?? [];
    if (cortes.length === 0) {
      filas.push({ k: `${r.linea_id}-0`, linea: r.linea, periodo: 'Quincena en curso', enUso: dec(r.harina?.factor_en_uso), real: <span className="sf-gris">Corte pendiente</span>, meta: '—', decision: 'Se registra quién aceptó, cuándo y el motivo' });
    }
    for (const c of cortes) {
      const cambio = c.factor_aprobado !== null && Number(c.factor_aprobado) !== Number(c.factor_actual);
      filas.push({
        k: `${r.linea_id}-${c.desde}`, linea: r.linea, periodo: `${fechaCorta(c.desde)} – ${fechaCorta(c.hasta)}`, enUso: dec(c.factor_actual),
        real: c.factor_propuesto === null ? '—' : dec(c.factor_propuesto), meta: '—',
        decision: c.estado !== 'aprobado' ? 'Por aprobar en el corte quincenal'
          : cambio ? `Aceptado: pasa a ${dec(c.factor_aprobado)}` : c.factor_propuesto !== null && Number(c.factor_propuesto) !== Number(c.factor_actual) ? `Mantenido en ${dec(c.factor_actual)} (con motivo)` : 'Sin cambio',
      });
    }
  }
  return (
    <div className="tarjeta rpp-tarjeta">
      <div className="tb-dias-cab"><h2>Historial del factor</h2><span>Pesada: factor = velocidad del OEE (no se edita) · Harina: propuesto en cada corte</span></div>
      <div className="tabla-desplazable">
        <table className="rpp-tabla">
          <thead><tr><th>Línea</th><th>Período</th><th className="num">En uso</th><th className="num">Real</th><th className="num">Meta</th><th>Decisión</th></tr></thead>
          <tbody>
            {filas.map((f) => (
              <tr key={f.k}><td>{f.linea}</td><td>{f.periodo}</td><td className="num fuerte">{f.enUso}</td><td className="num">{f.real}</td><td className="num sf-gris">{f.meta}</td><td className="sf-gris">{f.decision}</td></tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

export function PestanaSilos({ harina, pesadas, turnos, porLinea, desde, hasta }: {
  harina: LineaSilos[]; pesadas: ResumenLinea[]; turnos: TurnoProduccion[]; porLinea: MetasPorLinea; desde: string; hasta: string;
}) {
  if (harina.length === 0 && pesadas.length === 0) return <Vacio texto="No hay líneas con silos de producto ni turnos en este período." />;
  return (
    <>
      {harina.map((l) => (
        <div key={l.r.linea_id} className="sf-arriba">
          <TarjetaExistencia l={l} />
          {l.r.harina && <TarjetaFactor r={l.r} m={porLinea[l.r.linea_id] ?? METAS} />}
        </div>
      ))}
      {harina.length > 0 && <TablaLotes lineas={harina} turnos={turnos} porLinea={porLinea} />}
      <HistorialFactor harina={harina} pesadas={pesadas} porLinea={porLinea} desde={desde} hasta={hasta} />
    </>
  );
}

/* ---------------- Conciliación ---------------- */

const RESULTADO: Record<Cuadre['resultado'], { texto: string; tono: string }> = {
  cuadra: { texto: '✓ Cuadra', tono: 'bien' }, con_motivo: { texto: '✓ Con motivo', tono: 'bien' },
  falta_motivo: { texto: '● Falta motivo', tono: 'atencion' }, no_cuadra: { texto: '▼ No cuadra', tono: 'bajo' }, sin_datos: { texto: 'Sin datos', tono: 'neutro' },
};

function MotivoFila({ f, puede }: { f: FilaConciliacion; puede: boolean }) {
  if (f.estado === 'abierto') return <span className="sf-gris">Turno abierto: el saldo se compara en el corte</span>;
  if (f.estado === 'sin_diferencia') return <span className="sf-gris">{f.envasadoKg < f.estimadoKg ? 'El resto quedó en el silo' : 'Sin diferencia'}</span>;
  if (!puede) return f.motivo ? <span>{MOTIVOS_CONCILIACION[f.motivo.motivo]}{f.motivo.nota ? ` · ${f.motivo.nota}` : ''}</span> : <span className="tb-tono-atencion">● Falta motivo</span>;
  return (
    <FormularioAccion accion={guardarMotivoConciliacion.bind(null, f.turno.id)} boton="Guardar" claseBoton="boton secundario boton-chico" clase="cz-form">
      <select name="motivo" defaultValue={f.motivo?.motivo ?? ''} aria-label="Motivo">
        <option value="">Elija el motivo…</option>
        {Object.entries(MOTIVOS_CONCILIACION).map(([k, t]) => <option key={k} value={k}>{t}</option>)}
      </select>
      <input name="nota" defaultValue={f.motivo?.nota ?? ''} maxLength={300} placeholder="Nota (obligatoria con «Otro»)" aria-label="Nota" />
    </FormularioAccion>
  );
}

export function PestanaConciliacion({ cuadres, filas, puede }: { cuadres: Cuadre[]; filas: FilaConciliacion[]; puede: boolean }) {
  if (cuadres.length === 0 && filas.length === 0) return <Vacio texto="No hay turnos en este período." />;
  const bien = cuadres.filter((c) => c.resultado === 'cuadra' || c.resultado === 'con_motivo').length;
  const conDatos = cuadres.filter((c) => c.resultado !== 'sin_datos').length;
  const faltan = filas.filter((f) => f.estado === 'falta_motivo').length;
  const todoBien = bien === conDatos && faltan === 0;
  return (
    <>
      <div className={`cz-banner${todoBien ? ' bien' : ''}`}>
        <strong>{todoBien ? '✓' : '●'} {bien} de {conDatos} cuadres bien{faltan ? ` · ${plural(faltan, 'diferencia de harina sin motivo', 'diferencias de harina sin motivo')}` : ''}</strong>
        <span>{faltan ? 'Cada diferencia necesita un motivo antes del corte quincenal.' : 'Las cifras del Tablero, Reportes y el balance dicen lo mismo.'}</span>
      </div>

      <div className="tarjeta rpp-tarjeta">
        <div className="tb-dias-cab"><h2>Pruebas de cuadre</h2><span>Se revisan solas cada vez que se abre el reporte</span></div>
        <div className="tabla-desplazable">
          <table className="rpp-tabla">
            <thead><tr><th>Qué se compara</th><th>Cifras</th><th className="num">Diferencia</th><th className="num">Resultado</th></tr></thead>
            <tbody>
              {cuadres.map((c) => (
                <tr key={c.clave} className={c.resultado === 'falta_motivo' || c.resultado === 'no_cuadra' ? 'rpp-aviso' : undefined}>
                  <td className="cz-que">{c.que}</td>
                  <td className="sf-gris">{c.cifras}</td>
                  <td className={`num fuerte${c.resultado === 'falta_motivo' ? ' tb-tono-atencion' : ''}`}>{c.diferenciaKg === null ? '—' : kg(Math.abs(c.diferenciaKg))}</td>
                  <td className={`num cz-res tb-tono-${RESULTADO[c.resultado].tono}`}>{RESULTADO[c.resultado].texto}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>

      {filas.length > 0 && (
        <div className="tarjeta rpp-tarjeta">
          <div className="tb-dias-cab"><h2><i className="tb-marca oro" aria-hidden /> Harina: estimado, envasado y medido por turno</h2><span>Medido = conteo de silo o corte quincenal</span></div>
          <div className="tabla-desplazable">
            <table className="rpp-tabla">
              <thead><tr><th>Fecha</th><th>Turno</th><th className="num">Estimado</th><th className="num">Envasado</th><th className="num">Medido</th><th className="num">Diferencia</th><th>Motivo</th></tr></thead>
              <tbody>
                {filas.map((f) => (
                  <tr key={f.turno.id} className={f.estado === 'falta_motivo' ? 'rpp-aviso' : f.estado === 'abierto' ? 'provisional' : undefined}>
                    <td><Link href={`/produccion/turnos/${f.turno.id}`}>{diaSemana(f.turno.fecha)} {fechaCorta(f.turno.fecha)}</Link></td>
                    <td>{f.turno.turno ?? '—'}</td>
                    <td className="num">{f.estimadoKg > 0 ? `Est. ${Math.round(f.estimadoKg).toLocaleString('es-BO')}` : '0'}</td>
                    <td className="num fuerte">{Math.round(f.envasadoKg).toLocaleString('es-BO')}</td>
                    <td className="num sf-gris">{f.medido ?? '—'}</td>
                    <td className={`num fuerte${f.estado === 'falta_motivo' ? ' tb-tono-atencion' : ''}`}>{f.diferenciaKg ? `+${Math.round(f.diferenciaKg).toLocaleString('es-BO')}` : '—'}</td>
                    <td className="cz-motivo"><MotivoFila f={f} puede={puede} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="sf-pie"><span><strong>Motivos para elegir:</strong> {Object.values(MOTIVOS_CONCILIACION).join(' · ')}</span></div>
        </div>
      )}
    </>
  );
}
