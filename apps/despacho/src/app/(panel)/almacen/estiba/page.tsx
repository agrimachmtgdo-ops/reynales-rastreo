import type { ReactNode } from 'react';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { horaCorta } from '@/lib/inspeccion';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import {
  anticiposVigentes, bs, estadoDe, lunesDe, motivoNoCierra, textoAjuste, TIPOS_AJUSTE, PRESENTACIONES_ESTIBA, TEXTO_ESTADO, TEXTO_MEDIO, resumenSemana, semanaTerminada, sumarDias, textoSemana, textoTrabajos, textoUnidades,
  type CuadrillaLiquidacion, type Liquidacion, TEXTO_TIPO, TEXTO_UNIDAD_TRABAJO, type TarifasEn, type TipoCuadrilla, type UnidadTrabajo,
} from '@/lib/estiba';
import {
  agregarAjusteEstiba, aprobarEstiba, asignarCuadrillaVarios, cerrarEstiba, reabrirEstiba, fijarEstibaObligatoria, fijarTarifaDesde, guardarCuadrilla, guardarTrabajoEstiba, anularPagoEstiba,
  quitarAjusteEstiba, quitarTarifaEstiba, anularAnticipoEstiba,
} from '../acciones';

export const dynamic = 'force-dynamic';

interface Cuadrilla { id: string; nombre: string; jefe: string; telefono: string | null; activa: boolean; tipo: TipoCuadrilla }
interface Trabajo { id: string; nombre: string; unidad: UnidadTrabajo; activo: boolean }
interface Vigencia { id: string; presentacion: string | null; trabajo_id: string | null; monto_bs: number; vigente_desde: string }
type Vista = 'semana' | 'cuadrillas' | 'tarifas';

/** «02/12/2026». */
const textoFecha = (f: string) => f.split('-').reverse().join('/');
/** Día del mes sin cero: «7». */
const dia = (f: string) => String(Number(f.slice(8, 10)));

const valida = (f: unknown) => (typeof f === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(f) && !Number.isNaN(Date.parse(f)) ? f : null);
const vistaValida = (v: unknown): Vista => (v === 'cuadrillas' || v === 'tarifas' ? v : 'semana');
const plural = (n: number, uno: string, varios: string) => `${n} ${n === 1 ? uno : varios}`;

/**
 * Almacén → Estiba. Pensada para el operador: arriba lo que hay que hacer, tres cifras y una tarjeta por cuadrilla
 * con un solo botón del siguiente paso (cerrar, aprobar, pagar, ver recibo). El detalle y los formularios se abren
 * solo cuando se piden; tarifas, trabajos y cuadrillas van en pestañas aparte.
 */
