import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cambio } from '@/lib/erp';
import { fechaHoraBo } from '@/lib/fechas';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { aparte, CLASES, comparar, porRubro, resumen, RUBROS, supuestos, tramos, type Clave, type Moneda, type Previsto, type Prevision } from '@/lib/prevision';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Menu } from '../Controles';
import CampoFecha from '../CampoFecha';
import Confirmar from '../Confirmar';
import BotonEnviar from '../Envio';
import { cerrarCompromiso, fijarEscenario, fijarFechaProbable, fijarMinimo, guardarVersion, registrarCompromiso } from '../acciones';

export const dynamic = 'force-dynamic';

type Version = { id: string; numero: number; unidad: string | null; desde: string; hasta: string; nota: string | null; guardado_por: string | null; guardado_en: string };
type VersionVista = {
  numero: number; nota: string | null; desde: string; hasta: string; guardado_en: string; hoy: string; datos: Prevision;
  realizado: { fecha: string; moneda: Moneda; entrada: number; salida: number }[];
};

const TITULO = 'Previsión de efectivo';
const UUID = /^[0-9a-f-]{36}$/i;
const MONEDAS: [Moneda, string][] = [['BOB', 'Bolivianos'], ['USD', 'Dólares']];
const PERIODOS: [string, string][] = [['7', '7 días'], ['30', '30 días'], ['91', '13 semanas']];
const ESCENARIOS: [Clave, string][] = [['conservador', 'Conservador'], ['base', 'Base'], ['optimista', 'Optimista']];
const ESTIMA = { ninguna: 'Sin estimaciones', salidas: 'Solo salidas estimadas', todas: 'Con todas las estimaciones' } as const;
const veces = (n: number | null) => (n === null ? '—' : `${n.toFixed(2).replace('.', ',')} veces`);
const conSigno = (n: number, m: Moneda) => (n > 0 ? `+${monto(n, m)}` : monto(n, m));
const RASTRO: Record<string, string> = { factura: 'factura', cobro: 'cobro', compra: 'compra', pago: 'pago', soya: 'soya', flete: 'flete', estiba: 'estiba', apertura: 'apertura' };

