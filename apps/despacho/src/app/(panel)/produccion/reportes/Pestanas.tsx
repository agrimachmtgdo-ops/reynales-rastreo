import Link from 'next/link';
import { horasTexto, kg, pctTexto, TONO, tonoDisponibilidad, minutosTexto, type ResumenLinea } from '@/lib/resumenProduccion';
import {
  balanceMasa, CATEGORIAS, kgHoraDudoso, plural, presentacionTexto, confiabilidad, diaSemana, envasadoPorDia, fechaCorta, kgPorHora, minutosPorTipo, paretoParadas,
  porEquipo, porProducto, rendimientoPorDia, TIPOS_PARADA, totalesTurnos, type ParadaProduccion, type TurnoProduccion,
} from '@/lib/reportesProduccion';

const ESTADO: Record<string, string> = { abierto: 'Abierto', cerrado: 'Por aprobar', aprobado: 'Aprobado' };
const FUENTE: Record<string, string> = { horometro: 'H', manual: 'M', mixta: 'H+T', horario: 'T', desconocido: 'Sin registro histórico' };
const VERDES = ['var(--c-dato, #00963f)', '#3fb36f', '#86d1a3', 'var(--c-oscuro, #0b6b35)', '#b5e3c6'];

function Disp({ pct, provisional }: { pct: number | null; provisional?: boolean }) {
  if (pct === null) return <>—</>;
  const t = provisional ? 'neutro' : tonoDisponibilidad(pct);
  return <span className={`tb-tono-${t}`}>{TONO[t].icono} {pctTexto(pct)}</span>;
}

function Indicador({ titulo, valor, nota, tono }: { titulo: string; valor: React.ReactNode; nota?: React.ReactNode; tono?: string }) {
  return (
    <div className="rpp-indicador">
      <small>{titulo}</small>
      <strong className={tono ? `tb-tono-${tono}` : undefined}>{valor}</strong>
      {nota && <span>{nota}</span>}
    </div>
  );
}

const Vacio = ({ texto }: { texto: string }) => <p className="vacio-catalogo">{texto}</p>;

/* ---------------- Producción ---------------- */

