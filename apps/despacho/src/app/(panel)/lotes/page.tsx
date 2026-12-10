import Link from 'next/link';
import { minutosSinPrueba } from '@/lib/calidad';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarBloqueoLotes } from './acciones';
import PestanasLotes from './PestanasLotes';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import type { FilaLote } from '@/lib/lotesServidor';
import { buscarDestinos } from '@/lib/lotesServidor';
import {
  agruparDestinos, agruparPorProducto, calibreDe, coincideLote, haceTexto, normalizarBusqueda, resumenMovimientos, textoCargaNeta, textoMovimiento, textoOrigen, textoSubtotal,
  type MovimientoInventario, type TurnoOrigen,
} from '@/lib/inventarioLotes';
import { formatoKg, nombrePresentacion } from '@/lib/lotes';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import {
  ajustesNetoKg, inicioDiaBolivia, numResumen, rangoPeriodo, resumenPorProducto, salidaNetaKg, ingresosKg, type CifrasResumen, type MovResumen,
} from '@/lib/resumenProductoLotes';
import {
  AVISO_VENCIMIENTO_DIAS, claseEstadoLote, coberturaPrograma, mapaBase, nombreEstadoLote, ordenarFefo, resumenInventario, saldoTexto, situacionVencimiento,
  MOTIVOS_AJUSTE, TIPOS_MOVIMIENTO, toneladas, type LoteProducido,
} from '@/lib/lotesProducidos';

const sumarDiasIso = (d: string, n: number) => {
  const f = new Date(`${d}T12:00:00Z`);
  f.setUTCDate(f.getUTCDate() + n);
  return f.toISOString().slice(0, 10);
};

export const dynamic = 'force-dynamic';

const VISTAS = {
  disponibles: 'Con saldo',
  liberados: 'Liberados',
  en_proceso: 'En producción o análisis',
  retenidos: 'Retenidos',
  por_vencer: 'Por vencer',
  agotados: 'Agotados',
} as const;
type Vista = keyof typeof VISTAS;

const fecha = (d: string | null) => (d ? `${d.slice(8)}/${d.slice(5, 7)}/${d.slice(0, 4)}` : '—');

