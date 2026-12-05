import Link from 'next/link';
import { minutosSinPrueba } from '@/lib/calidad';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarBloqueoLotes } from './acciones';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import { buscarLote } from '@/lib/lotesServidor';
import { cantidadLote, formatoKg, nombrePresentacion } from '@/lib/lotes';
import { formatoHora } from '@/lib/tipos';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import {
  AVISO_VENCIMIENTO_DIAS, claseEstadoLote, coberturaPrograma, mapaBase, nombreEstadoLote, ordenarFefo, resumenInventario, saldoTexto, situacionVencimiento,
  toneladas, type LoteProducido,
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

/** Inventario de lotes producidos (Fase B1) y búsqueda de a dónde fue un lote. */
/** «03/12» a partir de «2026-12-03». */
const fechaCorta = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}`;

export default async function PaginaLotes({ searchParams }: { searchParams: Promise<{ q?: string; ver?: string; producto?: string }> }) {
  const { q = '', ver: verTexto, producto } = await searchParams;
  const ver: Vista = verTexto && verTexto in VISTAS ? (verTexto as Vista) : 'disponibles';
  const supabase = await crearClienteServidor();
  const hasta = sumarDiasIso(hoyBolivia(), 7);
  const [{ data: permisos }, { data: filas, error }, { data: productos }, { data: config }, { data: pruebasRf }, { data: envios }, { data: cfgBloqueo }, { data: familias }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lotes_producidos')
      .select('id, producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen, unidades_producidas, kg_producidos, saldo_unidades, saldo_kg, observaciones, creado_en, producto:productos(nombre)').eq('clase', 'terminado')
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
  ]);
  // Última prueba de rojo fenol por lote en producción, para avisar si pasó el intervalo (B2).
  const ultimaPrueba = new Map<string, string>();
  for (const p of (pruebasRf ?? []) as { lote_id: string; creado_en: string }[]) if (!ultimaPrueba.has(p.lote_id)) ultimaPrueba.set(p.lote_id, p.creado_en);
  const intervaloRf = new Map((productos ?? []).filter((p) => p.control_rojo_fenol).map((p) => [p.id, Number(p.intervalo_rojo_fenol_min) || 120]));
  const faltaRojoFenol = (l: LoteProducido) => {
    const intervalo = intervaloRf.get(l.producto_id);
    return intervalo != null && l.estado === 'en_produccion' && minutosSinPrueba(ultimaPrueba.get(l.id) ?? null, l.creado_en) > intervalo;
  };
  const aviso = Number(config?.valor) > 0 ? Number(config?.valor) : AVISO_VENCIMIENTO_DIAS;
  const hoy = hoyBolivia();
  const todos = ((filas ?? []) as unknown as LoteProducido[]).filter((l) => !producto || l.producto_id === producto || (familias ?? []).some((f) => f.id === l.producto_id && f.producto_base_id === producto));
  const r = resumenInventario(todos, hoy, aviso);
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
  const cuenta = (v: Vista) => todos.filter(filtro[v]).length;
  const visibles = ver === 'agotados' ? todos.filter(filtro.agotados) : ordenarFefo(todos.filter(filtro[ver]));
  const enlace = (cambios: Record<string, string | undefined>) => {
    const p = new URLSearchParams();
    const datos = { producto, ver: ver === 'disponibles' ? undefined : ver, ...cambios };
    for (const [k, v] of Object.entries(datos)) if (v) p.set(k, v);
    const s = p.toString();
    return s ? `/lotes?${s}` : '/lotes';
  };
  const exportar = `/lotes/inventario/exportar${producto ? `?producto=${producto}` : ''}`;

  return (
    <section className="tarjeta pagina-lotes">
      <div className="almacen-cabecera">
        <div>
          <h1>Lotes</h1>
          <p>Inventario de lotes producidos con su saldo. Primero el que vence antes.</p>
        </div>
        <div className="acciones-lotes no-imprimir">
          <Link className="boton secundario" href="/lotes/plantillas">Plantillas de análisis</Link>
          {conSaldo.length > 0 && <a className="boton secundario" href={exportar}>Excel</a>}
          {permisos.registraLotes && <Link className="boton" href={`/lotes/nuevo${producto ? `?producto=${producto}` : ''}`}>Nuevo lote</Link>}
        </div>
      </div>

      {error && <div className="mensaje-error">No se pudo leer el inventario: {error.message}</div>}

      <dl className="resumen-dia resumen-inventario" aria-label="Resumen del inventario">
        <div><dt>Liberado disponible</dt><dd>{toneladas(r.liberadoKg)}</dd></div>
        <div><dt>En producción o análisis</dt><dd>{toneladas(r.enProcesoKg)}</dd></div>
        <div><dt>Retenido</dt><dd className={r.retenidoKg > 0 ? 'cifra-roja' : undefined}>{toneladas(r.retenidoKg)}</dd></div>
        <div><dt>Por vencer ({aviso} días)</dt><dd className={r.porVencer + r.vencidos > 0 ? 'cifra-ambar' : undefined}>{r.porVencer}{r.vencidos > 0 && <small> · {r.vencidos} vencido{r.vencidos === 1 ? '' : 's'}</small>}</dd></div>
      </dl>

      {cobertura.length > 0 && (
        <section className="cobertura-programa" aria-label="Stock contra el Programa">
          <h2>Programa de los próximos 7 días</h2>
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
      )}

      <div className="modo-lotes no-imprimir">
        <span className={`etiqueta-estado ${bloqueo ? 'pendiente' : 'alerta'}`}>{bloqueo ? 'Bloqueo activo' : 'Modo alerta'}</span>
        <span className="detalle">{bloqueo ? 'Un lote no liberado o vencido no se puede cargar.' : 'Un lote no liberado o vencido se puede cargar, pero deja una alerta en la misión.'}</span>
        {permisos.esAdmin && (
          <FormularioAccion accion={fijarBloqueoLotes.bind(null, !bloqueo)} boton={bloqueo ? 'Pasar a modo alerta' : 'Activar el bloqueo'} claseBoton="boton boton-chico secundario"
            confirmar={bloqueo ? '¿Pasar a modo alerta? Se podrán cargar lotes no liberados, con alerta.' : '¿Activar el bloqueo? Almacén no podrá cargar lotes no liberados ni vencidos.'}>
            <></>
          </FormularioAccion>
        )}
      </div>

      <div className="filtros-lotes no-imprimir">
        <nav className="filtro-almacen" aria-label="Filtrar lotes">
          {(Object.keys(VISTAS) as Vista[]).map((v) => (
            <Link key={v} href={enlace({ ver: v === 'disponibles' ? undefined : v })} className={ver === v ? 'activo' : undefined} aria-current={ver === v ? 'page' : undefined}>
              {VISTAS[v]} <span className="cuenta">{cuenta(v)}</span>
            </Link>
          ))}
        </nav>
        {(productos ?? []).length > 1 && (
          <form method="get" className="filtro-producto">
            {ver !== 'disponibles' && <input type="hidden" name="ver" value={ver} />}
            <label><span className="solo-lector">Producto</span>
              <select name="producto" defaultValue={producto ?? ''}>
                <option value="">Todos los productos</option>
                {(productos ?? []).map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            </label>
            <button className="boton secundario">Filtrar</button>
          </form>
        )}
      </div>

      {todos.length === 0 && !error ? (
        <div className="vacio-almacen">
          <p><strong>Aún no hay lotes registrados.</strong></p>
          <p>El día de arranque, registre los lotes que hay en bodega con su saldo actual marcando «Inventario inicial». Desde ahí, producción registra cada lote nuevo.</p>
          {permisos.registraLotes && <Link className="boton" href="/lotes/nuevo?inicial=1">Registrar inventario inicial</Link>}
        </div>
      ) : visibles.length === 0 ? (
        <p className="vacio-almacen">No hay lotes en «{VISTAS[ver]}».</p>
      ) : (
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas tabla-pedidos tabla-inventario">
            <thead><tr><th>Lote</th><th>Calidad</th><th>Producido</th><th>Vence</th><th className="num">Saldo</th></tr></thead>
            <tbody>
              {visibles.map((l) => {
                const v = situacionVencimiento(l.vence, hoy, aviso);
                return (
                  <tr key={l.id}>
                    <td data-etiqueta="Lote">
                      <Link href={`/lotes/${l.id}`}><strong>{l.codigo}</strong></Link>
                      <div className="detalle">{l.producto?.nombre ?? '—'} · {nombrePresentacion(l.presentacion)}{l.nave ? ` · ${l.nave}` : ''}</div>
                    </td>
                    <td data-etiqueta="Calidad"><span className={`etiqueta-estado ${claseEstadoLote(l.estado)}`}>{nombreEstadoLote(l.estado)}</span>
                      {l.origen === 'inventario_inicial' && <div className="detalle">Inventario inicial</div>}
                      {faltaRojoFenol(l) && <div className="detalle texto-ambar">Falta prueba de rojo fenol</div>}</td>
                    <td data-etiqueta="Producido">{fecha(l.fecha_produccion)}</td>
                    <td data-etiqueta="Vence">{fecha(l.vence)}
                      {v && v.tipo !== 'vigente' && <div className={`detalle ${v.tipo === 'vencido' ? 'texto-rojo' : 'texto-ambar'}`}>{v.tipo === 'vencido' ? `vencido hace ${-v.dias} d` : v.dias === 0 ? 'vence hoy' : `en ${v.dias} d`}</div>}</td>
                    <td data-etiqueta="Saldo" className="num">
                      <strong>{saldoTexto(l.presentacion, l.saldo_unidades, Number(l.saldo_kg))}</strong>
                      {l.presentacion !== 'granel' && <div className="detalle">{formatoKg(Number(l.saldo_kg))}</div>}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}

      <BusquedaLote q={q} />
    </section>
  );
}

/** Búsqueda por lote: a qué camiones, misiones y clientes fue un lote de producción. */
async function BusquedaLote({ q }: { q: string }) {
  const texto = q.trim();
  const { filas, error } = texto.length >= 2 ? await buscarLote(texto) : { filas: [], error: null };
  const lotes = new Set(filas.map((f) => f.lote));
  const clientes = new Set(filas.map((f) => f.cliente));
  const totalKg = filas.reduce((t, f) => t + Number(f.kg), 0);

  return (
    <section className="busqueda-destino" id="destino" aria-labelledby="titulo-destino">
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 12, gap: 8, flexWrap: 'wrap' }}>
        <h2 id="titulo-destino" style={{ margin: 0 }}>¿A dónde fue un lote?</h2>
        {filas.length > 0 && (
          <a className="boton secundario" href={`/lotes/exportar?q=${encodeURIComponent(texto)}`}>Exportar a Excel (CSV)</a>
        )}
      </div>
      <p className="ayuda" style={{ marginTop: 0 }}>
        Escriba un número de lote (o su comienzo) para ver en qué camiones salió, a qué clientes fue y si ya se entregó.
        Pulse el número de un lote para abrir su ficha completa (transbordo, entrega, documentos y novedades) y guardarla en PDF.
      </p>
      <form className="busqueda-lote" method="get" action="/lotes#destino">
        <label>
          N.º de lote
          <input name="q" defaultValue={texto} placeholder="Ej. L-2611" autoComplete="off" required minLength={2} />
        </label>
        <button className="boton">Buscar</button>
        {texto && <Link href="/lotes#destino" className="enlace-cancelar">Limpiar</Link>}
      </form>

      {error && <div className="mensaje-error">{error}</div>}
      {texto.length >= 2 && !error && (
        <p style={{ fontSize: 14, color: 'var(--gris)' }} role="status">
          {filas.length === 0
            ? `No hay camiones con lotes que empiecen con «${texto.toUpperCase()}».`
            : `${lotes.size === 1 ? '1 lote' : `${lotes.size} lotes`} en ${filas.length === 1 ? '1 camión' : `${filas.length} camiones`}, ${clientes.size === 1 ? '1 cliente' : `${clientes.size} clientes`}, ${formatoKg(totalKg)} en total.`}
        </p>
      )}

      {filas.length > 0 && (
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas tabla-misiones">
            <thead>
              <tr>
                <th>Lote</th><th>Producto</th><th>Cantidad</th><th>Cliente y destino</th><th>Misión</th><th>Camión</th><th>Salida</th><th>Estado</th>
              </tr>
            </thead>
            <tbody>
              {filas.map((f) => (
                <tr key={`${f.asignacion_id}-${f.lote}-${f.presentacion}`}>
                  <td data-etiqueta="Lote">
                    <Link href={`/lotes/ficha?lote=${encodeURIComponent(f.lote)}`}><strong>{f.lote}</strong></Link>
                    {f.fecha_produccion && <div className="detalle">Prod. {new Date(`${f.fecha_produccion}T12:00:00`).toLocaleDateString('es-BO')}</div>}
                  </td>
                  <td data-etiqueta="Producto">{f.producto}</td>
                  <td data-etiqueta="Cantidad">{cantidadLote(f)}</td>
                  <td data-etiqueta="Cliente">{f.cliente}<div className="detalle">{f.destino} ({f.pais_cliente})</div></td>
                  <td data-etiqueta="Misión">
                    <Link href={`/misiones/${f.mision_id}`}>{f.mision}</Link>
                    {f.pedido && f.pedido_id && <div className="detalle">Pedido <Link href={`/pedidos/${f.pedido_id}`}>{f.pedido}</Link></div>}
                    {f.factura && <div className="detalle">Factura {f.factura}</div>}
                  </td>
                  <td data-etiqueta="Camión">{f.placa ?? '—'}<div className="detalle">{f.transportista ?? ''}</div></td>
                  <td data-etiqueta="Salida">{f.salida ? formatoHora(f.salida) : 'aún no sale'}</td>
                  <td data-etiqueta="Estado">
                    {f.entrega
                      ? <>Entregado {formatoHora(f.entrega)}</>
                      : <span className={`etiqueta ${f.etapa}`}>{ETIQUETA_ETAPA[f.etapa as Etapa] ?? f.etapa}</span>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}