/** Tesorería › Previsión de efectivo (F7): con cuánto se queda cada día o semana según lo que ya está comprometido. */
export default async function PaginaPrevision({ searchParams }: {
  searchParams: Promise<{ ok?: string; error?: string; dias?: string; unidad?: string; ver?: string; version?: string }>;
}) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('fin_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo={TITULO} /></>;
  const yo = yoCrudo as { ve: boolean; registra: boolean; restringido: boolean };
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;

  const dias = q.dias === '7' || q.dias === '30' ? q.dias : '91';
  const unidad = q.unidad && UUID.test(q.unidad) ? q.unidad : null;
  const ver: Clave = q.ver === 'conservador' || q.ver === 'optimista' ? q.ver : 'base';
  const version = q.version && UUID.test(q.version) ? q.version : null;
  const [prevR, unidadesR, versionesR, versionR] = await Promise.all([
    supabase.rpc('tes_prevision', { p_unidad: unidad, p_dias: Number(dias) }), supabase.rpc('fin_unidades'), supabase.rpc('tes_versiones_lista'),
    version ? supabase.rpc('tes_version_ver', { p_id: version }) : Promise.resolve({ data: null, error: null }),
  ]);
  const falla = prevR.error ?? unidadesR.error ?? versionesR.error ?? versionR.error;
  if (falla) return <><AvisoLectura /><FaltaMigracion error={falla} titulo={TITULO} /></>;
  const p = prevR.data as Prevision;
  const unidades = (unidadesR.data ?? []) as { id: string; nombre: string }[];
  const versiones = (versionesR.data ?? []) as Version[];
  const guardada = versionR.data as VersionVista | null;
  const enlace = (c: { dias?: string; ver?: string; version?: string }) => {
    const s = new URLSearchParams({ dias: c.dias ?? dias });
    if (unidad) s.set('unidad', unidad);
    const v = c.ver ?? ver;
    if (v !== 'base') s.set('ver', v);
    if (c.version) s.set('version', c.version);
    return `/erp/prevision?${s}`;
  };
  const aqui = enlace({});
  const activas = MONEDAS.filter(([m]) => Number(p.inicial[m]) !== 0 || p.flujo.some((f) => f.moneda === m) || p.fuera.some((f) => f.moneda === m) || p.minimos[m] != null);
  const visibles = activas.length ? activas : MONEDAS.slice(0, 1);

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda={`Desde hoy ${fechaCorta(p.hoy)} hasta el ${fechaCorta(p.hasta)}.`}>
        <nav className="segmento-estado" aria-label="Período">
          {PERIODOS.map(([v, t]) => <Link key={v} href={enlace({ dias: v })} aria-current={v === dias ? 'page' : undefined}>{t}</Link>)}
        </nav>
        {unidades.length > 1 ? (
          <form className="erp-filtros" action="/erp/prevision">
            <input type="hidden" name="dias" value={dias} />{ver !== 'base' ? <input type="hidden" name="ver" value={ver} /> : null}
            <select name="unidad" aria-label="Planta" defaultValue={unidad ?? ''}><option value="">Todas las plantas</option>{unidades.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select>
            <button className="boton secundario">Ver</button>
          </form>
        ) : null}
      </Encabezado>
      <ComoFunciona>
        <p>Parte de lo que hay hoy en cajas y bancos, sin la caja chica. Suma lo que vence por cobrar y resta lo que vence por pagar, los pagos en trámite, las cuotas de préstamos y los compromisos anotados. Un pago en trámite reemplaza a la parte de la deuda que cancela.</p>
        <p>Lo vencido y lo que no tiene fecha se muestra aparte con su importe y su efecto, y no se suma en el escenario base hasta que alguien anote una fecha probable. Esa fecha no cambia el vencimiento pactado.</p>
        <p>El escenario base usa solo lo pactado. El conservador paga hoy lo vencido y cuenta las salidas estimadas. El optimista suma además las entradas estimadas. El Gerente General puede ajustar en los dos últimos qué parte de los cobros llega y con cuánto atraso.</p>
        <p>Bolivianos y dólares se calculan por separado. Ningún saldo mínimo viene fijado.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      {p.sin_apertura > 0 ? <p className="mensaje-aviso" role="status">{p.sin_apertura === 1 ? 'Una cuenta no tiene' : `${p.sin_apertura} cuentas no tienen`} su saldo inicial aprobado: la previsión parte de un saldo incompleto. <Link href="/erp/cuadre">Ver cuentas</Link></p> : null}

      <nav className="segmento-estado" aria-label="Escenario">
        {ESCENARIOS.map(([k, t]) => <Link key={k} href={enlace({ ver: k })} aria-current={k === ver ? 'page' : undefined}>{t}</Link>)}
      </nav>
      <Supuesto p={p} clave={ver} volver={aqui} />
      <Equivalente p={p} ver={ver} />

      {visibles.map(([m, nombre]) => {
        const r = resumen(p, m, ver);
        const ap = aparte(p, m);
        const rubros = porRubro(p, m, ver);
        const t = tramos(p, m, ver).filter((x) => p.dias > 31 || x.filas.length > 0);
        const minimo = p.minimos[m];
        const despues = p.despues.filter((d) => d.moneda === m);
        return (
          <section key={m} className="erp-tarjeta erp-tarjeta-tabla">
            <div className="erp-tarjeta-cabeza"><h2>{nombre}</h2>
              {p.paga ? (
                <form action={fijarMinimo}>
                  <input type="hidden" name="moneda" value={m} /><input type="hidden" name="volver" value={aqui} />
                  <Confirmar texto={minimo == null ? 'Fijar saldo mínimo' : `Saldo mínimo: ${monto(Number(minimo), m)}`} titulo={`Saldo mínimo en ${nombre.toLowerCase()}`} detalle="La previsión avisa el primer día en que el saldo baja de este importe. Vacío: sin mínimo." confirmar="Guardar">
                    <label className="erp-campo">Importe<input name="monto" inputMode="decimal" defaultValue={minimo == null ? '' : String(minimo).replace('.', ',')} placeholder="0,00" /></label>
                  </Confirmar>
                </form>
              ) : minimo != null ? <span className="ayuda">Saldo mínimo: {monto(Number(minimo), m)}</span> : null}
            </div>
            {r.bajoMinimo ? <p className="erp-aviso espera" role="status">El {fechaCorta(r.bajoMinimo)} el saldo {minimo ? `baja del mínimo de ${monto(Number(minimo), m)}` : 'no alcanza'}. El punto más bajo es {monto(r.minimo, m)}, el {fechaCorta(r.diaMinimo)}.</p> : null}
            <div className="erp-cifras" aria-label={`Indicadores en ${nombre.toLowerCase()}`}>
              <div className="erp-cifra"><span>Disponible hoy</span><strong>{monto(r.inicial, m)}</strong></div>
              <div className="erp-cifra"><span>Entradas previstas</span><strong>{monto(r.entra, m)}</strong></div>
              <div className="erp-cifra"><span>Salidas previstas</span><strong>{monto(r.sale, m)}</strong></div>
              <div className={`erp-cifra${r.minimo < 0 ? ' alerta' : ''}`}><span>Saldo más bajo</span><strong>{monto(r.minimo, m)}</strong><small>el {fechaCorta(r.diaMinimo)}</small></div>
              <div className={`erp-cifra${r.deficit > 0 ? ' alerta' : ''}`}><span>Déficit proyectado</span><strong>{monto(r.deficit, m)}</strong><small>por debajo de cero</small></div>
              <div className="erp-cifra"><span>Necesidad de financiamiento</span><strong>{monto(r.necesidad, m)}</strong><small>{minimo == null ? 'sin saldo mínimo fijado' : 'para no bajar del mínimo'}</small></div>
              <div className="erp-cifra"><span>Excedente proyectado</span><strong>{monto(r.excedente, m)}</strong><small>en el día más bajo</small></div>
              <div className="erp-cifra"><span>Servicio de deuda</span><strong>{monto(r.deuda.total, m)}</strong><small>{r.deuda.total ? `capital ${monto(r.deuda.capital, m)}` : null}</small></div>
              <div className={`erp-cifra${r.cobertura !== null && r.cobertura < 1 ? ' alerta' : ''}`}><span>Cobertura de obligaciones</span><strong>{veces(r.cobertura)}</strong><small>disponible y entradas entre salidas</small></div>
            </div>
            {ap.pagar || ap.pagarSinFecha || ap.cobrar || ap.cobrarSinFecha ? (
              <div className="erp-tabla-envoltura"><table className="erp-tabla">
                <thead><tr><th>Vencido o sin fecha</th><th className="num">Por pagar</th><th className="num">Por cobrar</th><th className="num">Saldo más bajo si se paga hoy</th></tr></thead>
                <tbody>
                  <tr><td>Vencido</td><td className="num"><strong>{monto(ap.pagar, m)}</strong></td><td className="num">{monto(ap.cobrar, m)}</td><td className="num">{ap.minimoPagando < 0 ? <Chip tono="error">{monto(ap.minimoPagando, m)}</Chip> : monto(ap.minimoPagando, m)}</td></tr>
                  <tr><td>Sin fecha</td><td className="num"><strong>{monto(ap.pagarSinFecha, m)}</strong></td><td className="num">{monto(ap.cobrarSinFecha, m)}</td><td className="num">{ap.minimoTodo < 0 ? <Chip tono="error">{monto(ap.minimoTodo, m)}</Chip> : monto(ap.minimoTodo, m)}<span className="erp-secundario">junto con lo vencido</span></td></tr>
                </tbody>
              </table></div>
            ) : null}
            <div className="erp-tabla-envoltura"><table className="erp-tabla">
              <thead><tr><th>Escenario</th><th className="num">Entra</th><th className="num">Sale</th><th className="num">Final</th><th className="num">Más bajo</th><th className="num">Necesidad</th></tr></thead>
              <tbody>{ESCENARIOS.map(([k, t2]) => { const e = resumen(p, m, k); return (
                <tr key={k} className={k === ver ? 'seleccionada' : undefined}><td><Link href={enlace({ ver: k })}>{t2}</Link></td><td className="num">{monto(e.entra, m)}</td><td className="num">{monto(e.sale, m)}</td><td className="num"><strong>{monto(e.final, m)}</strong></td>
                  <td className="num">{monto(e.minimo, m)}<span className="erp-secundario">{fechaCorta(e.diaMinimo)}</span></td><td className="num">{e.necesidad ? monto(e.necesidad, m) : '—'}</td></tr>
              ); })}</tbody>
            </table></div>
            {rubros.length ? <div className="erp-tabla-envoltura"><table className="erp-tabla">
              <thead><tr><th>De dónde viene y a dónde va</th><th className="num">Entra</th><th className="num">Sale</th></tr></thead>
              <tbody>{rubros.map((x) => <tr key={x.rubro}><td>{x.texto}</td><td className="num">{x.entra ? monto(x.entra, m) : '—'}</td><td className="num">{x.sale ? monto(x.sale, m) : '—'}</td></tr>)}</tbody>
            </table></div> : null}
            <div className="erp-tabla-envoltura"><table className="erp-tabla">
              <thead><tr><th>{p.dias > 31 ? 'Semana' : 'Día'}</th><th className="num">Inicial</th><th className="num">Entra</th><th className="num">Sale</th><th className="num">Final</th><th className="num">Más bajo</th></tr></thead>
              <tbody>
                {t.map((x) => (
                  <tr key={x.desde}>
                    <td>{p.dias > 31 ? `${fechaCorta(x.desde)} al ${fechaCorta(x.hasta)}` : fechaCorta(x.desde)}
                      {x.filas.length ? <details><summary className="erp-secundario">{x.filas.length} {x.filas.length === 1 ? 'movimiento' : 'movimientos'}</summary><ul>{x.filas.map((f, i) => (
                        <li key={i}>{fechaCorta(f.fecha)} · {f.sentido === 'entrada' ? 'Entra' : 'Sale'} {monto(Number(f.monto), m)} · <Origen f={f} />{f.probable ? ' · fecha probable' : ''}{f.clase === 'compromiso' || f.clase === 'estimacion' ? ` · ${CLASES[f.clase].toLowerCase()}` : ''}</li>
                      ))}</ul></details> : null}</td>
                    <td className="num">{monto(x.inicial, m)}</td><td className="num">{x.entra ? monto(x.entra, m) : '—'}</td><td className="num">{x.sale ? monto(x.sale, m) : '—'}</td>
                    <td className="num"><strong>{monto(x.final, m)}</strong></td><td className="num">{x.minimo < Number(minimo ?? 0) ? <Chip tono="error">{monto(x.minimo, m)}</Chip> : monto(x.minimo, m)}</td>
                  </tr>
                ))}
                {t.length === 0 ? <tr><td colSpan={6}>No hay entradas ni salidas previstas en el período.</td></tr> : null}
              </tbody>
              <tfoot><tr><td>Período</td><td className="num">{monto(r.inicial, m)}</td><td className="num">{monto(r.entra, m)}</td><td className="num">{monto(r.sale, m)}</td><td className="num">{monto(r.final, m)}</td><td className="num">{monto(r.minimo, m)}</td></tr></tfoot>
            </table></div>
            {despues.length ? <p className="erp-corte">Después del {fechaCorta(p.hasta)}: {despues.map((d) => `${d.sentido === 'entrada' ? 'entran' : 'salen'} ${monto(Number(d.monto), m)}`).join(' y ')}.</p> : null}
          </section>
        );
      })}

      {p.fuera.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Vencido o sin fecha</h2><span className="ayuda">En el escenario base no suma hasta anotar una fecha probable.</span></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Documento</th><th>Venció</th><th className="num">Por cobrar</th><th className="num">Por pagar</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>{p.fuera.map((f, i) => (
              <tr key={i}><td><Origen f={f} /></td><td>{f.vence ? fechaCorta(f.vence) : 'Sin fecha'}</td>
                <td className="num">{f.sentido === 'entrada' ? monto(Number(f.monto), f.moneda) : ''}</td><td className="num">{f.sentido === 'salida' ? monto(Number(f.monto), f.moneda) : ''}</td>
                <td>{f.origen_id ? <Fecha f={f} volver={aqui} /> : null}</td></tr>
            ))}</tbody>
          </table></div>
        </section>
      )}

      <Probables filas={p.flujo.filter((f) => f.probable)} volver={aqui} />
      <Compromisos filas={p.flujo.filter((f) => f.origen_tipo === 'compromiso')} volver={aqui} unidades={unidades} unidad={unidad} restringido={yo.restringido} />

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Versiones guardadas</h2>
          {yo.restringido && !unidad ? null : (
            <form action={guardarVersion}>
              <input type="hidden" name="unidad" value={unidad ?? ''} /><input type="hidden" name="volver" value={aqui} />
              <Confirmar texto="Guardar versión de hoy" titulo="Guardar la previsión de 13 semanas" detalle="Queda como está hoy, para compararla después con lo que de verdad entró y salió." confirmar="Guardar">
                <label className="erp-campo">Nota <span className="erp-obligatorio">opcional</span><input name="nota" maxLength={200} /></label>
              </Confirmar>
            </form>
          )}
        </div>
        {versiones.length === 0 ? <p className="erp-vacio">Todavía no hay versiones guardadas.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Versión</th><th>Planta</th><th>Período</th><th>Guardada</th></tr></thead>
            <tbody>{versiones.map((v) => (
              <tr key={v.id} className={v.id === version ? 'seleccionada' : undefined}><td><Link href={`${enlace({ version: v.id })}#version`}>Versión {v.numero}</Link><span className="erp-secundario">{v.nota}</span></td>
                <td>{v.unidad ?? 'Todas'}</td><td>{fechaCorta(v.desde)} al {fechaCorta(v.hasta)}</td><td>{fechaHoraBo(v.guardado_en)}<span className="erp-secundario">{v.guardado_por}</span></td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>

      {guardada ? (
        <section id="version" className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Versión {guardada.numero}: previsto y realizado</h2><Link href={aqui}>Cerrar</Link></div>
          {MONEDAS.map(([m, nombre]) => {
            const c = comparar(guardada.datos, guardada.realizado, guardada.hoy, m);
            if (!c.some((x) => x.preveEntra || x.preveSale || x.entro || x.salio)) return null;
            return (
              <div key={m} className="erp-tabla-envoltura"><table className="erp-tabla">
                <thead><tr><th>{nombre}</th><th className="num">Entradas previstas</th><th className="num">Entró</th><th className="num">Salidas previstas</th><th className="num">Salió</th><th className="num">Diferencia</th><th className="num">Acumulada</th></tr></thead>
                <tbody>{c.map((x) => (
                  <tr key={x.desde}><td>{fechaCorta(x.desde)} al {fechaCorta(x.hasta)}{x.enCurso ? <span className="erp-secundario">Semana en curso</span> : null}</td>
                    <td className="num">{monto(x.preveEntra, m)}</td><td className="num"><strong>{monto(x.entro, m)}</strong></td><td className="num">{monto(x.preveSale, m)}</td><td className="num"><strong>{monto(x.salio, m)}</strong></td><td className="num">{conSigno(x.diferencia, m)}</td><td className="num"><strong>{conSigno(x.acumulada, m)}</strong></td></tr>
                ))}</tbody>
              </table></div>
            );
          })}
          <p className="erp-corte">Diferencia: lo que entró menos lo que salió, frente a lo previsto. En positivo, la caja quedó mejor de lo previsto.</p>
        </section>
      ) : null}
    </>
  );
}

/** Qué supone el escenario elegido y, para el Gerente General, cómo ajustarlo. */
function Supuesto({ p, clave, volver }: { p: Prevision; clave: Clave; volver: string }) {
  const e = supuestos(p, clave);
  if (clave === 'base') return <p className="erp-corte">Base: lo pactado en sus fechas, sin estimaciones ni lo vencido.</p>;
  const partes = [`${Number(e.cobros_pct)} % de los cobros${Number(e.cobros_atraso) ? ` con ${e.cobros_atraso} días de atraso` : ' en su fecha'}`, ESTIMA[e.estimaciones].toLowerCase(), e.vencido_pagar ? 'lo vencido por pagar sale hoy' : 'no paga lo vencido',
    Number(e.vencido_cobrar_pct) ? `${Number(e.vencido_cobrar_pct)} % de lo vencido por cobrar entra en ${e.vencido_cobrar_dias} días` : 'no cuenta lo vencido por cobrar'];
  return (
    <div className="erp-corte">{clave === 'conservador' ? 'Conservador' : 'Optimista'}: {partes.join('; ')}.{e.ajustado_en ? ` Ajustado por Gerencia el ${fechaHoraBo(e.ajustado_en)}.` : ' Porcentajes y días sin definir por Gerencia.'}
      {p.gg ? (
        <form action={fijarEscenario}>
          <input type="hidden" name="clave" value={clave} /><input type="hidden" name="volver" value={volver} />
          <Confirmar texto="Ajustar supuestos" titulo={`Escenario ${clave}`} detalle="Solo cambia esta simulación. No toca documentos ni vencimientos." confirmar="Guardar">
            <label className="erp-campo">Cobros que llegan, %<input name="cobros_pct" required inputMode="decimal" defaultValue={String(e.cobros_pct).replace('.', ',')} /></label>
            <label className="erp-campo">Atraso de los cobros, días<input name="cobros_atraso" type="number" min={0} max={90} required defaultValue={e.cobros_atraso} /></label>
            <label className="erp-campo">Estimaciones<select name="estimaciones" defaultValue={e.estimaciones}>{Object.entries(ESTIMA).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
            <label className="casilla"><input type="checkbox" name="vencido_pagar" value="si" defaultChecked={e.vencido_pagar} /> Lo vencido por pagar sale hoy</label>
            <label className="erp-campo">Vencido por cobrar que se recupera, %<input name="vencido_cobrar_pct" required inputMode="decimal" defaultValue={String(e.vencido_cobrar_pct).replace('.', ',')} /></label>
            <label className="erp-campo">En cuántos días<input name="vencido_cobrar_dias" type="number" min={0} max={90} required defaultValue={e.vencido_cobrar_dias} /></label>
          </Confirmar>
        </form>
      ) : null}
    </div>
  );
}

/** Las dos monedas juntas, solo como referencia: siempre con el tipo de cambio, su fecha y para qué se usa. */
function Equivalente({ p, ver }: { p: Prevision; ver: Clave }) {
  const usd = resumen(p, 'USD', ver);
  if (!usd.inicial && !usd.entra && !usd.sale) return null;
  if (!p.tc) return <p className="erp-corte">No hay tipo de cambio cargado: bolivianos y dólares no se suman.</p>;
  const bob = resumen(p, 'BOB', ver), valor = Number(p.tc.valor);
  const junto = (a: number, b: number) => monto(Math.round((a + b * valor) * 100) / 100, 'BOB');
  return <p className="erp-corte">Equivalente en bolivianos, solo para tener una idea del total: hoy {junto(bob.inicial, usd.inicial)} y al final del período {junto(bob.final, usd.final)}. Tipo de cambio {cambio(valor)}, del {fechaCorta(p.tc.fecha)}. No cambia saldos ni sirve para pagar.</p>;
}

function Origen({ f }: { f: Previsto }) {
  const tipo = RASTRO[f.origen_tipo];
  const texto = f.concepto ?? 'Documento';
  return <>{tipo && f.origen_id ? <Link href={`/erp/documento?tipo=${tipo}&id=${f.origen_id}`}>{texto}</Link> : f.origen_tipo === 'prestamo' ? <Link href={`/erp/prestamos?id=${f.origen_id}`}>{texto}</Link> : texto}{f.titular ? ` · ${f.titular}` : ''}</>;
}

function Fecha({ f, volver, texto = 'Fecha probable' }: { f: Previsto; volver: string; texto?: string }) {
  return (
    <form action={fijarFechaProbable}>
      <input type="hidden" name="tipo" value={f.origen_tipo} /><input type="hidden" name="id" value={f.origen_id} /><input type="hidden" name="volver" value={volver} />
      <Confirmar texto={texto} titulo="Fecha probable" detalle="Solo ubica el importe en la previsión. El vencimiento pactado no cambia." confirmar="Guardar">
        <CampoFecha nombre="fecha" etiqueta="Fecha" valor={f.probable ? f.fecha : null} />
        <label className="erp-campo">En qué se basa<input name="motivo" required minLength={3} maxLength={200} placeholder="El cliente confirmó el depósito" /></label>
      </Confirmar>
    </form>
  );
}

function Probables({ filas, volver }: { filas: Previsto[]; volver: string }) {
  if (!filas.length) return null;
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>Con fecha probable</h2></div>
      <div className="erp-tabla-envoltura"><table className="erp-tabla">
        <thead><tr><th>Documento</th><th>Pactado</th><th>Probable</th><th className="num">Importe</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
        <tbody>{filas.map((f, i) => (
          <tr key={i}><td><Origen f={f} /></td><td>{fechaCorta(f.vence)}</td><td>{fechaCorta(f.fecha)}</td><td className="num">{f.sentido === 'salida' ? '−' : ''}{monto(Number(f.monto), f.moneda)}</td>
            <td><Menu><Fecha f={f} volver={volver} texto="Cambiar" />
              <form action={fijarFechaProbable}><input type="hidden" name="tipo" value={f.origen_tipo} /><input type="hidden" name="id" value={f.origen_id} /><input type="hidden" name="quitar" value="si" /><input type="hidden" name="volver" value={volver} />
                <BotonEnviar texto="Quitar" className="boton boton-chico secundario" /></form></Menu></td></tr>
        ))}</tbody>
      </table></div>
    </section>
  );
}

function Compromisos({ filas, volver, unidades, unidad, restringido }: { filas: Previsto[]; volver: string; unidades: { id: string; nombre: string }[]; unidad: string | null; restringido: boolean }) {
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>Compromisos y estimaciones</h2>
        <form action={registrarCompromiso}>
          <input type="hidden" name="volver" value={volver} />
          <Confirmar texto="Anotar" titulo="Anotar en la previsión" detalle="Para lo que tiene fecha y no nace de un documento: sueldos, impuestos, una venta esperada. No crea deudas ni mueve dinero." confirmar="Guardar">
            <label className="erp-campo">Concepto<input name="concepto" required minLength={3} maxLength={160} /></label>
            <label className="erp-campo">Qué es<select name="sentido" defaultValue="salida"><option value="salida">Dinero que sale</option><option value="entrada">Dinero que entra</option></select></label>
            <label className="erp-campo">Tipo<select name="rubro" defaultValue="otros">{['sueldos', 'impuestos', 'servicios', 'inversion', 'ventas', 'otros'].map((k) => <option key={k} value={k}>{RUBROS[k]}</option>)}</select></label>
            <label className="erp-campo">Certeza<select name="clase" defaultValue="compromiso"><option value="compromiso">Comprometido</option><option value="estimacion">Estimación</option></select></label>
            <label className="erp-campo">Planta<select name="unidad" required={restringido} defaultValue={unidad ?? ''}><option value="">{restringido ? 'Elija…' : 'Sin planta'}</option>{unidades.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
            <label className="erp-campo">Moneda<select name="moneda" defaultValue="BOB"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
            <label className="erp-campo">Importe<input name="monto" required inputMode="decimal" placeholder="0,00" /></label>
            <CampoFecha nombre="fecha" etiqueta="Fecha" />
            <label className="erp-campo">Se repite<select name="cada" defaultValue="mes"><option value="mes">Cada mes</option><option value="semana">Cada semana</option></select></label>
            <label className="erp-campo">Veces<input name="veces" type="number" min={1} max={52} defaultValue={1} required /></label>
          </Confirmar>
        </form>
      </div>
      {filas.length === 0 ? <p className="erp-vacio">No hay ninguno en el período.</p> : (
        <div className="erp-tabla-envoltura"><table className="erp-tabla">
          <thead><tr><th>Fecha</th><th>Concepto</th><th>Certeza</th><th className="num">Entra</th><th className="num">Sale</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
          <tbody>{filas.map((f) => (
            <tr key={f.origen_id}><td>{fechaCorta(f.fecha)}</td><td>{f.concepto}<span className="erp-secundario">{RUBROS[f.rubro ?? 'otros']}</span></td><td><Chip>{CLASES[f.clase]}</Chip></td>
              <td className="num">{f.sentido === 'entrada' ? monto(Number(f.monto), f.moneda) : ''}</td><td className="num">{f.sentido === 'salida' ? monto(Number(f.monto), f.moneda) : ''}</td>
              <td><Menu>
                <form action={cerrarCompromiso}><input type="hidden" name="id" value={f.origen_id} /><input type="hidden" name="como" value="cumplido" /><input type="hidden" name="volver" value={volver} /><BotonEnviar texto="Ya se cumplió" className="boton boton-chico secundario" /></form>
                <form action={cerrarCompromiso}><input type="hidden" name="id" value={f.origen_id} /><input type="hidden" name="volver" value={volver} />
                  <Confirmar texto="Anular" titulo="Anular" confirmar="Anular" peligro motivo><label className="casilla"><input type="checkbox" name="serie" value="si" /> También las repeticiones siguientes</label></Confirmar></form>
              </Menu></td></tr>
          ))}</tbody>
        </table></div>
      )}
    </section>
  );
}
