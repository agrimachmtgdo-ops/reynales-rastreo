import { hayLecturasFallidas } from '@/lib/supabase/server';
import Link from 'next/link';
import {
  TONO, avanceCapacidad, dec, desvioFactor, factorVelocidad, horasTexto, kg, minutosTexto,
  METAS, pctTexto, tonoCalidad, tonoDisponibilidad, tonoSilo, ultimoFactorReal, type Aviso, type FilaDia, type Metas, type ResumenLinea, type Tono,
} from '@/lib/resumenProduccion';
import {
  bs, cuadro as cuadroManoObra, decimal as decimalMo, lecturaSemana, tonoHhT, totales as totalesManoObra, type TurnoManoObra,
} from '@/lib/manoObra';

/** Piezas del Tablero de producción (sin base de datos, para poder verlas con datos de ejemplo). */
const DIAS = ['Dom', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb'];
const diaCorto = (f: string) => `${DIAS[new Date(`${f}T12:00:00Z`).getUTCDay()]} ${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}`;

/** Valor con semáforo: ícono + palabra + valor (el color nunca va solo). */
function ValorTono({ tono, valor, palabra }: { tono: Tono; valor: string; palabra?: string }) {
  const t = TONO[tono];
  return <strong className={`tb-tono-${tono}`}>{t.icono ? `${[t.icono, palabra ?? t.palabra].filter(Boolean).join(' ')} ` : ''}{valor}</strong>;
}

function Apoyo({ titulo, children, nota }: { titulo: string; children: React.ReactNode; nota: string }) {
  return (
    <div className="tb-apoyo">
      <small>{titulo}</small>
      {children}
      <span>{nota}</span>
    </div>
  );
}

/** Turnos históricos sin horas de máquina: fuera de las horas, la disponibilidad y el OEE. */
const sinHoras = (r: ResumenLinea) => (r.turnos_sin_horas ? ` · ${r.turnos_sin_horas} turno${r.turnos_sin_horas === 1 ? '' : 's'} sin horas históricas: no entra${r.turnos_sin_horas === 1 ? '' : 'n'} en horas ni eficiencia` : '');
const turnosTexto = (r: ResumenLinea) => `${r.turnos} ${r.turnos === 1 ? 'turno' : 'turnos'} · ${r.aprobados} ${r.aprobados === 1 ? 'aprobado' : 'aprobados'}`;

function productosTexto(r: ResumenLinea): string {
  const suma = new Map<string, number>();
  for (const p of r.productos ?? []) suma.set(p.producto, (suma.get(p.producto) ?? 0) + Number(p.kg));
  return [...suma.entries()].sort((a, b) => b[1] - a[1]).map(([n, k]) => `${n.replace(/^Soya en grano /, '')} ${kg(k)}`).join(' · ');
}

export function TarjetaPesada({ r, m = METAS }: { r: ResumenLinea; m?: Metas }) {
  const av = avanceCapacidad(r, m);
  const factor = factorVelocidad(r);
  const kgH = r.horas.marcha_h > 0 ? r.produccion_kg / r.horas.marcha_h : null;
  const disp = r.horas.disponibilidad_pct ?? r.oee?.disponibilidad_pct ?? null;
  const calidad = r.oee?.calidad_pct ?? null;
  const salida = r.envasado_kg + r.descarte_kg + r.his_ext_kg + r.reproceso_kg;
  const descartePct = salida > 0 ? (r.descarte_kg / salida) * 100 : null;
  const hisPct = r.soya_kg > 0 ? (r.his_ext_kg / r.soya_kg) * 100 : null;
  return (
    <article className="tb-tarjeta">
      <header className="tb-tarjeta-cab">
        <i className="tb-marca verde" aria-hidden />
        <h2>{r.linea}</h2>
        <span>{turnosTexto(r)} · pesada</span>
      </header>
      <div className="tb-principal">
        <small>Envasado frente a la capacidad del horario</small>
        <div className="tb-principal-fila">
          <strong>{kg(r.produccion_kg)}</strong>
          {av.posibleKg !== null && <span>de {kg(av.posibleKg)} posibles en {horasTexto(r.horas.horario_h)} de turno</span>}
          {av.pct !== null && <ValorTono tono={av.tono} palabra={av.revisar ? 'Revisar capacidad' : undefined} valor={pctTexto(av.pct)} />}
        </div>
        {av.pct !== null && <div className="tb-barra"><div className="verde" style={{ width: `${Math.min(100, av.pct)}%` }} /></div>}
        <span className="tb-nota">{productosTexto(r) || 'Sin envasado en el período'}{r.provisionales > 0 ? ` · ${r.provisionales} turnos provisionales` : ''}{sinHoras(r)}</span>
      </div>
      <div className="tb-apoyos">
        <Apoyo titulo="Disponibilidad" nota={`${horasTexto(r.horas.marcha_h)} de ${horasTexto(r.horas.horario_h)} · paradas ${minutosTexto(r.horas.parada_min)}`}>
          <ValorTono tono={tonoDisponibilidad(disp, m)} valor={pctTexto(disp)} />
        </Apoyo>
        <Apoyo titulo="Velocidad (factor)" nota={kgH !== null ? `${Math.round(kgH).toLocaleString('es-BO')} kg/h de ${Number(r.capacidad_kg_h ?? 0).toLocaleString('es-BO')} · meta en calibración` : 'Sin horas de marcha'}>
          <ValorTono tono={factor !== null && factor > 1.05 ? 'atencion' : 'neutro'} valor={dec(factor)} />
        </Apoyo>
        <Apoyo titulo="Calidad" nota={descartePct !== null ? `Descarte ${pctTexto(Math.round(descartePct * 10) / 10)} de la salida` : 'Sin salida registrada'}>
          <ValorTono tono={tonoCalidad(calidad, m)} valor={pctTexto(calidad)} />
        </Apoyo>
        <Apoyo titulo="Rendimiento de soya" nota={r.dias_con_rendimiento > 0 ? `HIS-EXT ${pctTexto(hisPct === null ? null : Math.round(hisPct * 10) / 10)} · ${r.dias_con_rendimiento} días con cierre` : 'Sin cierre del día en el período'}>
          <ValorTono tono="neutro" valor={pctTexto(r.rendimiento_pct)} />
        </Apoyo>
      </div>
      <footer className="tb-pie">
        <span>Desempeño (OEE) {pctTexto(r.oee?.oee)} = {pctTexto(r.oee?.disponibilidad_pct)} × {pctTexto(r.oee?.desempeno_pct)} × {pctTexto(r.oee?.calidad_pct)}</span>
        <Link href={`/produccion/parte?fecha=${r.hasta}`}>Ver parte diario ›</Link>
      </footer>
    </article>
  );
}

export function TarjetaHarina({ r, hoy, m = METAS }: { r: ResumenLinea; hoy: boolean; m?: Metas }) {
  const h = r.harina!;
  const real = ultimoFactorReal(h.cortes);
  const desvio = desvioFactor(h.factor_en_uso, real?.factor, m);
  const unidades = r.envasado_unidades + h.envasado_silo_unidades;
  const silosConKg = (h.silos ?? []).filter((s) => Number(s.kg) > 0);
  const existencia = silosConKg.reduce((s, x) => s + Number(x.kg), 0);
  const peorSilo = silosConKg.map((s) => tonoSilo(s, m)).sort((a, b) => ['bajo', 'atencion', 'bien', 'neutro'].indexOf(a) - ['bajo', 'atencion', 'bien', 'neutro'].indexOf(b))[0] ?? 'neutro';
  const sobreCapacidad = (h.silos ?? []).length > 0 && (h.silos ?? []).every((s) => Number(s.capacidad_kg) > 0 && Number(s.kg) >= Number(s.capacidad_kg));
  const antiguo = silosConKg.reduce((m, s) => Math.max(m, Number(s.dias ?? 0)), 0);
  const avance = r.llenado_kg > 0 ? Math.min(100, (h.envasado_real_kg / r.llenado_kg) * 100) : 0;
  const equipos = r.horas.equipos ?? [];
  const conHorometro = equipos.some((e) => e.horometro_turnos > 0);
  return (
    <article className="tb-tarjeta">
      <header className="tb-tarjeta-cab">
        <i className="tb-marca oro" aria-hidden />
        <h2>{r.linea}</h2>
        <span>{turnosTexto(r)} · estimada (factor)</span>
      </header>
      {hoy ? (
        <div className="tb-principal">
          <small>Envasado real</small>
          <div className="tb-principal-fila"><strong>{kg(h.envasado_real_kg)}</strong></div>
          <span className="tb-nota">La harina se lee por semana o mes: lo que va a silos es estimado hasta el corte quincenal.</span>
        </div>
      ) : (
        <div className="tb-principal">
          <small>Envasado real frente a lo estimado a silos</small>
          <div className="tb-principal-fila">
            <strong>{kg(h.envasado_real_kg)}</strong>
            <span>envasados · Est. {kg(r.llenado_kg)} a silos (factor {dec(h.factor_en_uso)})</span>
            <strong className="tb-tono-neutro">Estimado</strong>
          </div>
          <div className="tb-barra"><div className="oro" style={{ width: `${avance}%` }} /></div>
          <span className="tb-nota">{h.envasado_silo_kg > 0 ? `Real = turnos ${kg(r.envasado_kg)} + desde silo ${kg(h.envasado_silo_kg)}` : 'Real = envasado en turnos'}{r.aditivos_kg > 0 ? ` · aditivos pesados ${kg(r.aditivos_kg)}` : ''}</span>
        </div>
      )}
      <div className="tb-apoyos">
        <Apoyo titulo="Disponibilidad" nota={equipos.length ? `${equipos.map((e) => `${e.nombre.replace(/\s*-\s*/, '-')} ${horasTexto(e.marcha_h)}`).join(' · ')}${conHorometro ? '' : ' · por horario del turno'}` : 'Sin equipos cargados'}>
          <ValorTono tono={conHorometro ? tonoDisponibilidad(r.horas.disponibilidad_pct, m) : 'neutro'} valor={conHorometro ? pctTexto(r.horas.disponibilidad_pct) : 'Sin horómetro'} />
        </Apoyo>
        <Apoyo titulo="Factor en uso" nota={real ? `Último real ≈ ${dec(real.factor)} (corte al ${real.hasta.slice(8, 10)}/${real.hasta.slice(5, 7)}/${real.hasta.slice(0, 4)}) · desvío ${pctTexto(desvio.pct)}` : 'Sin corte quincenal todavía'}>
          <ValorTono tono={desvio.tono === 'bajo' ? 'bajo' : desvio.tono} valor={dec(h.factor_en_uso)} />
        </Apoyo>
        <Apoyo titulo="Envasado real" nota={`${kg(h.envasado_real_kg)}${h.envasado_silo_kg > 0 ? ` · ${kg(h.envasado_silo_kg)} desde silo` : ''}`}>
          <strong>{unidades.toLocaleString('es-BO')} bolsas</strong>
        </Apoyo>
        <Apoyo titulo="Existencia en silos" nota={silosConKg.length ? `${silosConKg.map((s) => s.codigo).join(', ')}${sobreCapacidad ? ' · todos llenos' : ''} · lote más antiguo ${antiguo} ${antiguo === 1 ? 'día' : 'días'}` : 'Silos vacíos'}>
          <ValorTono tono={peorSilo === 'bien' ? 'neutro' : peorSilo} palabra="" valor={`Est. ${kg(existencia)}`} />
        </Apoyo>
      </div>
      <footer className="tb-pie">
        <span>Est. = calculado con el factor; se corrige en el corte quincenal.</span>
        <Link href="/produccion/silos">Ver silos ›</Link>
      </footer>
    </article>
  );
}

export function PorAtender({ avisos }: { avisos: Aviso[] }) {
  return (
    <div className={`tb-atender${avisos.length ? ' hay' : ''}`} role="region" aria-label="Por atender">
      <small>Por atender</small>
      {avisos.length === 0 ? <span className="tb-chip neutro">{hayLecturasFallidas() ? 'No se pudo comprobar' : 'Todo al día'}</span> : avisos.map((a, i) => (
        <Link key={i} className={`tb-chip ${a.tono}`} href={a.href}>{TONO[a.tono].icono} {a.texto} ›</Link>
      ))}
    </div>
  );
}

export function PorDia({ dias, hayPesada, hayHarina }: { dias: FilaDia[]; hayPesada: boolean; hayHarina: boolean }) {
  if (dias.length === 0) return null;
  return (
    <div className="tarjeta tb-dias">
      <div className="tb-dias-cab">
        <h2>Por día</h2>
        <span>Gris = provisional (turnos sin aprobar){hayHarina ? ' · Est. = harina estimada' : ''}</span>
      </div>
      <div className="tb-dia tb-dia-titulos">
        <span>Día</span>
        {hayPesada && <><span className="num">Soya envasado</span><span className="num">Disp.</span><span className="num">Rendimiento</span></>}
        {hayHarina && <><span className="num">Harina a silos</span><span className="num">Harina envasado</span></>}
        <span className="num">Paradas</span>
      </div>
      {dias.map((d) => (
        <Link key={d.fecha} href={`/produccion/parte?fecha=${d.fecha}`} className={`tb-dia${d.provisional ? ' provisional' : ''}`}>
          <span>{diaCorto(d.fecha)}</span>
          {hayPesada && <>
            <span className="num fuerte">{d.soyaKg === null ? '—' : kg(d.soyaKg)}</span>
            <span className={`num tb-tono-${d.provisional ? 'neutro' : tonoDisponibilidad(d.disponibilidad)}`}>{d.disponibilidad === null ? '—' : `${TONO[tonoDisponibilidad(d.disponibilidad)].icono} ${pctTexto(d.disponibilidad)}`}</span>
            <span className="num">{d.soyaKg === null ? '—' : d.sinCierre ? 'sin cierre' : pctTexto(d.rendimiento)}</span>
          </>}
          {hayHarina && <>
            <span className="num">{d.harinaEstKg === null ? '—' : `Est. ${kg(d.harinaEstKg)}`}</span>
            <span className="num">{d.harinaEnvKg === null ? '—' : kg(d.harinaEnvKg)}</span>
          </>}
          <span className={`num${d.paradaMin >= 60 ? ' tb-tono-atencion' : ''}`}>{minutosTexto(d.paradaMin)}</span>
        </Link>
      ))}
      <p className="tb-pie">Clic en un día abre el Parte diario de ese día.</p>
    </div>
  );
}

/**
 * J4 · tarjeta de mano de obra por línea, últimos 7 días (diseño Subframe «Jefe de turno J4 - Tablero (tarjetas de mano
 * de obra)», aprobado 19-dic-2026). HH/t con su meta y la semana anterior, HH por bolsa y Bs/t (administración y gerencia).
 */
export function TarjetaManoObra({ lineaId, linea, turnos, anteriores, veCosto, meta }: {
  lineaId: string; linea: string; turnos: TurnoManoObra[]; anteriores: TurnoManoObra[]; veCosto: boolean; meta: number | null;
}) {
  const tot = totalesManoObra(turnos, veCosto);
  const antes = totalesManoObra(anteriores, veCosto);
  const lectura = lecturaSemana(cuadroManoObra(turnos));
  const tono = tonoHhT(tot.hhT, meta);
  const enlace = `/produccion/reportes?pestana=manoobra&linea=${lineaId}`;
  return (
    <article className="tb-tarjeta">
      <header className="tb-tarjeta-cab">
        <i className="tb-marca oro" aria-hidden />
        <h2>{linea} · mano de obra</h2>
        <span>Últimos 7 días · {tot.contados} de {tot.turnos} turnos con equipo</span>
      </header>
      {tot.contados === 0 ? (
        <div className="tb-principal">
          <small>Horas-hombre por tonelada</small>
          <span className="tb-nota">Todavía sin turnos con equipo registrado: el indicador aparece cuando el jefe abre su turno con su equipo.</span>
        </div>
      ) : (
        <>
          <div className="tb-principal">
            <small>Horas-hombre por tonelada</small>
            <div className="tb-principal-fila">
              <ValorTono tono={tono} valor={`${decimalMo(tot.hhT)} HH/t`} />
              <span>{meta ? `meta ≤ ${decimalMo(meta)}` : 'sin meta (Producción › Metas)'}{antes.hhT !== null ? ` · semana anterior ${decimalMo(antes.hhT)}` : ''}</span>
            </div>
            <span className="tb-nota">{decimalMo(tot.hh, 1)} HH ÷ {decimalMo(tot.t, 1)} t</span>
          </div>
          <div className="tb-apoyos">
            <Apoyo titulo="HH por bolsa" nota={tot.minBolsa === null ? '—' : `${decimalMo(tot.minBolsa, 1)} min por bolsa de 50 kg`}>
              <ValorTono tono="neutro" valor={decimalMo(tot.hhBolsa, 3)} />
            </Apoyo>
            {veCosto && (
              <Apoyo titulo="Costo de mano de obra" nota={tot.costoCompleto ? `${bs(tot.costo)} en 7 días` : 'Falta el costo por hora de alguna categoría'}>
                <ValorTono tono="neutro" valor={tot.costoT === null ? '—' : `${bs(tot.costoT)}/t`} />
              </Apoyo>
            )}
          </div>
        </>
      )}
      <footer className="tb-pie">
        <span>{lectura.mejorEquipo ? `Mejor equipo: ${lectura.mejorEquipo.nombre} · ${decimalMo(lectura.mejorEquipo.hhT)} HH/t` : 'Mejor equipo: con 2 o más turnos por equipo'}</span>
        <Link href={enlace}>Ver cuadro ›</Link>
      </footer>
    </article>
  );
}
