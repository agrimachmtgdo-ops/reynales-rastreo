import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { mesVecino, nombreMes, periodoMes } from '@/lib/tendencia';
import { bs, cifra, lunesDe, sumarDias, sacosDe, TEXTO_ESTADO, TEXTO_MEDIO, TEXTO_TIPO, textoHechos, type TipoCuadrilla, type Unidades } from '@/lib/estiba';
import { cargaDelMes, mesValido, rangoSemana, saldoCuadrilla, totalesMovimientos, type FilaLiquidacion, type Movimiento } from '@/lib/estibaHistorial';
import { cargarMovimientosEstiba } from '@/lib/estibaServidor';

export const dynamic = 'force-dynamic';

interface Cuadrilla { id: string; nombre: string; jefe: string; telefono: string | null; activa: boolean; tipo: TipoCuadrilla }
const dia = (f: string) => fechaBo(f);

/** Semana todavía sin cerrar (en curso o terminada sin cerrar), calculada en vivo. */
interface SemanaAbierta { semana: string; camiones: number; locales: number; unidades: Unidades; total: number; enCurso: boolean }
/** I4 + M2 · cuenta_cuadrilla_estiba: todas las semanas sin cerrar, el saldo en contra y las diferencias pendientes. */
interface Cuenta {
  semanas_abiertas: { semana: string; en_curso: boolean; camiones: number; locales?: number; unidades: Unidades; total: number; anticipos: number }[];
  saldo_en_contra: number; diferencias: number;
}

type Fila =
  | { clase: 'abierta'; clave: string; orden: string; a: SemanaAbierta }
  | { clase: 'semana'; clave: string; orden: string; l: FilaLiquidacion; pago: Movimiento | null }
  | { clase: 'anticipo'; clave: string; orden: string; m: Movimiento }
  | { clase: 'anulado'; clave: string; orden: string; m: Movimiento };

/**
 * P5 · Ficha de la cuadrilla (diseño «Estiba - v3 ficha de la cuadrilla»): saldo por pagar, lo pagado y lo cargado en el
 * mes, recibos sin comprobante, y el historial de semanas, pagos y anticipos (lo más reciente primero).
 */