export function PestanaProduccion({ turnos }: { turnos: TurnoProduccion[] }) {
  if (turnos.length === 0) return <Vacio texto="No hay turnos en este período." />;
  const t = totalesTurnos(turnos);
  const productos = porProducto(turnos);
  const dias = envasadoPorDia(turnos);
  const maxDia = Math.max(1, ...dias.map((d) => d.kg));
  const hayHarina = turnos.some((x) => x.estimado);
  return (
    <>
      <div className="rpp-indicadores">
        <Indicador titulo="Envasado" valor={kg(t.envasadoKg)} nota={`${t.unidades.toLocaleString('es-BO')} sacos o big bags`} />
        <Indicador titulo="Turnos" valor={t.turnos} nota={plural(t.aprobados, 'aprobado', 'aprobados')} />
        <Indicador titulo="Horas de marcha" valor={horasTexto(t.marchaH)} nota={`de ${horasTexto(t.horarioH)} de turno`} />
        <Indicador titulo="kg por hora de marcha" valor={t.kgPorHora === null ? '—' : t.kgPorHora.toLocaleString('es-BO')} nota={t.dudosos ? `sin ${plural(t.dudosos, 'turno', 'turnos')} de menos de 1 h` : 'envasado ÷ marcha'} />
        <Indicador titulo="Disponibilidad" valor={<Disp pct={t.disponibilidadPct} />} nota={`${minutosTexto(t.paradaMin)} de paradas`} />
      </div>

      <div className="tarjeta rpp-tarjeta">
        <div className="tb-dias-cab"><h2>Producción por turno</h2><span>Marcha: H = horómetro · T = horario del turno</span></div>
        <div className="tabla-desplazable">
          <table className="rpp-tabla">
            <thead><tr>
              <th>Fecha</th><th>Turno</th><th>Línea</th><th>Producto</th><th className="num">Envasado</th>
              {hayHarina && <th className="num">Est. a silos</th>}
              <th className="num">Marcha</th><th className="num">kg/h</th><th className="num">Disp.</th><th className="num">Paradas</th><th>Estado</th>
            </tr></thead>
            <tbody>
              {turnos.map((x) => {
                const prov = x.estado !== 'aprobado';
                const k = kgPorHora(x);
                return (
                  <tr key={x.id} className={prov ? 'provisional' : undefined}>
                    <td><Link href={`/produccion/turnos/${x.id}`}>{diaSemana(x.fecha)} {fechaCorta(x.fecha)}</Link></td>
                    <td>{x.turno ?? '—'}</td>
                    <td>{x.linea}</td>
                    <td className="rpp-productos">{x.productos.length ? x.productos.map((p) => p.producto).join(' · ') : '—'}</td>
                    <td className="num fuerte">{kg(x.envasado_kg)}</td>
                    {hayHarina && <td className="num">{x.estimado && Number(x.llenado_kg) > 0 ? kg(x.llenado_kg) : '—'}</td>}
                    <td className="num">{x.marcha_h == null ? null : `${horasTexto(x.marcha_h)} `}<small>{FUENTE[x.fuente] ?? ''}</small></td>
                    <td className="num">{kgHoraDudoso(x)
                      ? <span className="tb-tono-atencion" title="Menos de 1 h de marcha: revise la hora de apertura del turno">● revisar</span>
                      : k === null ? '—' : k.toLocaleString('es-BO')}</td>
                    <td className="num"><Disp pct={x.disponibilidad_pct} provisional={prov} /></td>
                    <td className={`num${x.parada_min >= 60 ? ' tb-tono-atencion' : ''}`}>{minutosTexto(Number(x.parada_min))}</td>
                    <td><span className={`t4-control${x.estado === 'aprobado' ? ' verde' : x.estado === 'cerrado' ? ' oro' : ''}`}>{ESTADO[x.estado] ?? x.estado}</span></td>
                  </tr>
                );
              })}
            </tbody>
            <tfoot><tr>
              <td colSpan={4}>Total · {t.turnos} turnos</td>
              <td className="num">{kg(t.envasadoKg)}</td>
              {hayHarina && <td className="num">{kg(t.llenadoKg)}</td>}
              <td className="num">{horasTexto(t.marchaH)}</td>
              <td className="num">{t.kgPorHora === null ? '—' : t.kgPorHora.toLocaleString('es-BO')}</td>
              <td className="num"><Disp pct={t.disponibilidadPct} /></td>
              <td className="num">{minutosTexto(t.paradaMin)}</td>
              <td />
            </tr></tfoot>
          </table>
        </div>
      </div>

      <div className="rpp-dos">
        <div className="tarjeta rpp-tarjeta">
          <div className="tb-dias-cab"><h2>Por producto y presentación</h2></div>
          {productos.length === 0 ? <Vacio texto="Sin envasado en el período." /> : (
            <table className="rpp-tabla">
              <thead><tr><th>Producto</th><th>Presentación</th><th className="num">Unidades</th><th className="num">Kg</th><th className="num">%</th></tr></thead>
              <tbody>
                {productos.map((p) => (
                  <tr key={`${p.producto}|${p.presentacion}`}>
                    <td>{p.producto}</td><td>{presentacionTexto(p.presentacion)}</td>
                    <td className="num">{p.unidades.toLocaleString('es-BO')}</td><td className="num fuerte">{kg(p.kg)}</td><td className="num">{pctTexto(p.pct)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </div>
        <div className="tarjeta rpp-tarjeta">
          <div className="tb-dias-cab"><h2>Envasado por día</h2><span>Gris = provisional</span></div>
          <div className="rpp-barras">
            {dias.map((d) => (
              <div key={d.fecha} className={`rpp-barra-dia${d.provisional ? ' provisional' : ''}`}>
                <span>{diaSemana(d.fecha)} {fechaCorta(d.fecha)}</span>
                <div className="tb-barra"><div style={{ width: `${(d.kg / maxDia) * 100}%` }} /></div>
                <strong>{kg(d.kg)}</strong>
              </div>
            ))}
          </div>
        </div>
      </div>
    </>
  );
}

/* ---------------- Disponibilidad y paradas ---------------- */

export function PestanaParadas({ paradas, turnos }: { paradas: ParadaProduccion[]; turnos: TurnoProduccion[] }) {
  const t = totalesTurnos(turnos);
  const tipos = minutosPorTipo(paradas);
  const conf = confiabilidad(paradas, t.marchaH);
  const pareto = paretoParadas(paradas);
  const equipos = porEquipo(paradas, turnos);
  const sinEquipo = equipos.filter((e) => e.sinEquipo);
  return (
    <>
      <div className="rpp-indicadores">
        <Indicador titulo="Disponibilidad" valor={<Disp pct={t.disponibilidadPct} />} nota={`${horasTexto(t.marchaH)} de marcha de ${horasTexto(t.horarioH)}`} />
        <Indicador titulo="No planificadas" valor={minutosTexto(tipos.no_planificada.minutos)} nota={plural(tipos.no_planificada.veces, 'parada', 'paradas')} tono={tipos.no_planificada.minutos > 0 ? 'atencion' : undefined} />
        <Indicador titulo="Externas" valor={minutosTexto(tipos.externa.minutos)} nota={`${plural(tipos.externa.veces, 'parada', 'paradas')} · energía, materia prima`} />
        <Indicador titulo="Planificadas" valor={minutosTexto(tipos.planificada.minutos)} nota={`${plural(tipos.planificada.veces, 'parada', 'paradas')} · no restan disponibilidad`} />
        <Indicador titulo="MTBF · MTTR" valor={conf.fallas === 0 ? 'Sin fallas' : `${horasTexto(conf.mtbfH)} · ${minutosTexto(conf.mttrMin ?? 0)}`}
          nota={conf.fallas === 1 ? '1 falla mecánica o eléctrica' : `${conf.fallas} fallas mecánicas o eléctricas`} />
      </div>

      <div className="tarjeta rpp-tarjeta">
        <div className="tb-dias-cab"><h2>Paradas por motivo</h2><span>De más a menos tiempo · % acumulado</span></div>
        {pareto.length === 0 ? <Vacio texto="Sin paradas en el período." /> : (
          <table className="rpp-tabla">
            <thead><tr><th>Motivo</th><th>Categoría · tipo</th><th className="num">Tiempo</th><th className="num">Veces</th><th className="rpp-col-barra">% del tiempo</th><th className="num">Acumulado</th></tr></thead>
            <tbody>
              {pareto.map((p) => (
                <tr key={p.motivo}>
                  <td className="fuerte">{p.motivo}</td>
                  <td>{p.categoria ? CATEGORIAS[p.categoria] ?? p.categoria : 'Sin categoría'} · {TIPOS_PARADA[p.tipo]}</td>
                  <td className="num">{minutosTexto(p.minutos)}</td>
                  <td className="num">{p.veces}</td>
                  <td className="rpp-col-barra"><div className="tb-barra"><div className={p.tipo === 'externa' ? 'gris' : p.tipo === 'planificada' ? 'oro' : undefined} style={{ width: `${p.pct}%` }} /></div></td>
                  <td className="num">{pctTexto(p.acumuladoPct)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>

      <div className="tarjeta rpp-tarjeta">
        <div className="tb-dias-cab"><h2>Fallas por equipo</h2><span>MTBF = horas de marcha ÷ fallas · MTTR = minutos de falla ÷ fallas</span></div>
        {equipos.length === 0 ? <Vacio texto="Sin fallas mecánicas ni eléctricas en el período." /> : (
          <table className="rpp-tabla">
            <thead><tr><th>Equipo</th><th>Línea</th><th className="num">Marcha</th><th className="num">Fallas</th><th className="num">Tiempo</th><th className="num">MTBF</th><th className="num">MTTR</th></tr></thead>
            <tbody>
              {equipos.map((e) => (
                <tr key={e.clave} className={e.sinEquipo ? 'rpp-aviso' : undefined}>
                  <td className="fuerte">{e.equipo}</td><td>{e.linea}</td>
                  <td className="num">{horasTexto(e.marchaH)}</td><td className="num">{e.fallas}</td><td className="num">{minutosTexto(e.minutos)}</td>
                  <td className="num">{horasTexto(e.mtbfH)}</td><td className="num">{e.mttrMin === null ? '—' : minutosTexto(e.mttrMin)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        {sinEquipo.length > 0 && (
          <p className="tb-pie"><span>Hay fallas sin equipo: cargue los equipos de la línea en Catálogos → Planta → Equipos; desde entonces el equipo será obligatorio en fallas mecánicas o eléctricas.</span>
            <Link href="/catalogos/planta?pestana=equipos">Equipos</Link></p>
        )}
      </div>

      {paradas.length > 0 && (
        <div className="tarjeta rpp-tarjeta">
          <div className="tb-dias-cab"><h2>Detalle de paradas</h2><span>{plural(paradas.length, 'parada', 'paradas')}</span></div>
          <div className="tabla-desplazable">
            <table className="rpp-tabla">
              <thead><tr><th>Fecha</th><th>Turno</th><th>Línea</th><th>Motivo</th><th>Tipo</th><th>Equipo</th><th className="num">Minutos</th><th>Nota</th></tr></thead>
              <tbody>
                {paradas.map((p) => (
                  <tr key={p.id} className={p.estado_turno !== 'aprobado' ? 'provisional' : undefined}>
                    <td><Link href={`/produccion/turnos/${p.turno_id}`}>{diaSemana(p.fecha)} {fechaCorta(p.fecha)}</Link></td>
                    <td>{p.turno ?? '—'}</td><td>{p.linea}</td><td>{p.motivo}</td><td>{TIPOS_PARADA[p.tipo]}</td><td>{p.equipo ?? '—'}</td>
                    <td className="num">{p.abierta ? 'en curso' : Number(p.minutos).toLocaleString('es-BO')}</td><td className="rpp-productos">{p.nota ?? ''}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </>
  );
}

/* ---------------- Rendimiento y mermas ---------------- */

export function PestanaRendimiento({ resumen, turnos }: { resumen: ResumenLinea[]; turnos: TurnoProduccion[] }) {
  const pesadas = resumen.filter((r) => !r.estimado);
  const hayHarina = resumen.some((r) => r.estimado);
  if (pesadas.length === 0) {
    return <Vacio texto={hayHarina ? 'La harina no tiene rendimiento por turno: su producción es estimada hasta el corte quincenal (vea el Balance oficial).' : 'No hay turnos de líneas pesadas en este período.'} />;
  }
  const { calibres, filas } = rendimientoPorDia(pesadas, turnos);
  return (
    <>
      {pesadas.map((r) => {
        const b = balanceMasa(r);
        const resto = b.restoPct;
        const color = (i: number, tipo: string) => (tipo === 'producto' ? { background: VERDES[i % VERDES.length] } : undefined);
        return (
          <div key={r.linea_id} className="tarjeta rpp-tarjeta">
            <div className="tb-dias-cab">
              <h2>Balance de masa · {r.linea}</h2>
              <span>Entró {kg(b.entradaKg)} de materia prima · rendimiento {pctTexto(r.rendimiento_pct)}</span>
            </div>
            {b.entradaKg <= 0 ? <Vacio texto="Sin cierre del día con materia prima en el período." /> : (
              <div className="rpp-masa">
                <div className="rpp-masa-barra">
                  {b.tramos.map((x, i) => (x.kg <= 0 ? null : (
                    <div key={x.clave} className={`rpp-tramo ${x.tipo}`} style={{ width: `${Math.max(x.pct, 0)}%`, ...color(i, x.tipo) }} title={`${x.texto}: ${kg(x.kg)} (${pctTexto(x.pct)})`} />
                  )))}
                </div>
                <ul className="rpp-leyenda">
                  {b.tramos.map((x, i) => (
                    <li key={x.clave}><i className={`rpp-tramo ${x.tipo}`} style={color(i, x.tipo)} /> {x.texto} <strong>{kg(x.kg)}</strong> <span>{pctTexto(x.pct)}</span></li>
                  ))}
                </ul>
                <p className={`rpp-cuadre ${resto !== null && resto < 0 ? 'bajo' : ''}`}>
                  {resto !== null && resto < 0
                    ? `Salió ${pctTexto(-resto)} más de lo que entró: revise el cierre del día o lo envasado.`
                    : 'Cuadra: lo envasado, HIS-EXT y descarte no pasan la materia prima; el resto es agua y pérdida no pesada.'}
                </p>
              </div>
            )}
          </div>
        );
      })}

      <div className="tarjeta rpp-tarjeta">
        <div className="tb-dias-cab"><h2>Rendimiento por día y calibre</h2><span>kg de cada calibre ÷ soya del cierre del día</span></div>
        <div className="tabla-desplazable">
          <table className="rpp-tabla">
            <thead><tr>
              <th>Día</th>{pesadas.length > 1 && <th>Línea</th>}<th className="num">Soya</th>
              {calibres.map((c) => <th key={c} className="num">{c}</th>)}
              <th className="num">HIS-EXT</th><th className="num">Descarte</th><th className="num">Rendimiento</th>
            </tr></thead>
            <tbody>
              {filas.map((f) => (
                <tr key={`${f.fecha}|${f.linea}`} className={f.provisional ? 'provisional' : undefined}>
                  <td>{diaSemana(f.fecha)} {fechaCorta(f.fecha)}</td>{pesadas.length > 1 && <td>{f.linea}</td>}
                  <td className="num">{f.soyaKg === null ? (f.sinCierre ? 'sin cierre' : '—') : kg(f.soyaKg)}</td>
                  {calibres.map((c) => {
                    const v = f.calibres[c] ?? 0;
                    return <td key={c} className="num">{v ? <>{kg(v)}{f.soyaKg ? <small> {pctTexto(Math.round((v / f.soyaKg) * 1000) / 10)}</small> : null}</> : '—'}</td>;
                  })}
                  <td className="num">{f.hisExtKg ? kg(f.hisExtKg) : '—'}</td>
                  <td className="num">{f.descarteKg ? kg(f.descarteKg) : '—'}</td>
                  <td className="num fuerte">{f.sinCierre ? '—' : pctTexto(f.rendimientoPct)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        {hayHarina && <p className="tb-pie"><span>La harina no aparece aquí: su producción es estimada hasta el corte quincenal.</span><Link href="/produccion/balance">Balance oficial</Link></p>}
      </div>
    </>
  );
}