export default async function PaginaEstiba({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const semana = lunesDe(valida(sp.semana) ?? hoy);
  const vista = vistaValida(sp.vista);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.registraCarga && !permisos.manejaDineroEstiba) notFound();
  const ve = permisos.manejaDineroEstiba;
  const edita = permisos.registraCarga;
  const [{ data: liqData, error }, { data: cuadData }, { data: tarData }, { data: trabData }, { data: vigData }, { data: pagoData }] = await Promise.all([
    supabase.rpc('liquidacion_estiba', { p_semana: semana }),
    supabase.from('cuadrillas').select('id, nombre, jefe, telefono, activa, tipo').order('activa', { ascending: false }).order('nombre'),
    ve ? supabase.rpc('tarifas_estiba_en', { p_fecha: hoy }) : Promise.resolve({ data: null }),
    supabase.from('trabajos_estiba').select('id, nombre, unidad, activo').order('activo', { ascending: false }).order('nombre'),
    ve ? supabase.from('tarifas_estiba_vigencia').select('id, presentacion, trabajo_id, monto_bs, vigente_desde').order('vigente_desde', { ascending: false })
      : Promise.resolve({ data: [] }),
    ve ? supabase.from('pagos_estiba').select('semana').is('anulado_en', null).order('semana', { ascending: false }).limit(1) : Promise.resolve({ data: [] }),
  ]);
  const liq = liqData as Liquidacion | null;
  const cuadrillas = (cuadData ?? []) as Cuadrilla[];
  const activas = cuadrillas.filter((c) => c.activa);
  const vigentes = (tarData as TarifasEn | null) ?? { presentaciones: {}, trabajos: {} };
  const tarifas = vigentes.presentaciones;
  const trabajos = (trabData ?? []) as Trabajo[];
  const historial = ((vigData ?? []) as Vigencia[]).map((v) => ({ ...v, monto_bs: Number(v.monto_bs) }));
  const ultimaPagada = ((pagoData ?? []) as { semana: string }[])[0]?.semana;
  // Una tarifa no se quita si rige en una semana ya pagada (hasta el domingo de la última pagada).
  const ultimoDiaPagado = ultimaPagada ? sumarDias(ultimaPagada, 6) : null;
  const nombreTarifa = (v: Vigencia) => (v.presentacion
    ? PRESENTACIONES_ESTIBA.find((p) => p.id === v.presentacion)?.nombre ?? v.presentacion
    : trabajos.find((t) => t.id === v.trabajo_id)?.nombre ?? 'Trabajo');
  const unidadTarifa = (v: Vigencia) => (v.presentacion
    ? PRESENTACIONES_ESTIBA.find((p) => p.id === v.presentacion)?.tarifa ?? ''
    : trabajos.find((t) => t.id === v.trabajo_id)?.unidad === 'camion' ? 'Bs por camión' : 'Bs por saco');
  const precioTrabajo = (t: Trabajo) => vigentes.trabajos[t.id];
  const filas = liq?.cuadrillas ?? [];
  const externas = filas.filter((f) => f.tipo !== 'planta');
  const planta = filas.filter((f) => f.tipo === 'planta');
  const sinCuadrilla = liq?.sin_cuadrilla ?? [];
  const terminada = semanaTerminada(semana, hoy);
  const enCurso = semana <= hoy && !terminada;
  const r = resumenSemana(filas, sinCuadrilla, tarifas);
  const sinTarifa = filas.some((f) => f.sin_tarifa && estadoDe(f) === 'abierta');
  const cambiosDespues = filas.filter((f) => Number(f.cambios_despues ?? 0) !== 0);
  const porCerrar = externas.filter((f) => estadoDe(f) === 'abierta' && terminada && !motivoNoCierra(f, terminada));
  const signo = (n: number) => `${n > 0 ? '+' : '−'} ${bs(Math.abs(n))}`;
  const url = (v: Vista, s = semana) => `/almacen/estiba?semana=${s}${v === 'semana' ? '' : `&vista=${v}`}`;

  /** Camiones de una cuadrilla (con relevo y trabajos adicionales). */
  const listaCamiones = (f: CuadrillaLiquidacion) => (
    <ul className="camiones-cuadrilla-semana">
      {f.detalle.map((c) => (
        <li key={c.asignacion_id}>
          <span><strong><Link href={`/almacen/${c.asignacion_id}`}>{c.placa ?? 'Camión'}</Link> · {horaCorta(c.fin_carga)}</strong>
            <small>{textoUnidades(c.unidades)} · <Link href={`/misiones/${c.mision_id}`}>{c.mision}</Link>
              {c.trabajos?.length ? <> · <span className="trabajos-camion">+ {textoTrabajos(c.trabajos)}</span></> : null}
              {c.compartido_con ? ` · cargó junto con ${c.compartido_con}` : ''}</small></span>
          {ve && c.monto != null && <strong className="monto-camion">{bs(c.monto)}</strong>}
        </li>
      ))}
    </ul>
  );

  /** El único botón del siguiente paso de la cuadrilla (o por qué todavía no hay paso). */
  const siguientePaso = (f: CuadrillaLiquidacion) => {
    const estado = estadoDe(f);
    if (!ve) return null;
    if (estado === 'abierta') {
      if (!terminada) return null;
      const noCierra = motivoNoCierra(f, terminada);
      return noCierra ? <small className="motivo-paso">{noCierra}</small> : (
        <FormularioAccion accion={cerrarEstiba.bind(null, semana, f.cuadrilla_id)} boton="Cerrar semana" claseBoton="boton"
          confirmar={`¿Cerrar la semana de ${f.nombre} por ${bs(f.total)}? El detalle por camión queda congelado; los cambios posteriores pasan a la semana siguiente.`}><></></FormularioAccion>
      );
    }
    if (estado === 'cerrada') {
      return f.puede_aprobar ? (
        <FormularioAccion accion={aprobarEstiba.bind(null, semana, f.cuadrilla_id)} boton="Aprobar" claseBoton="boton"
          confirmar={`¿Aprobar ${bs(f.total)} para ${f.nombre}?`}><></></FormularioAccion>
      ) : <small className="motivo-paso">Falta aprobar: gerencia o administrador, no quien cerró</small>;
    }
    if (estado === 'aprobada') return <Link className="boton" href={`/almacen/estiba/pagar?semana=${semana}&cuadrilla=${f.cuadrilla_id}`}>Registrar pago</Link>;
    return <Link className="boton secundario" href={`/almacen/estiba/recibo?semana=${semana}&cuadrilla=${f.cuadrilla_id}`}>Ver recibo</Link>;
  };

  /** Tarjeta de una cuadrilla externa: cabecera con monto y siguiente paso; el detalle se abre a pedido. */
  const tarjetaCuadrilla = (f: CuadrillaLiquidacion) => {
    const estado = estadoDe(f);
    const abierta = estado === 'abierta';
    const anticipos = anticiposVigentes(f.anticipos);
    const descuentos = Number(f.anticipos_bs ?? 0);
    const movimientos = (f.ajustes?.length ?? 0) + (f.diferencias?.length ?? 0) + (f.anticipos?.length ?? 0);
    return (
      <article key={f.cuadrilla_id} className={`cuadrilla-semana ${estado}${ve ? ' con-paso' : ''}`}>
        <details className="detalle-cuadrilla-semana">
          <summary className="cabeza-cuadrilla-semana" aria-label={`${f.nombre}: ver camiones${ve && movimientos ? ` y ${plural(movimientos, 'movimiento', 'movimientos')}` : ''}`}>
            <div className="nombre-cuadrilla-semana">
              <strong>{f.nombre}</strong>
              <span>Jefe: {f.jefe} · {plural(f.camiones, 'camión', 'camiones')} · {textoUnidades(f.unidades)}
                {ve && descuentos > 0 ? ` · menos ${anticipos.length === 1 ? 'anticipo' : 'anticipos'} ${bs(descuentos)}` : ''}</span>
              {ve && Number(f.saldo ?? 0) < 0 && (
                <span className="saldo-cuadrilla-semana">Saldo en contra {bs(-Number(f.saldo))}{f.saldo_llevado ? ': ya pasó a la semana siguiente.' : ': se descuenta la próxima semana.'}</span>
              )}
            </div>
            <span className={`etiqueta-estiba ${estado}`}>{estado === 'pagada' ? '✓ ' : ''}{abierta && !terminada ? 'En curso' : TEXTO_ESTADO[estado]}</span>
            {ve && (
              <div className="monto-cuadrilla-semana">
                <small>{estado === 'pagada' ? 'Pagado' : 'A pagar'}</small>
                <strong>{f.sin_tarifa && abierta ? <span className="texto-alerta">Falta tarifa</span> : bs(f.total)}</strong>
              </div>
            )}
            {ve && <span className="hueco-paso" aria-hidden="true" />}
            <span className="flecha-cuadrilla-semana" aria-hidden="true" />
          </summary>
          <div className="cuerpo-cuadrilla-semana">
            {f.congelada && f.cerrada_en && (
              <p className="congelado-estiba">Cerrada {horaCorta(f.cerrada_en)}{f.cerrada_por ? ` por ${f.cerrada_por}` : ''}
                {f.aprobada_en ? ` · aprobada ${horaCorta(f.aprobada_en)}${f.aprobada_por ? ` por ${f.aprobada_por}` : ''}` : ''}</p>
            )}
            {f.detalle.length > 0 && listaCamiones(f)}
            {ve && Number(f.cambios_despues ?? 0) !== 0 && (
              <p className="nota-estimado">Cambios después del cierre: {signo(Number(f.cambios_despues))}. Se suman a la próxima semana de {f.nombre}.</p>
            )}
            {ve && (movimientos > 0 || Number(f.saldo_anterior ?? 0) < 0) && (
              <ul className="movimientos-cuadrilla-semana">
                {(f.ajustes ?? []).map((a) => (
                  <li key={a.id}>
                    <span>{textoAjuste(a)}</span>
                    <strong className={a.monto > 0 ? 'texto-ok' : 'texto-descuento'}>{signo(Number(a.monto))}</strong>
                    {abierta && (
                      <FormularioAccion accion={quitarAjusteEstiba.bind(null, a.id)} boton="Quitar" claseBoton="boton boton-chico secundario"
                        confirmar="¿Quitar este ajuste?"><></></FormularioAccion>
                    )}
                  </li>
                ))}
                {(f.diferencias ?? []).map((d, i) => (
                  <li key={`d${i}`}>
                    <span>Diferencia de la semana del {textoSemana(d.semana_origen)} · {d.placa ?? 'Camión'}{d.mision ? ` · ${d.mision}` : ''}</span>
                    <strong className={d.monto > 0 ? 'texto-ok' : 'texto-descuento'}>{signo(Number(d.monto))}</strong>
                  </li>
                ))}
                {Number(f.saldo_anterior ?? 0) < 0 && (
                  <li><span>Saldo en contra de semanas anteriores</span><strong className="texto-descuento">{signo(Number(f.saldo_anterior))}</strong></li>
                )}
                {(f.anticipos ?? []).map((a) => (
                  <li key={a.id} className={a.anulado_en ? 'anulado' : undefined}>
                    <span>Anticipo <Link href={`/almacen/estiba/anticipo/recibo?id=${a.id}`}>{a.numero}</Link> · {textoFecha(a.fecha)} · {TEXTO_MEDIO[a.medio]} · recibió {a.recibio}
                      {a.supera_tope && !a.anulado_en && <span className="etiqueta etiqueta-tope">Sobre el tope</span>}
                      {a.anulado_en && <small className="detalle-celda">Anulado {horaCorta(a.anulado_en)}{a.anulado_por ? ` por ${a.anulado_por}` : ''}: {a.motivo_anulacion}</small>}</span>
                    <strong className={a.anulado_en ? undefined : 'texto-descuento'}>{a.anulado_en ? bs(Number(a.monto)) : signo(-Number(a.monto))}</strong>
                    {abierta && !a.anulado_en && permisos.esAdmin && (
                      <details className="accion-plegada">
                        <summary>Anular</summary>
                        <FormularioAccion accion={anularAnticipoEstiba.bind(null, a.id)} boton="Anular anticipo" claseBoton="boton boton-chico secundario" clase="form-ajuste"
                          confirmar={`¿Anular el anticipo ${a.numero} de ${bs(Number(a.monto))}? Ya no se descontará.`}>
                          <label>Motivo <Req /><input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. se registró dos veces" /></label>
                        </FormularioAccion>
                      </details>
                    )}
                  </li>
                ))}
              </ul>
            )}
            {ve && f.pago && (
              <p className="pago-registrado">Pago {f.pago.numero ?? ''} · {bs(f.pago.total)}{f.pago.medio ? ` · ${TEXTO_MEDIO[f.pago.medio]}` : ''}{f.pago.referencia ? ` N.º ${f.pago.referencia}` : ''}
                {f.pago.fecha_pago ? ` · ${textoFecha(f.pago.fecha_pago)}` : ''}{f.pago.recibio ? ` · recibió ${f.pago.recibio}` : ''}
                {f.pago.comprobante && <> · <a href={`/almacen/estiba/comprobante/${f.pago.id}`} target="_blank" rel="noreferrer">Comprobante</a></>}</p>
            )}
            {ve && (f.anulados ?? []).map((a) => (
              <p key={a.id} className="pago-anulado">Pago {a.numero ?? ''} de {bs(a.total)} anulado {horaCorta(a.anulado_en)}{a.anulado_por ? ` por ${a.anulado_por}` : ''}: {a.motivo}</p>
            ))}
            {ve && (
              <div className="acciones-cuadrilla-semana no-imprimir">
                {abierta && semana <= hoy && (
                  <Link className="boton boton-chico boton-anticipo" href={`/almacen/estiba/anticipo?semana=${semana}&cuadrilla=${f.cuadrilla_id}`}>+ Anticipo</Link>
                )}
                {abierta && (
                  <details className="accion-plegada">
                    <summary className="boton boton-chico secundario">+ Descuento o extra</summary>
                    <FormularioAccion accion={agregarAjusteEstiba.bind(null, semana, f.cuadrilla_id)} boton="Guardar" cancelar clase="form-ajuste">
                      <div className="rejilla rejilla-3">
                        <label>Tipo <Req />
                          <select name="tipo" required defaultValue="sacos_rotos">
                            {TIPOS_AJUSTE.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
                          </select>
                        </label>
                        <label>Monto (Bs) <Req /><input name="monto" inputMode="decimal" required placeholder="Ej. 50" autoComplete="off" /></label>
                        <label>Motivo <Req /><input name="motivo" required minLength={3} maxLength={200} placeholder="Ej. 4 sacos rotos en la carga del lunes" /></label>
                      </div>
                      <p className="ayuda-campo">Sacos rotos, faltante y multa restan; el extra suma. En «Otro», con «-» resta.</p>
                    </FormularioAccion>
                  </details>
                )}
                {(estado === 'cerrada' || estado === 'aprobada') && (
                  <details className="accion-plegada">
                    <summary className="boton boton-chico secundario">Reabrir semana</summary>
                    <FormularioAccion accion={reabrirEstiba.bind(null, semana, f.cuadrilla_id)} boton="Reabrir" cancelar clase="form-ajuste">
                      <label>Motivo para reabrir <Req /><input name="motivo" required minLength={5} maxLength={200} placeholder="Ej. faltaba un camión, conteo corregido" /></label>
                      <p className="ayuda-campo">Vuelve a calcularse en vivo y habrá que cerrarla y aprobarla otra vez.</p>
                    </FormularioAccion>
                  </details>
                )}
                {f.pago && permisos.esAdmin && (
                  <details className="accion-plegada">
                    <summary className="boton boton-chico secundario">Anular pago</summary>
                    <FormularioAccion accion={anularPagoEstiba.bind(null, f.pago.id)} boton="Anular pago" cancelar clase="form-ajuste"
                      confirmar={`¿Anular el pago ${f.pago.numero ?? ''} de ${bs(f.pago.total)}? La semana vuelve a «Aprobada».`}>
                      <label>Motivo de la anulación <Req /><input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. se registró con el carnet equivocado" /></label>
                      <p className="ayuda-campo">Solo el administrador. El pago queda en el historial como anulado; luego se registra de nuevo.</p>
                    </FormularioAccion>
                  </details>
                )}
                <Link className="enlace-historial" href={`/almacen/estiba/cuadrilla/${f.cuadrilla_id}`}>Ver historial de la cuadrilla</Link>
              </div>
            )}
          </div>
        </details>
        {ve && <div className="paso-cuadrilla-semana">{siguientePaso(f)}</div>}
      </article>
    );
  };

  // «Para hacer»: solo lo pendiente, en palabras del operador.
  const pendientes: { clave: string; titulo: string; detalle?: string; accion?: ReactNode }[] = [];
  if (sinCuadrilla.length > 0) {
    pendientes.push({
      clave: 'sin-cuadrilla',
      titulo: `${plural(sinCuadrilla.length, 'camión cargado no tiene', 'camiones cargados no tienen')} cuadrilla`,
      detalle: `${sinCuadrilla.map((c) => c.placa ?? 'Camión').join(', ')} · ${textoUnidades(r.unidadesSinCuadrilla)}. Sin cuadrilla no se pueden pagar.`,
    });
  }
  if (ve && sinTarifa) {
    pendientes.push({ clave: 'tarifa', titulo: 'Falta una tarifa de esta semana', detalle: permisos.esAdmin ? 'Cárguela en la pestaña «Tarifas y trabajos» antes de pagar.' : 'El administrador debe cargarla antes de pagar.' });
  }
  if (ve && porCerrar.length > 0) {
    pendientes.push({ clave: 'cerrar', titulo: `${plural(porCerrar.length, 'cuadrilla lista', 'cuadrillas listas')} para cerrar`, detalle: 'Use «Cerrar semana» en cada cuadrilla.' });
  }
  if (ve && r.porAprobar > 0) {
    pendientes.push({ clave: 'aprobar', titulo: `${plural(r.porAprobar, 'cuadrilla espera', 'cuadrillas esperan')} aprobación`, detalle: 'Aprueba gerencia o el administrador, no quien cerró.' });
  }
  if (ve && r.listas > 0) {
    pendientes.push({ clave: 'pagar', titulo: `${plural(r.listas, 'cuadrilla lista', 'cuadrillas listas')} para pagar`, detalle: 'Use «Registrar pago» en cada cuadrilla.' });
  }
  if (ve && cambiosDespues.length > 0) {
    pendientes.push({
      clave: 'cambios',
      titulo: 'Hubo cambios después de cerrar',
      detalle: `${cambiosDespues.map((f) => `${f.nombre}: ${signo(Number(f.cambios_despues))}`).join(' · ')}. Pasan solos a la semana siguiente.`,
    });
  }
  const notaSemana = enCurso
    ? `La semana termina el domingo ${dia(sumarDias(semana, 6))}. Desde el lunes ${dia(sumarDias(semana, 7))} se cierra y se paga.`
    : semana > hoy ? 'Esta semana todavía no empezó.' : null;

  return (
    <section className="pagina-almacen pagina-estiba">
      <div className="cabecera-estiba">
        <div>
          <nav className="migas-ficha" aria-label="Ruta"><Link href="/almacen">Almacén</Link><span aria-hidden="true">›</span><span>Estiba</span></nav>
          <h1>Estiba</h1>
          <p>Lo que se paga a las cuadrillas por cargar camiones, semana por semana.
            {!ve && ' Los montos los ven gerencia y el administrador.'}</p>
        </div>
        <div className="acciones-estiba no-imprimir">
          {vista === 'semana' && (
            <nav className="selector-semana" aria-label="Semana">
              <Link href={url('semana', sumarDias(semana, -7))} aria-label="Semana anterior">‹</Link>
              <strong>{textoSemana(semana)}{enCurso ? ' · esta semana' : ''}</strong>
              {sumarDias(semana, 7) <= hoy
                ? <Link href={url('semana', sumarDias(semana, 7))} aria-label="Semana siguiente">›</Link>
                : <span aria-hidden="true" className="inactivo">›</span>}
            </nav>
          )}
          {ve && vista === 'semana' && <a className="boton secundario" href={`/almacen/estiba/exportar?semana=${semana}`}>Excel</a>}
        </div>
      </div>

      <nav className="pestanas pestanas-estiba no-imprimir" aria-label="Secciones de estiba">
        <Link href={url('semana')} className={vista === 'semana' ? 'activa' : undefined} aria-current={vista === 'semana' ? 'page' : undefined}>Semana</Link>
        <Link href={url('cuadrillas')} className={vista === 'cuadrillas' ? 'activa' : undefined} aria-current={vista === 'cuadrillas' ? 'page' : undefined}>Cuadrillas</Link>
        <Link href={url('tarifas')} className={vista === 'tarifas' ? 'activa' : undefined} aria-current={vista === 'tarifas' ? 'page' : undefined}>Tarifas y trabajos</Link>
      </nav>

      {vista === 'semana' && (error ? <p className="mensaje-error">No se pudo armar la liquidación: {error.message}</p> : (
        <>
          {(pendientes.length > 0 || notaSemana) && (
            <section className={`para-hacer-estiba${pendientes.length ? '' : ' al-dia'}`} aria-labelledby="titulo-para-hacer">
              <h2 id="titulo-para-hacer">{pendientes.length ? 'Para hacer' : 'Todo al día'}</h2>
              {pendientes.map((p) => (
                <div key={p.clave} className="pendiente-estiba">
                  <span className="icono-pendiente" aria-hidden="true">⚠</span>
                  <div><strong>{p.titulo}</strong>{p.detalle && <small>{p.detalle}</small>}</div>
                  {p.clave === 'sin-cuadrilla' && (edita && activas.length > 0 ? (
                    <details className="elegir-cuadrilla">
                      <summary className="boton dorado">Elegir cuadrilla</summary>
                      <FormularioAccion accion={asignarCuadrillaVarios} boton={sinCuadrilla.length === 1 ? 'Asignar' : 'Asignar a los marcados'} cancelar clase="form-cuadrilla-lote">
                        <ul className="lista-sin-cuadrilla">
                          {sinCuadrilla.map((c) => (
                            <li key={c.asignacion_id}>
                              <label className="casilla casilla-camion">
                                <input type="checkbox" name="camion" value={c.asignacion_id} defaultChecked />
                                <span><strong>{c.placa ?? 'Camión'} · {c.mision}</strong>
                                  <span className="detalle">Cerrado {horaCorta(c.fin_carga)} · {textoUnidades(c.unidades)}</span></span>
                              </label>
                            </li>
                          ))}
                        </ul>
                        <label>Cuadrilla <Req />
                          <select name="cuadrilla" required defaultValue="">
                            <option value="" disabled>Elegir cuadrilla</option>
                            {activas.map((q) => <option key={q.id} value={q.id}>{q.nombre} ({q.jefe})</option>)}
                          </select>
                        </label>
                      </FormularioAccion>
                    </details>
                  ) : edita ? <Link className="boton dorado" href={url('cuadrillas')}>Registrar cuadrilla</Link> : null)}
                </div>
              ))}
              {notaSemana && <p className="nota-semana-estiba"><span aria-hidden="true">📅</span> {notaSemana}</p>}
            </section>
          )}

          <div className="cifras-estiba">
            {ve && (
              <div className="cifra-estiba principal"><span>{terminada ? 'A pagar' : 'A pagar esta semana'}</span><strong>{bs(r.porPagar)}</strong>
                <small>{[
                  `${plural(r.externas - r.pagadas, 'cuadrilla sin pagar', 'cuadrillas sin pagar')}`,
                  r.pagado ? `${bs(r.pagado)} ya pagados` : '',
                  enCurso ? 'todavía puede subir' : '',
                ].filter(Boolean).join(' · ')}</small></div>
            )}
            <div className="cifra-estiba"><span>Cargado</span><strong>{plural(r.camiones, 'camión', 'camiones')}</strong>
              <small>{textoUnidades(r.unidades)}</small></div>
            <div className={`cifra-estiba${sinCuadrilla.length ? ' aviso' : ''}`}><span>Sin cuadrilla</span>
              <strong>{plural(sinCuadrilla.length, 'camión', 'camiones')}</strong>
              <small>{sinCuadrilla.length ? `Elija la cuadrilla arriba${ve && r.estimadoSinCuadrilla != null ? ` · ≈ ${bs(r.estimadoSinCuadrilla)}` : ''}` : 'Todos con cuadrilla'}</small></div>
          </div>

          <section className="cuadrillas-semana" aria-labelledby="titulo-cuadrillas-semana">
            <header className="cabeza-cuadrillas-semana">
              <h2 id="titulo-cuadrillas-semana">Cuadrillas de esta semana</h2>
              {externas.length > 0 && <span>Toque una cuadrilla para ver sus camiones</span>}
            </header>
            {filas.length === 0 && <p className="vacio-estiba">Ningún camión cargado por una cuadrilla esta semana.</p>}
            {externas.map(tarjetaCuadrilla)}
            {planta.map((f) => (
              <details key={f.cuadrilla_id} className="linea-planta">
                <summary><span>{f.nombre} (planta, no cobra estiba) · {plural(f.camiones, 'camión', 'camiones')} · {textoUnidades(f.unidades)}</span><span className="accion-linea">Ver camiones</span></summary>
                {listaCamiones(f)}
              </details>
            ))}
            {ve && liq?.tarifa_cambia && (
              <p className="nota-estimado">Una tarifa cambió a mitad de semana: cada camión se paga con la tarifa del día de su cierre de carga.</p>
            )}
            {ve && semana <= hoy && (
              <p className="nota-estimado no-imprimir">¿Anticipo a una cuadrilla que todavía no cargó esta semana? <Link href={`/almacen/estiba/anticipo?semana=${semana}`}>Registrar anticipo</Link></p>
            )}
          </section>
        </>
      ))}

      {vista === 'tarifas' && (
        <div className="rejilla-config-estiba">
          {ve && (
            <section className="tarjeta-estiba" aria-labelledby="titulo-tarifas">
              <header className="cabeza-tarjeta-estiba"><h2 id="titulo-tarifas">Tarifas</h2><span>Vigentes hoy</span></header>
              <dl className="lista-tarifas">
                {PRESENTACIONES_ESTIBA.map((p) => <div key={p.id}><dt>{p.nombre}</dt><dd>{tarifas[p.id] != null ? bs(tarifas[p.id]) : <span className="detalle">Sin tarifa</span>}</dd></div>)}
                {trabajos.filter((t) => t.activo).map((t) => (
                  <div key={t.id}><dt>{t.nombre} <span className="detalle">({TEXTO_UNIDAD_TRABAJO[t.unidad]})</span></dt>
                    <dd>{precioTrabajo(t) != null ? bs(precioTrabajo(t)) : <span className="detalle">Sin precio</span>}</dd></div>
                ))}
              </dl>
              <p className="ayuda-campo">Cada camión se paga con la tarifa vigente el día de su cierre de carga.</p>
              {permisos.esAdmin && (
                <details className="agregar no-imprimir">
                  <summary>Cambiar una tarifa</summary>
                  <FormularioAccion accion={fijarTarifaDesde} boton="Guardar tarifa" cancelar clase="form-ajuste">
                    <label>Presentación o trabajo <Req />
                      <select name="que" required defaultValue="">
                        <option value="" disabled>Elegir</option>
                        <optgroup label="Por presentación">
                          {PRESENTACIONES_ESTIBA.map((p) => <option key={p.id} value={p.id}>{p.nombre} ({p.tarifa})</option>)}
                        </optgroup>
                        {trabajos.some((t) => t.activo) && (
                          <optgroup label="Trabajos adicionales">
                            {trabajos.filter((t) => t.activo).map((t) => <option key={t.id} value={`t:${t.id}`}>{t.nombre} (Bs {TEXTO_UNIDAD_TRABAJO[t.unidad]})</option>)}
                          </optgroup>
                        )}
                      </select>
                    </label>
                    <div className="rejilla rejilla-2">
                      <label>Monto (Bs) <Req /><input name="monto" inputMode="decimal" required placeholder="Ej. 0,70" autoComplete="off" /></label>
                      <label>Vigente desde <Req /><input name="desde" type="date" required defaultValue={hoy}
                        min={ultimoDiaPagado ? sumarDias(ultimoDiaPagado, 1) : undefined} /></label>
                    </div>
                    <p className="ayuda-campo">Puede ser una fecha pasada (corrige camiones aún no pagados) o futura (rige desde ese día).
                      {ultimoDiaPagado ? ` Ya está pagado hasta el ${textoFecha(ultimoDiaPagado)}: la tarifa nueva rige desde el día siguiente o después.` : ''}</p>
                  </FormularioAccion>
                </details>
              )}
              {historial.length > 0 && (
                <details className="agregar no-imprimir">
                  <summary>Historial de tarifas ({historial.length})</summary>
                  <ul className="lista-simple historial-tarifas">
                    {historial.map((v) => {
                      const usada = ultimoDiaPagado != null && v.vigente_desde <= ultimoDiaPagado;
                      return (
                        <li key={v.id}>
                          <span><strong>{nombreTarifa(v)}</strong> · {bs(v.monto_bs)} <span className="detalle">{unidadTarifa(v).replace('Bs ', '')}</span>
                            <span className="detalle"> · desde {textoFecha(v.vigente_desde)}{v.vigente_desde > hoy ? ' (próxima)' : ''}{usada ? ' · usada en semanas pagadas' : ''}</span></span>
                          {permisos.esAdmin && !usada && (
                            <FormularioAccion accion={quitarTarifaEstiba.bind(null, v.id)} boton="Quitar" claseBoton="boton boton-chico secundario"
                              confirmar={`¿Quitar la tarifa de ${nombreTarifa(v)} desde el ${textoFecha(v.vigente_desde)}? Vuelve a regir la anterior.`}><></></FormularioAccion>
                          )}
                        </li>
                      );
                    })}
                  </ul>
                </details>
              )}
              {permisos.esAdmin && (
                <div className="obligatoria-estiba">
                  <FormularioAccion accion={fijarEstibaObligatoria} boton="Guardar" claseBoton="boton boton-chico secundario" clase="form-ajuste">
                    <label className="casilla casilla-secundaria">
                      <input type="checkbox" name="obligatoria" defaultChecked={liq?.obligatoria ?? false} />
                      <span>Cuadrilla obligatoria
                        <span className="ayuda-campo">{liq?.obligatoria ? 'Hoy bloquea el cierre sin cuadrilla.' : 'Hoy es opcional: si falta, queda una alerta.'}</span></span>
                    </label>
                  </FormularioAccion>
                </div>
              )}
            </section>
          )}

          <section className="tarjeta-estiba" aria-labelledby="titulo-trabajos">
            <header className="cabeza-tarjeta-estiba"><h2 id="titulo-trabajos">Trabajos adicionales</h2></header>
            <p className="detalle">Lo que se paga aparte de la carga, como etiquetado o cosido. Almacén los marca al cerrar la carga de cada camión.</p>
            {trabajos.length === 0 ? <p className="nota-estimado">Aún no hay trabajos adicionales.</p> : (
              <ul className="lista-cuadrillas">
                {trabajos.map((t) => (
                  <li key={t.id} className={t.activo ? undefined : 'inactivo'}>
                    <div><strong>{t.nombre}</strong><span className="etiqueta">{TEXTO_UNIDAD_TRABAJO[t.unidad]}</span>{!t.activo && <span className="etiqueta">Inactivo</span>}
                      {ve && <span className="detalle">{precioTrabajo(t) != null ? `${bs(precioTrabajo(t))} ${TEXTO_UNIDAD_TRABAJO[t.unidad]}` : 'Sin precio vigente'}</span>}</div>
                    {permisos.esAdmin && (
                      <details className="agregar no-imprimir">
                        <summary>Corregir</summary>
                        <FormularioAccion accion={guardarTrabajoEstiba.bind(null, t.id)} boton="Guardar" cancelar clase="form-ajuste">
                          <label>Nombre <Req /><input name="nombre" required maxLength={60} defaultValue={t.nombre} /></label>
                          <label>Se cobra <select name="unidad" defaultValue={t.unidad}>
                            <option value="saco">Por saco</option><option value="camion">Por camión</option>
                          </select></label>
                          <label className="casilla casilla-secundaria"><input type="checkbox" name="activo" defaultChecked={t.activo} />
                            <span>Activo<span className="ayuda-campo">Un trabajo inactivo no aparece al cerrar la carga.</span></span></label>
                          <p className="ayuda-campo">El precio se cambia en «Tarifas», con su fecha.</p>
                        </FormularioAccion>
                      </details>
                    )}
                  </li>
                ))}
              </ul>
            )}
            {permisos.esAdmin && (
              <details className="agregar no-imprimir">
                <summary>Crear trabajo</summary>
                <FormularioAccion accion={guardarTrabajoEstiba.bind(null, null)} boton="Crear" cancelar clase="form-ajuste">
                  <label>Nombre <Req /><input name="nombre" required maxLength={60} placeholder="Ej. Etiquetado" /></label>
                  <label>Se cobra <Req /><select name="unidad" required defaultValue="saco">
                    <option value="saco">Por saco</option><option value="camion">Por camión</option>
                  </select></label>
                  <div className="rejilla rejilla-2">
                    <label>Precio (Bs) <input name="precio" inputMode="decimal" placeholder="Ej. 0,20" autoComplete="off" /></label>
                    <label>Vigente desde <input name="desde" type="date" defaultValue={hoy} min={ultimoDiaPagado ? sumarDias(ultimoDiaPagado, 1) : undefined} /></label>
                  </div>
                </FormularioAccion>
              </details>
            )}
          </section>
        </div>
      )}

      {vista === 'cuadrillas' && (
        <section className="tarjeta-estiba tarjeta-cuadrillas-estiba" aria-labelledby="titulo-cuadrillas">
          <header className="cabeza-tarjeta-estiba"><h2 id="titulo-cuadrillas">Cuadrillas ({activas.length} {activas.length === 1 ? 'activa' : 'activas'})</h2></header>
          <p className="detalle">Cada cuadrilla con su jefe, que es a quien se paga. Hasta dos por camión (relevo); las de planta no cobran estiba.</p>
          {cuadrillas.length === 0 ? <p className="nota-estimado">Aún no hay cuadrillas registradas.</p> : (
            <ul className="lista-cuadrillas">
              {cuadrillas.map((q) => (
                <li key={q.id} className={q.activa ? undefined : 'inactivo'}>
                  <div><strong>{ve ? <Link href={`/almacen/estiba/cuadrilla/${q.id}`}>{q.nombre}</Link> : q.nombre}</strong><span className={`etiqueta${q.tipo === 'planta' ? ' etiqueta-planta' : ''}`}>{TEXTO_TIPO[q.tipo]}</span>{!q.activa && <span className="etiqueta">Inactiva</span>}
                    <span className="detalle">Jefe: {q.jefe}{q.telefono ? ` · ${q.telefono}` : ''}</span></div>
                  {edita && (
                    <details className="agregar no-imprimir">
                      <summary>Corregir</summary>
                      <FormularioAccion accion={guardarCuadrilla.bind(null, q.id)} boton="Guardar" cancelar clase="form-ajuste">
                        <label>Nombre <Req /><input name="nombre" required maxLength={80} defaultValue={q.nombre} /></label>
                        <label>Jefe <Req /><input name="jefe" required maxLength={80} defaultValue={q.jefe} /></label>
                        <label>Teléfono <input name="telefono" inputMode="tel" maxLength={20} defaultValue={q.telefono ?? ''} /></label>
                        {ve ? (
                          <label>Tipo <select name="tipo" defaultValue={q.tipo}>
                            <option value="externa">Externa (cobra por saco)</option><option value="planta">Planta (personal propio, no cobra)</option>
                          </select><span className="ayuda-campo">Rige desde hoy: lo cargado antes conserva el tipo que tenía.</span></label>
                        ) : (
                          <p className="detalle">Tipo: {TEXTO_TIPO[q.tipo]}. Solo gerencia o el administrador lo cambian, porque cambia lo que se paga.
                            <input type="hidden" name="tipo" value={q.tipo} /></p>
                        )}
                        <label className="casilla casilla-secundaria"><input type="checkbox" name="activa" defaultChecked={q.activa} />
                          <span>Activa<span className="ayuda-campo">Una cuadrilla inactiva no aparece al cerrar la carga.</span></span></label>
                      </FormularioAccion>
                    </details>
                  )}
                </li>
              ))}
            </ul>
          )}
          {edita && (
            <details className="agregar no-imprimir" open={cuadrillas.length === 0}>
              <summary>Registrar cuadrilla</summary>
              <FormularioAccion accion={guardarCuadrilla.bind(null, null)} boton="Registrar" cancelar clase="form-ajuste">
                <label>Nombre <Req /><input name="nombre" required maxLength={80} placeholder="Ej. Cuadrilla Mamani" /></label>
                <label>Jefe <Req /><input name="jefe" required maxLength={80} placeholder="Ej. Pedro Mamani" /></label>
                <label>Teléfono <input name="telefono" inputMode="tel" maxLength={20} placeholder="Ej. 70012345" /></label>
                <label>Tipo <select name="tipo" defaultValue="externa">
                  <option value="externa">Externa (cobra por saco)</option><option value="planta">Planta (personal propio, no cobra)</option>
                </select></label>
              </FormularioAccion>
            </details>
          )}
        </section>
      )}
    </section>
  );
}