/** «03/12» a partir de «2026-12-03». */
const fechaCorta = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}`;

type LoteFila = LoteProducido & { turno_id: string | null; producto: { nombre: string; clase_tamano: string | null } | null; turno: TurnoOrigen | null };

/** Inventario de lotes producidos (Fase B1, renovado en L3) y búsqueda de a dónde fue un lote. */
export default async function PaginaLotes({ searchParams }: { searchParams: Promise<{ q?: string; ver?: string; producto?: string }> }) {
  const { q: qTexto = '', ver: verTexto, producto } = await searchParams;
  const q = qTexto.trim();
  const ver: Vista = verTexto && verTexto in VISTAS ? (verTexto as Vista) : 'disponibles';
  const supabase = await crearClienteServidor();
  const hasta = sumarDiasIso(hoyBolivia(), 7);
  const [{ data: permisos }, { data: filas, error }, { data: productos }, { data: config }, { data: pruebasRf }, { data: envios }, { data: cfgBloqueo }, { data: familias }, { data: historicos }, { data: movsSemana }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lotes_producidos')
      .select('id, producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen, unidades_producidas, kg_producidos, saldo_unidades, saldo_kg, observaciones, creado_en, turno_id, producto:productos(nombre, clase_tamano), turno:turnos_planta(fecha, turno:turnos_plantilla(nombre), linea:lineas_planta(nombre))').eq('clase', 'terminado')
      .order('fecha_produccion', { ascending: false }).limit(2000),
    supabase.from('productos').select('id, nombre, control_rojo_fenol, intervalo_rojo_fenol_min').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_aviso_vencimiento_dias').maybeSingle(),
    supabase.from('pruebas_rojo_fenol').select('lote_id, creado_en, lote:lotes_producidos!inner(estado)')
      .eq('lote.estado', 'en_produccion').order('creado_en', { ascending: false }).limit(2000),
    // B3: envíos del Programa que se cargan en los próximos 7 días, con lo ya cargado.
    supabase.from('programa_envios')
      .select('id, toneladas, fecha_carga_planificada, pedido:pedidos!inner(producto_id, entrega_hasta), misiones(etapa, asignaciones(tramo, kg_lotes, etapa))')
      .in('estado', ['pendiente', 'en_curso']).or(`fecha_carga_planificada.lte.${hasta},fecha_carga_planificada.is.null`).limit(500),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_bloquear_no_liberado').maybeSingle(),
    // Plan de producción P0: las variantes (Soya en grano C-1) cuentan para su producto base.
    supabase.from('productos').select('id, producto_base_id'),
    // L3: cargas anteriores al módulo, con código escrito a mano y sin lote del inventario.
    supabase.from('cargas_lote').select('lote').is('lote_producido_id', null).limit(200),
    // Movimientos de esta semana (lunes a hoy) por producto, para la cabecera de cada grupo.
    supabase.from('movimientos_lote')
      .select('lote_id, tipo, kg, unidades, creado_en, lote:lotes_producidos!movimientos_lote_lote_id_fkey!inner(producto_id, presentacion)')
      .eq('lote.clase', 'terminado').gte('creado_en', inicioDiaBolivia(rangoPeriodo('semana', hoyBolivia()).desde)).limit(5000),
  ]);
  // Última prueba de rojo fenol por lote en producción, para avisar si pasó el intervalo (B2).
  const ultimaPrueba = new Map<string, string>();
  for (const p of (pruebasRf ?? []) as { lote_id: string; creado_en: string }[]) if (!ultimaPrueba.has(p.lote_id)) ultimaPrueba.set(p.lote_id, p.creado_en);
  const intervaloRf = new Map((productos ?? []).filter((p) => p.control_rojo_fenol).map((p) => [p.id, Number(p.intervalo_rojo_fenol_min) || 120]));
  const faltaRojoFenol = (l: Pick<LoteProducido, 'id' | 'producto_id' | 'estado' | 'creado_en'>) => {
    const intervalo = intervaloRf.get(l.producto_id);
    return intervalo != null && l.estado === 'en_produccion' && minutosSinPrueba(ultimaPrueba.get(l.id) ?? null, l.creado_en) > intervalo;
  };
  const aviso = Number(config?.valor) > 0 ? Number(config?.valor) : AVISO_VENCIMIENTO_DIAS;
  const hoy = hoyBolivia();
  const todos = ((filas ?? []) as unknown as LoteFila[]).filter((l) => !producto || l.producto_id === producto || (familias ?? []).some((f) => f.id === l.producto_id && f.producto_base_id === producto));
  const baseDe = mapaBase((familias ?? []) as { id: string; producto_base_id: string | null }[]);
  type EnvioProg = { toneladas: number; fecha_carga_planificada: string | null; pedido: { producto_id: string | null; entrega_hasta: string | null } | null;
    misiones: { etapa: string; asignaciones: { tramo: number | null; kg_lotes: number | null; etapa: string }[] }[] };
  // Pendiente de cargar = toneladas del envío − kg de lotes ya subidos a sus camiones de fábrica.
  const demanda = ((envios ?? []) as unknown as EnvioProg[]).map((e) => {
    const cargado = e.misiones.filter((m) => m.etapa !== 'cancelado').flatMap((m) => m.asignaciones)
      .filter((a) => (a.tramo ?? 1) === 1 && a.etapa !== 'cancelado').reduce((t, a) => t + Number(a.kg_lotes ?? 0), 0);
    return {
      producto_id: e.pedido?.producto_id ?? null, kg: Math.max(0, Number(e.toneladas) * 1000 - cargado),
      fecha: e.fecha_carga_planificada, hasta: e.pedido?.entrega_hasta ?? null,
    };
  });
  const cobertura = coberturaPrograma(demanda, (filas ?? []) as unknown as LoteProducido[], hoy, baseDe)
    .filter((c) => !producto || c.producto_id === baseDe(producto));
  const nombreProducto = (id: string) => (productos ?? []).find((p) => p.id === id)?.nombre ?? 'Producto';
  const bloqueo = (cfgBloqueo as { valor: unknown } | null)?.valor === true;
  const conSaldo = todos.filter((l) => Number(l.saldo_kg) > 0);
  const filtro: Record<Vista, (l: LoteProducido) => boolean> = {
    disponibles: (l) => Number(l.saldo_kg) > 0,
    liberados: (l) => Number(l.saldo_kg) > 0 && l.estado === 'liberado',
    en_proceso: (l) => Number(l.saldo_kg) > 0 && (l.estado === 'en_produccion' || l.estado === 'en_analisis'),
    retenidos: (l) => Number(l.saldo_kg) > 0 && l.estado === 'retenido',
    por_vencer: (l) => Number(l.saldo_kg) > 0 && ['por_vencer', 'vencido'].includes(situacionVencimiento(l.vence, hoy, aviso)?.tipo ?? ''),
    agotados: (l) => Number(l.saldo_kg) <= 0,
  };
  // L3: el buscador de arriba filtra la tabla por número de lote, o por los lotes que fueron al cliente o placa buscados.
  const destinos = q.length >= 2 ? await buscarDestinos(q) : { filas: [] as FilaLote[], error: null, por: 'lote' as const };
  const codigosDestino = new Set(destinos.filas.map((f) => f.lote.toUpperCase()));
  const buscados = q ? todos.filter((l) => coincideLote(l.codigo, q, codigosDestino)) : todos;
  const cuenta = (v: Vista) => buscados.filter(filtro[v]).length;
  const kgDe = (v: Vista) => buscados.filter(filtro[v]).reduce((t, l) => t + Number(l.saldo_kg), 0);
  const visibles = ver === 'agotados' ? buscados.filter(filtro.agotados) : ordenarFefo(buscados.filter(filtro[ver]));
  const grupos = agruparPorProducto(visibles);
  const semana = rangoPeriodo('semana', hoy);
  const cifrasSemana = new Map<string, CifrasResumen>();
  for (const g of resumenPorProducto((movsSemana ?? []) as unknown as MovResumen[], [], semana).grupos) cifrasSemana.set(g.id, g);
  // Último movimiento y ajustes de la semana de los lotes que se muestran.
  const ids = visibles.slice(0, 300).map((l) => l.id);
  const { data: movs } = ids.length
    ? await supabase.from('movimientos_lote')
      .select('lote_id, tipo, motivo_tipo, unidades, kg, creado_en, asignacion:asignaciones(mision:misiones(codigo))')
      .in('lote_id', ids).order('creado_en', { ascending: false }).limit(3000)
    : { data: [] };
  const ahora = Date.now();
  const ultimos = resumenMovimientos((movs ?? []) as unknown as MovimientoInventario[], ahora);
  const enlace = (cambios: Record<string, string | undefined>) => {
    const p = new URLSearchParams();
    const datos = { q: q || undefined, producto, ver: ver === 'disponibles' ? undefined : ver, ...cambios };
    for (const [k, v] of Object.entries(datos)) if (v) p.set(k, v);
    const s = p.toString();
    return s ? `/lotes?${s}` : '/lotes';
  };
  const exportar = `/lotes/inventario/exportar${producto ? `?producto=${producto}` : ''}`;

  const rb = resumenInventario(buscados, hoy, aviso);
  const sacosLiberados = buscados.filter(filtro.liberados).filter((l) => l.presentacion !== 'granel').reduce((t, l) => t + Number(l.saldo_unidades ?? 0), 0);
  /** «Esta semana: entró + 2.850 kg · salió − 8.100 kg · ajustes + 20.150 kg». */
  const textoSemana = (c: CifrasResumen | undefined) => {
    if (!c) return 'Esta semana: sin movimientos';
    const partes = [];
    if (ingresosKg(c)) partes.push(`entró ${numResumen(ingresosKg(c), true)} kg`);
    if (salidaNetaKg(c)) partes.push(`salió ${numResumen(-salidaNetaKg(c), true)} kg`);
    if (c.otrasSalidasKg) partes.push(`otras salidas ${numResumen(-c.otrasSalidasKg, true)} kg`);
    if (c.ajustes) partes.push(`ajustes ${ajustesNetoKg(c) === 0 ? '± 0' : numResumen(ajustesNetoKg(c), true)} kg`);
    return partes.length ? `Esta semana: ${partes.join(' · ')}` : 'Esta semana: sin movimientos';
  };
  const tarjetas: { vista: Vista; titulo: string; cifra: string; tono?: string; detalle: string }[] = [
    { vista: 'liberados', titulo: 'Liberado disponible', cifra: toneladas(rb.liberadoKg), tono: 'verde', detalle: `${cuenta('liberados')} ${cuenta('liberados') === 1 ? 'lote' : 'lotes'}${sacosLiberados > 0 ? ` · ${sacosLiberados.toLocaleString('es-BO')} sacos` : ''}` },
    { vista: 'en_proceso', titulo: 'En producción o análisis', cifra: toneladas(rb.enProcesoKg), detalle: `${cuenta('en_proceso')} ${cuenta('en_proceso') === 1 ? 'lote' : 'lotes'}` },
    { vista: 'retenidos', titulo: 'Retenido', cifra: toneladas(rb.retenidoKg), tono: rb.retenidoKg > 0 ? 'rojo' : undefined, detalle: cuenta('retenidos') ? `${cuenta('retenidos')} ${cuenta('retenidos') === 1 ? 'lote' : 'lotes'}` : 'ningún lote' },
    { vista: 'por_vencer', titulo: `Por vencer (${aviso} días)`, cifra: String(rb.porVencer + rb.vencidos), tono: rb.porVencer + rb.vencidos > 0 ? 'ambar' : undefined, detalle: rb.vencidos > 0 ? `${rb.vencidos} vencido${rb.vencidos === 1 ? '' : 's'}` : 'ninguno vencido' },
  ];
  const sinNave = visibles.filter((l) => l.presentacion !== 'granel' && !l.nave?.trim() && Number(l.saldo_kg) > 0).length;

  return (
    <section className="tarjeta pagina-lotes">
      <div className="almacen-cabecera">
        <div>
          <h1>Lotes</h1>
          <p>Inventario de producto terminado: saldo, calidad, vencimiento y último movimiento. Primero el que vence antes.</p>
        </div>
        <div className="acciones-lotes no-imprimir">
          <a href="#modo-lotes" className={`chip-modo-lotes${bloqueo ? ' bloqueo' : ''}`} title={bloqueo ? 'Un lote no liberado o vencido no se puede cargar.' : 'Un lote no liberado o vencido se puede cargar, pero deja una alerta en la misión.'}>
            <strong>{bloqueo ? 'Bloqueo activo' : 'Modo alerta'}</strong>
            <span>{bloqueo ? 'no se carga lo no liberado' : 'se puede cargar lo no liberado, con alerta'}</span>
          </a>
          {conSaldo.length > 0 && <a className="boton secundario" href={exportar}>Excel</a>}
          {permisos.registraLotes && <Link className="boton" href={`/lotes/nuevo${producto ? `?producto=${producto}` : ''}`}>Nuevo lote</Link>}
        </div>
      </div>

      <PestanasLotes activa="inventario" />

      <form method="get" action="/lotes" className="buscador-lotes no-imprimir" role="search">
        {ver !== 'disponibles' && <input type="hidden" name="ver" value={ver} />}
        <label className="buscador-lotes-texto"><span className="solo-lector">Buscar</span>
          <input name="q" defaultValue={q} placeholder="Buscar lote, cliente o placa · Ej. SG-0112-01" autoComplete="off" />
        </label>
        {(productos ?? []).length > 1 && (
          <label><span className="solo-lector">Producto</span>
            <select name="producto" defaultValue={producto ?? ''}>
              <option value="">Todos los productos</option>
              {(productos ?? []).map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
            </select>
          </label>
        )}
        <button className="boton">Buscar</button>
        {(q || producto) && <Link href={ver === 'disponibles' ? '/lotes' : `/lotes?ver=${ver}`} className="enlace-cancelar">Limpiar</Link>}
      </form>

      {error && <div className="mensaje-error">No se pudo leer el inventario: {error.message}</div>}

      <nav className="tarjetas-lotes" aria-label="Resumen del inventario: toque para filtrar">
        {tarjetas.map((t) => {
          const activa = ver === t.vista;
          return (
            <Link key={t.vista} href={enlace({ ver: activa ? undefined : t.vista })} className={`tarjeta-lote-filtro${activa ? ' activa' : ''}`} aria-current={activa ? 'page' : undefined}>
              <span className="tl-titulo">{t.titulo}{activa && <span className="tl-activo" aria-hidden="true">Filtro activo ✕</span>}</span>
              <strong className={t.tono ? `tl-cifra tl-${t.tono}` : 'tl-cifra'}>{t.cifra}</strong>
              <span className="tl-detalle">{t.detalle}<span className="solo-lector"> · {activa ? 'toque para ver todos' : 'toque para ver solo estos'}</span></span>
            </Link>
          );
        })}
      </nav>

      {cobertura.length > 0 && (
        <details className="programa-lotes no-imprimir">
          <summary>
            <strong>Programa de los próximos 7 días</strong>
            {cobertura.map((c) => (
              <span key={c.producto_id} className={`chip-programa ${c.faltaKg > 0 ? 'falta' : c.liberadoKg < c.programaKg ? 'justo' : 'alcanza'}`}>
                {calibreDe(nombreProducto(c.producto_id)) ?? nombreProducto(c.producto_id)}{' '}
                {c.quiebre ? `faltan ${toneladas(c.faltaKg)} desde el ${fechaCorta(c.quiebre.fecha)}` : c.programaKg === 0 ? 'solo sin fecha' : c.liberadoKg < c.programaKg ? 'alcanza si se libera' : 'alcanza'}
              </span>
            ))}
            <span className="programa-ver">Ver detalle</span>
          </summary>
          <section className="cobertura-programa" aria-label="Stock contra el Programa">
            <ul>
              {cobertura.map((c) => (
                <li key={c.producto_id} className={c.faltaKg > 0 ? 'falta' : c.liberadoKg < c.programaKg ? 'justo' : 'alcanza'}>
                  <strong>{nombreProducto(c.producto_id)}</strong>
                  <span>
                    {c.programaKg > 0 ? <>Por cargar {toneladas(c.programaKg)}{c.atrasadoKg > 0 && <> ({toneladas(c.atrasadoKg)} atrasado)</>}</> : 'Nada por cargar con fecha'}
                    {' · '}liberado {toneladas(c.liberadoKg)}{c.enProcesoKg > 0 ? ` · en proceso ${toneladas(c.enProcesoKg)}` : ''}
                    {c.sinFechaKg > 0 && <small className="sin-fecha-cobertura">Sin fecha de carga: {toneladas(c.sinFechaKg)}{c.sinFechaHasta && <> · pedido hasta el {fechaCorta(c.sinFechaHasta)}</>}</small>}
                  </span>
                  <em>{c.quiebre ? <>Faltan {toneladas(c.faltaKg)}<small>desde el {fechaCorta(c.quiebre.fecha)}</small></>
                    : c.programaKg === 0 ? 'Solo sin fecha' : c.liberadoKg < c.programaKg ? 'Alcanza si se libera lo que está en proceso' : 'Alcanza'}</em>
                </li>
              ))}
            </ul>
          </section>
        </details>
      )}

      <p className="vistas-lotes no-imprimir">
        Mostrando: <strong>{VISTAS[ver]}</strong>{q && <> que coinciden con «{q}»</>} · {visibles.length} {visibles.length === 1 ? 'lote' : 'lotes'}
        {ver !== 'disponibles' && <> · <Link href={enlace({ ver: undefined })}>Ver todos con saldo ({cuenta('disponibles')})</Link></>}
        {ver !== 'agotados' && cuenta('agotados') > 0 && <> · <Link href={enlace({ ver: 'agotados' })}>Agotados ({cuenta('agotados')})</Link></>}
        {sinNave > 0 && <> · <span className="texto-rojo">{sinNave} sin nave</span></>}
        <span className="solo-lector"> · {formatoKg(kgDe(ver))}</span>
      </p>

      {todos.length === 0 && !error ? (
        <div className="vacio-almacen">
          <p><strong>Aún no hay lotes registrados.</strong></p>
          <p>El día de arranque, registre los lotes que hay en bodega con su saldo actual marcando «Inventario inicial». Desde ahí, producción registra cada lote nuevo.</p>
          {permisos.registraLotes && <Link className="boton" href="/lotes/nuevo?inicial=1">Registrar inventario inicial</Link>}
        </div>
      ) : visibles.length === 0 ? (
        <p className="vacio-almacen">{q ? `Ningún lote de «${VISTAS[ver]}» coincide con «${q}».` : `No hay lotes en «${VISTAS[ver]}».`}</p>
      ) : (
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas tabla-pedidos tabla-inventario tabla-inventario-l3">
            <thead><tr><th>Lote · calibre · nave</th><th>Origen</th><th>Calidad</th><th>Vence</th><th>Último movimiento</th><th className="num">Saldo</th></tr></thead>
            {grupos.map((g) => (
              <tbody key={g.producto_id}>
                <tr className="fila-grupo-producto">
                  <th scope="rowgroup" colSpan={2}>{g.nombre}</th>
                  <td colSpan={2} className="semana-grupo">{textoSemana(cifrasSemana.get(g.producto_id))}</td>
                  <td colSpan={2} className="num">{textoSubtotal(g).replace(/^Subtotal /, '')}</td>
                </tr>
                {g.lotes.map((l) => {
                  const v = situacionVencimiento(l.vence, hoy, aviso);
                  const calibre = l.producto?.clase_tamano ?? calibreDe(l.producto?.nombre);
                  const mov = ultimos.get(l.id);
                  const faltaNave = l.presentacion !== 'granel' && !l.nave?.trim();
                  return (
                    <tr key={l.id}>
                      <td data-etiqueta="Lote">
                        <Link href={`/lotes/${l.id}`}><strong>{l.codigo}{calibre ? ` · ${calibre}` : ''}</strong></Link>
                        <div className={faltaNave ? 'detalle texto-rojo' : 'detalle'}>
                          {nombrePresentacion(l.presentacion)}{l.presentacion !== 'granel' && (faltaNave ? ' · Sin nave' : ` · ${l.nave}`)}
                        </div>
                      </td>
                      <td data-etiqueta="Origen">{textoOrigen(l.origen, l.turno)}</td>
                      <td data-etiqueta="Calidad"><span className={`etiqueta-estado ${claseEstadoLote(l.estado)}`}>{nombreEstadoLote(l.estado)}</span>
                        {faltaRojoFenol(l) && <div className="detalle texto-ambar">Falta prueba de rojo fenol</div>}</td>
                      <td data-etiqueta="Vence">{fecha(l.vence)}
                        {v && <div className={`detalle ${v.tipo === 'vencido' ? 'texto-rojo' : v.tipo === 'por_vencer' ? 'texto-ambar' : ''}`}>
                          {v.tipo === 'vencido' ? `vencido hace ${-v.dias} ${-v.dias === 1 ? 'día' : 'días'}` : v.dias === 0 ? 'vence hoy' : `en ${v.dias} ${v.dias === 1 ? 'día' : 'días'}`}
                        </div>}</td>
                      <td data-etiqueta="Último movimiento">
                        {mov ? (mov.neta
                          ? <>{textoCargaNeta(mov.neta, l.presentacion)} · {haceTexto(mov.ultimo.creado_en, ahora)}
                            <div className="detalle">incluye {mov.neta.devoluciones} {mov.neta.devoluciones === 1 ? 'bajada' : 'bajadas'} del camión</div></>
                          : <>{textoMovimiento(mov.ultimo, l.presentacion, TIPOS_MOVIMIENTO, MOTIVOS_AJUSTE)} · {haceTexto(mov.ultimo.creado_en, ahora)}</>)
                          : <span className="detalle">Sin movimientos</span>}
                        {mov && mov.ajustesSemana >= 2 && (
                          <div><Link href={`/lotes/movimientos?lote=${encodeURIComponent(l.codigo)}&ajustes=1`} className="aviso-ajustes-semana">{mov.ajustesSemana} ajustes esta semana</Link></div>
                        )}
                      </td>
                      <td data-etiqueta="Saldo" className="num">
                        <strong>{saldoTexto(l.presentacion, l.saldo_unidades, Number(l.saldo_kg))}</strong>
                        {l.presentacion !== 'granel' && <div className="detalle">{formatoKg(Number(l.saldo_kg))}</div>}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            ))}
          </table>
        </div>
      )}

      <div className="modo-lotes no-imprimir" id="modo-lotes">
        <span className={`etiqueta-estado ${bloqueo ? 'pendiente' : 'alerta'}`}>{bloqueo ? 'Bloqueo activo' : 'Modo alerta'}</span>
        <span className="detalle">{bloqueo ? 'Un lote no liberado o vencido no se puede cargar.' : 'Un lote no liberado o vencido se puede cargar, pero deja una alerta en la misión.'}</span>
        {permisos.esAdmin && (
          <FormularioAccion accion={fijarBloqueoLotes.bind(null, !bloqueo)} boton={bloqueo ? 'Pasar a modo alerta' : 'Activar el bloqueo'} claseBoton="boton boton-chico secundario"
            confirmar={bloqueo ? '¿Pasar a modo alerta? Se podrán cargar lotes no liberados, con alerta.' : '¿Activar el bloqueo? Almacén no podrá cargar lotes no liberados ni vencidos.'}>
            <></>
          </FormularioAccion>
        )}
      </div>

      {q.length >= 2 && <DestinosLote q={q} filas={destinos.filas} error={destinos.error} por={destinos.por} historicos={(historicos ?? []).map((h) => h.lote as string)} />}
    </section>
  );
}

const nombreEtapa = (f: FilaLote) => (f.entrega ? 'entregada' : (ETIQUETA_ETAPA[f.etapa as Etapa] ?? f.etapa).toLowerCase());
const cantidadCarga = (f: FilaLote) => saldoTexto(f.presentacion, f.unidades, Number(f.kg));

/** L3 · «¿A dónde fue X?»: cargas del lote buscado agrupadas por calibre (producto), más las cargas históricas sin lote. */
function DestinosLote({ q, filas, error, por, historicos }: { q: string; filas: FilaLote[]; error: string | null; por: 'lote' | 'cliente o placa'; historicos: string[] }) {
  const grupos = agruparDestinos(filas);
  const hist = [...new Set(historicos)].sort();
  return (
    <section className="busqueda-destino destinos-l3" id="destino" aria-labelledby="titulo-destino">
      <div className="destinos-cabecera">
        <h2 id="titulo-destino">{q.length >= 2 ? `¿A dónde fue ${normalizarBusqueda(q) || q}?` : '¿A dónde fue un lote?'}</h2>
        {filas.length > 0 && (
          <span className="detalle">
            {por === 'lote' ? 'Agrupado por calibre' : 'Cargas al cliente o placa buscados'} · {filas.length} {filas.length === 1 ? 'carga' : 'cargas'}
            {' · '}<a href={`/lotes/exportar?q=${encodeURIComponent(q)}`}>Excel (CSV)</a>
          </span>
        )}
      </div>
      {error && <div className="mensaje-error">{error}</div>}
      {q.length >= 2 && !error && filas.length === 0 && (
        <p className="detalle" role="status">No hay cargas de lotes que coincidan con «{q}».</p>
      )}
      {grupos.map((g) => (
        <div key={g.producto} className="grupo-destino">
          <strong>{calibreDe(g.producto) ?? g.producto} · {g.cargas.length} {g.cargas.length === 1 ? 'carga' : 'cargas'} · {g.unidades != null ? `${g.unidades.toLocaleString('es-BO')} ${g.unidad}` : formatoKg(g.kg)}</strong>
          <ul>
            {g.cargas.map((f) => (
              <li key={`${f.asignacion_id}-${f.lote}-${f.presentacion}`}>
                <Link href={`/misiones/${f.mision_id}`}>{f.mision}</Link> · {f.cliente} · {nombreEtapa(f)} · {cantidadCarga(f)}
                <span className="detalle"> · lote <Link href={`/lotes/ficha?lote=${encodeURIComponent(f.lote)}`}>{f.lote}</Link>{f.placa ? ` · ${f.placa}` : ''}</span>
              </li>
            ))}
          </ul>
        </div>
      ))}
      {hist.length > 0 && (
        <p className="historico-sin-lote">
          <span className="etiqueta-estado gris">Histórico sin lote</span>
          Cargas anteriores al módulo con código escrito a mano ({hist.join(', ')}): no descuentan saldo.
        </p>
      )}
    </section>
  );
}