export default async function PaginaCuadrillaEstiba({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const mes = mesValido(sp.mes, hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.manejaDineroEstiba) notFound();
  const { data: cData } = await supabase.from('cuadrillas').select('id, nombre, jefe, telefono, activa, tipo').eq('id', id).maybeSingle();
  const c = cData as Cuadrilla | null;
  if (!c) notFound();

  // Historial: las últimas 26 semanas cerradas y todos sus pagos y anticipos en ese tiempo.
  const desdeHist = lunesDe(new Date(Date.parse(`${hoy}T12:00:00Z`) - 26 * 7 * 86_400_000).toISOString().slice(0, 10));
  const { desde: desdeMes, hasta: hastaMes } = periodoMes(mes, hoy);
  const desde = desdeMes < desdeHist ? desdeMes : desdeHist;
  // M2: todas las semanas sin cerrar de los últimos 6 meses, calculadas en vivo por la base (una vez cada una).
  const lunesHoy = lunesDe(hoy);
  const [liqR, movR, ciR, cuentaR] = await Promise.all([
    supabase.from('liquidaciones_estiba').select('id, semana, cuadrilla_id, estado, camiones, unidades, total_bs, anticipos_bs, saldo_anterior_bs, saldo_bs, saldo_llevado_a')
      .eq('cuadrilla_id', id).order('semana', { ascending: false }).limit(60),
    cargarMovimientosEstiba(supabase, desde, hoy, id),
    supabase.from('pagos_estiba').select('recibio, recibio_ci').eq('cuadrilla_id', id).not('recibio_ci', 'is', null).order('pagada_en', { ascending: false }).limit(1),
    supabase.rpc('cuenta_cuadrilla_estiba', { p_cuadrilla: id, p_semanas: 26 }),
  ]);
  const error = (liqR.error ? detalleError(liqR.error) : null) ?? movR.error ?? (cuentaR.error ? detalleError(cuentaR.error) : null) ?? null;
  const cuenta = cuentaR.data as Cuenta | null;
  const liqs = (liqR.data ?? []) as FilaLiquidacion[];
  const movs = movR.lista;
  const abiertas: SemanaAbierta[] = (cuenta?.semanas_abiertas ?? []).filter((s) => s.camiones > 0 || Number(s.locales ?? 0) > 0)
    .map((s) => ({ semana: s.semana, camiones: s.camiones, locales: Number(s.locales ?? 0), unidades: s.unidades, total: Number(s.total), enCurso: s.en_curso }));
  const enCurso = abiertas.find((a) => a.enCurso);
  const sinCerrarLista = abiertas.filter((a) => !a.enCurso);
  const sinCerrar = sinCerrarLista.length ? { total: sinCerrarLista.reduce((s, a) => s + a.total, 0), semana: sinCerrarLista[sinCerrarLista.length - 1]!.semana, n: sinCerrarLista.length } : null;
  // I4: lo que la cuadrilla debe o se le debe fuera de las semanas abiertas: saldo en contra por anticipos y diferencias posteriores al cierre.
  const enContraCuenta = Number(cuenta?.saldo_en_contra ?? 0);
  const diferencias = Number(cuenta?.diferencias ?? 0);
  const saldo = saldoCuadrilla(liqs);
  const delMes = movs.filter((m) => m.fecha >= desdeMes && m.fecha <= hastaMes);
  const t = totalesMovimientos(delMes);
  // Lo cargado en el mes incluye las semanas que todavía no se cerraron.
  const carga = cargaDelMes([...liqs, ...abiertas.map((a) => ({ id: a.semana, semana: a.semana, cuadrilla_id: id, estado: 'cerrada' as const, camiones: a.camiones, unidades: a.unidades, total_bs: a.total }))], mes);
  const sinComprobante = totalesMovimientos(movs).sinComprobante;
  const ci = (ciR.data?.[0] as { recibio: string; recibio_ci: string } | undefined);
  const ciJefe = ci && ci.recibio === c.jefe ? ci.recibio_ci : null;

  // Una fila por semana cerrada (con su pago vigente), una por anticipo y una por pago anulado.
  const pagoDe = new Map(movs.filter((m) => m.tipo === 'pago' && !m.anulado).map((m) => [m.semana, m]));
  const filas: Fila[] = [
    ...abiertas.map((a): Fila => ({ clase: 'abierta', clave: `v${a.semana}`, orden: `${sumarDias(a.semana, 6)}~~`, a })),
    ...liqs.filter((l) => l.semana >= desdeHist).map((l): Fila => ({ clase: 'semana', clave: `s${l.id}`, orden: `${sumarDias(l.semana, 6)}~`, l, pago: pagoDe.get(l.semana) ?? null })),
    ...movs.filter((m) => m.tipo === 'anticipo').map((m): Fila => ({ clase: 'anticipo', clave: `a${m.id}`, orden: m.fecha, m })),
    ...movs.filter((m) => m.tipo === 'pago' && m.anulado).map((m): Fila => ({ clase: 'anulado', clave: `p${m.id}`, orden: m.fecha, m })),
  ].sort((a, b) => b.orden.localeCompare(a.orden));
  const siguiente = mesVecino(mes, 1);
  const ultimaPorPagar = saldo.semanasPorPagar[0];

  return (
    <>
    <AvisoLectura />
    <section className="pagina-almacen pagina-estiba pagina-cuadrilla-estiba">
      <div className="cabecera-estiba">
        <div>
          <nav className="migas-ficha" aria-label="Ruta"><Link href="/almacen">Almacén</Link><span aria-hidden="true">›</span>
            <Link href="/almacen/estiba">Estiba</Link><span aria-hidden="true">›</span><span>Cuadrilla</span></nav>
          <div className="titulo-cuadrilla">
            <h1>{c.nombre}</h1>
            <span className={`etiqueta ${c.tipo === 'planta' ? 'etiqueta-planta' : 'etiqueta-tope'}`}>{TEXTO_TIPO[c.tipo]} · {c.tipo === 'planta' ? 'no cobra estiba' : 'cobra por saco'}</span>
            {!c.activa && <span className="etiqueta">Inactiva</span>}
          </div>
          <p>Jefe: {c.jefe}{ciJefe ? ` · C.I. ${ciJefe}` : ''}{c.telefono ? ` · Tel. ${c.telefono}` : ''}</p>
        </div>
        <div className="acciones-estiba no-imprimir">
          <nav className="selector-semana" aria-label="Mes">
            <Link href={`/almacen/estiba/cuadrilla/${c.id}?mes=${mesVecino(mes, -1)}`} aria-label="Mes anterior">‹</Link>
            <strong>{nombreMes(mes)}</strong>
            {siguiente <= hoy.slice(0, 7)
              ? <Link href={`/almacen/estiba/cuadrilla/${c.id}?mes=${siguiente}`} aria-label="Mes siguiente">›</Link>
              : <span aria-hidden="true" className="inactivo">›</span>}
          </nav>
          <a className="boton secundario" href={`/reportes/estiba/exportar?mes=${mes}&cuadrilla=${c.id}`}>Pagos del mes (Excel)</a>
          {c.tipo !== 'planta' && c.activa && <Link className="boton" href={`/almacen/estiba/anticipo?cuadrilla=${c.id}`}>+ Anticipo</Link>}
        </div>
      </div>

      {error ? <p className="mensaje-error">No se pudo armar el historial: {error}</p> : (
        <>
          <div className="cifras-estiba">
            <div className="cifra-estiba principal"><span>Saldo por pagar</span><strong>{bs(saldo.porPagar)}</strong>
              <small>{ultimaPorPagar
                ? `${saldo.semanasPorPagar.length === 1 ? `Semana ${rangoSemana(ultimaPorPagar.semana)} · ${TEXTO_ESTADO[ultimaPorPagar.estado].toLowerCase()}` : `${saldo.semanasPorPagar.length} semanas cerradas sin pagar`}`
                : 'Ninguna semana cerrada pendiente'}{saldo.enContra < 0 ? ` · saldo en contra ${bs(-saldo.enContra)}` : ''}</small></div>
            <div className={`cifra-estiba${sinCerrar ? ' aviso' : ''}`}><span>{sinCerrar && !enCurso ? 'Semana sin cerrar' : 'Esta semana'}</span>
              <strong>{bs((enCurso?.total ?? 0) + (sinCerrar?.total ?? 0))}</strong>
              <small>{enCurso || sinCerrar
                ? [enCurso ? `${textoHechos(enCurso.camiones, enCurso.locales)} · se cierra el lunes ${Number(sumarDias(lunesHoy, 7).slice(8))}` : '',
                    sinCerrar ? (sinCerrar.n === 1 ? `${rangoSemana(sinCerrar.semana)} sin cerrar: ${bs(sinCerrar.total)}` : `${sinCerrar.n} semanas sin cerrar: ${bs(sinCerrar.total)}`) : ''].filter(Boolean).join(' · ')
                : 'Sin trabajos esta semana'}</small></div>
            <div className="cifra-estiba"><span>Pagado en {nombreMes(mes).split(' ')[0]}</span><strong>{bs(t.total)}</strong>
              <small>{t.semanas || t.cantidadAnticipos
                ? [t.semanas ? `${t.semanas} ${t.semanas === 1 ? 'semana' : 'semanas'}` : '', t.cantidadAnticipos ? `${t.cantidadAnticipos} ${t.cantidadAnticipos === 1 ? 'anticipo' : 'anticipos'}` : ''].filter(Boolean).join(' + ')
                : 'Sin pagos este mes'}</small></div>
            <div className="cifra-estiba"><span>Sacos cargados en {nombreMes(mes).split(' ')[0]}</span><strong>{cifra(carga.sacos)}</strong>
              <small>{carga.camiones} {carga.camiones === 1 ? 'camión' : 'camiones'}</small></div>
          </div>
          <p className={`cuenta-cuadrilla${enContraCuenta < 0 || diferencias !== 0 ? ' con-saldo' : ''}`}>
            <strong>Cuenta de la cuadrilla:</strong> saldo pendiente {bs(-Math.min(enContraCuenta, 0))}
            {enContraCuenta < 0 ? ' en contra (anticipos mayores a lo ganado)' : ''}
            {diferencias !== 0 ? ` · cambios después del cierre ${diferencias > 0 ? 'a favor' : 'en contra'} ${bs(Math.abs(diferencias))}` : ''}.
            {' '}{enContraCuenta < 0 || diferencias !== 0
              ? 'Se liquida al cerrar la próxima semana de la cuadrilla en Estiba, aunque no tenga trabajos.'
              : 'Nada pendiente fuera de las semanas abiertas.'}
          </p>
          {sinComprobante > 0 && (
            <p className="clave-aviso">{sinComprobante === 1 ? 'Un recibo con monto está' : `${sinComprobante} recibos con monto están`} por firmar: falta subir la foto del recibo firmado.</p>
          )}

          <section className="tarjeta-estiba" aria-labelledby="titulo-historial">
            <header className="cabeza-tarjeta-estiba">
              <h2 id="titulo-historial">Historial de pagos y anticipos</h2>
              <span>Últimos 6 meses · lo más reciente primero</span>
            </header>
            {filas.length === 0 ? <p className="nota-estimado relleno-estiba">Todavía no hay trabajos, pagos ni anticipos de {c.nombre} en los últimos 6 meses.</p> : (
              <div className="tabla-desplazable">
                <table className="tabla-tarjetas tabla-estiba tabla-historial-cuadrilla">
                  <thead><tr><th>Semana o movimiento</th><th className="numero">Sacos</th><th className="numero">Monto</th><th>Pago</th><th className="numero">Estado</th></tr></thead>
                  <tbody>{filas.map((f) => {
                    if (f.clase === 'abierta') {
                      const { a } = f;
                      return (
                        <tr key={f.clave} className="fila-semana-abierta">
                          <td data-etiqueta="Semana"><Link href={`/almacen/estiba?semana=${a.semana}`}><strong>{rangoSemana(a.semana)}</strong></Link> · {textoHechos(a.camiones, a.locales)}
                            <span className="detalle-celda">{a.enCurso ? 'Monto acumulado: puede subir hasta el domingo' : 'Terminó: falta cerrarla en Estiba'}</span></td>
                          <td data-etiqueta="Sacos" className="numero">{cifra(sacosDe(a.unidades ?? {}))}</td>
                          <td data-etiqueta="Monto" className="numero"><strong>{bs(a.total)}</strong></td>
                          <td data-etiqueta="Pago">—</td>
                          <td data-etiqueta="Estado" className="numero"><span className="etiqueta-estiba abierta">{a.enCurso ? 'En curso' : 'Sin cerrar'}</span></td>
                        </tr>
                      );
                    }
                    if (f.clase === 'semana') {
                      const { l, pago } = f;
                      const enContra = Number(l.saldo_bs ?? 0);
                      return (
                        <tr key={f.clave}>
                          <td data-etiqueta="Semana"><Link href={`/almacen/estiba?semana=${l.semana}`}><strong>{rangoSemana(l.semana)}</strong></Link> · {l.camiones} {l.camiones === 1 ? 'camión' : 'camiones'}
                            {Number(l.anticipos_bs ?? 0) > 0 && <span className="detalle-celda">Menos anticipos {bs(Number(l.anticipos_bs))}</span>}
                            {Number(l.saldo_anterior_bs ?? 0) < 0 && <span className="detalle-celda">Menos saldo anterior {bs(-Number(l.saldo_anterior_bs))}</span>}
                            {enContra < 0 && <span className="detalle-celda texto-descuento">Saldo en contra {bs(-enContra)}{l.saldo_llevado_a ? ' · pasó a la semana siguiente' : ' · pasa a la próxima semana'}</span>}</td>
                          <td data-etiqueta="Sacos" className="numero">{cifra(sacosDe(l.unidades ?? {}))}</td>
                          <td data-etiqueta="Monto" className="numero"><strong>{bs(Number(l.total_bs))}</strong></td>
                          <td data-etiqueta="Pago">{pago
                            ? <>{dia(pago.fecha)} · {pago.medio ? TEXTO_MEDIO[pago.medio] : ''} · <Link href={`/almacen/estiba/recibo?semana=${l.semana}&cuadrilla=${c.id}`}>{pago.numero ?? 'recibo'}</Link>
                                {pago.comprobante ? <> · <a href={`/almacen/estiba/comprobante/${pago.id}`} target="_blank" rel="noreferrer">comprobante</a></>
                                  : pago.monto > 0 && <> · <span className="etiqueta etiqueta-por-firmar">Por firmar</span></>}</>
                            : l.estado === 'aprobada' ? <Link href={`/almacen/estiba/pagar?semana=${l.semana}&cuadrilla=${c.id}`}>Registrar pago</Link> : '—'}</td>
                          <td data-etiqueta="Estado" className="numero"><span className={`etiqueta-estiba ${l.estado}`}>{l.estado === 'pagada' ? '✓ ' : ''}{TEXTO_ESTADO[l.estado]}</span></td>
                        </tr>
                      );
                    }
                    const m = f.m;
                    const anticipo = f.clase === 'anticipo';
                    return (
                      <tr key={f.clave} className={`${anticipo ? 'fila-anticipo' : ''}${m.anulado ? ' movimiento-anulado' : ''}`}>
                        <td data-etiqueta="Movimiento"><strong>{anticipo ? 'Anticipo' : 'Pago anulado'} · {dia(m.fecha)}</strong> · {anticipo ? 'se descuenta de' : 'semana'} {rangoSemana(m.semana)}
                          {m.anulado && <span className="detalle-celda">Anulado: {m.motivo_anulacion}</span>}
                          {anticipo && m.supera_tope && !m.anulado && <span className="etiqueta etiqueta-tope">Sobre el tope</span>}
                          {anticipo && m.por_aprobar && !m.anulado && <span className="etiqueta etiqueta-por-aprobar">Por aprobar</span>}</td>
                        <td data-etiqueta="Sacos" className="numero">—</td>
                        <td data-etiqueta="Monto" className="numero"><strong className={anticipo && !m.anulado ? 'texto-oro' : undefined}>{bs(m.monto)}</strong></td>
                        <td data-etiqueta="Pago">{m.medio ? TEXTO_MEDIO[m.medio] : ''} · <Link href={anticipo ? `/almacen/estiba/anticipo/recibo?id=${m.id}` : `/almacen/estiba/recibo?semana=${m.semana}&cuadrilla=${c.id}`}>{m.numero ?? 'recibo'}</Link>
                          {m.comprobante ? <> · <a href={`/almacen/estiba/comprobante/${m.id}`} target="_blank" rel="noreferrer">comprobante</a></>
                            : !m.anulado && !m.por_aprobar && <> · <span className="etiqueta etiqueta-por-firmar">Por firmar</span></>}</td>
                        <td data-etiqueta="Estado" className="numero">{m.anulado ? <span className="etiqueta-estiba">Anulado</span>
                          : m.por_aprobar ? <span className="etiqueta-estiba cerrada">Por aprobar</span> : <span className="texto-oro">Entregado</span>}</td>
                      </tr>
                    );
                  })}</tbody>
                </table>
              </div>
            )}
          </section>
          <p className="ayuda-campo">Solo el administrador puede anular un pago o un anticipo, con motivo; la anulación queda en este historial.</p>
        </>
      )}
    </section>
    </>
  );
}
