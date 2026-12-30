import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { SELECT_RECEPCION, esMateriaPrima, espera, esperaCalidad, estadoRecepcion, fechaHora, kg, origenRecepcion, pct, placaTexto, textoGrado, type Recepcion } from '@/lib/recepciones';
import { faltaFotoBoleta } from '@/lib/boletaRecepcion';
import { basesDescuento, existenciasPorTipo, silosConSaldo } from '@/lib/recepcionesServidor';
import ComprasErp, { PestanasRecepciones, contarPorLlegar } from './ComprasErp';

export const dynamic = 'force-dynamic';

const FILTROS = [['todas', 'Todas'], ['soya', 'Soya'], ['aditivos', 'Aditivos'], ['anuladas', 'Anuladas']] as const;
const PERIODOS: Record<string, { titulo: string; dias: number }> = {
  hoy: { titulo: 'Hoy', dias: 0 }, semana: { titulo: 'Últimos 7 días', dias: 6 }, mes: { titulo: 'Últimos 30 días', dias: 29 },
};
const desdeDias = (hoy: string, dias: number) => new Date(Date.parse(`${hoy}T00:00:00Z`) - dias * 86_400_000).toISOString().slice(0, 10);

/** Producción → Recepciones (diseño Subframe «Recepciones - v4 lista con camiones en planta»). */
export default async function PaginaRecepciones({ searchParams }: { searchParams: Promise<{
  ver?: string; periodo?: string; q?: string; producto?: string; entrada?: string; vista?: string; compra?: string; ok?: string; error?: string;
}> }) {
  const sp = await searchParams;
  // Pestañas (17-dic-2026): «Compras por llegar» y «Recibidas» son las compras del ERP que llegan a planta.
  if (sp.vista === 'compras' || sp.vista === 'recibidas') {
    const supabase = await crearClienteServidor();
    return (
      <>
      <AvisoLectura />
      <section className="rp-pagina">
        <div className="rp-cabecera">
          <p className="rp-migas"><Link href="/produccion">Producción</Link> › <span>Recepciones</span></p>
          <h1>Recepciones</h1>
          <p className="rp-bajada">Compras aprobadas de bienes que entran a planta. Anote lo que llegó; si llega incompleto, la compra queda Parcial y se avisa a la contadora.</p>
        </div>
        <ComprasErp supabase={supabase} vista={sp.vista} compra={sp.compra} ok={sp.ok} error={sp.error} />
      </section>
      </>
    );
  }
  const ver = FILTROS.some(([c]) => c === sp.ver) ? sp.ver! : 'todas';
  const periodo = PERIODOS[sp.periodo ?? ''] ? sp.periodo! : 'semana';
  const q = (sp.q ?? '').trim().toLowerCase();
  const productoSel = sp.producto ?? '';
  const hoy = hoyBolivia();
  const desde = desdeDias(hoy, PERIODOS[periodo]!.dias);
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, silos, bases, { data: planta }, porLlegar] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('recepciones_planta')
      .select(SELECT_RECEPCION)
      .gte('fecha', `${desdeDias(hoy, 29)}T00:00:00-04:00`).order('fecha', { ascending: false }).limit(2000),
    silosConSaldo(supabase),
    basesDescuento(supabase),
    // Camiones en planta: pesaron la entrada y esperan la tara (sin límite de fecha).
    supabase.from('recepciones_planta').select(SELECT_RECEPCION).eq('estado', 'en_planta').is('anulada_en', null).order('fecha').limit(200),
    contarPorLlegar(supabase),
  ]);

  const cabecera = (acciones?: React.ReactNode) => (
    <div className="rp-cabecera rp-cabecera-fila">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <span>Recepciones</span></p>
        <h1>Recepciones</h1>
        <p className="rp-bajada">Soya y aditivos que entran a la planta en dos pesadas: el camión lleno al entrar y vacío al salir. Al pesar la tara se crea el lote con el neto; los aditivos esperan análisis en cuarentena.</p>
      </div>
      {acciones}
    </div>
  );
  if (error) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera()}<div className="mensaje-error">La recepción no está disponible en este momento. Avise al administrador del sistema.</div></section></>;
  }

  // La lista y las cifras muestran solo recepciones cerradas (con neto y lote); las abiertas van en la cola de arriba.
  const todas = ((data ?? []) as unknown as Recepcion[]).filter((r) => r.estado !== 'en_planta');
  const enPlanta = (planta ?? []) as unknown as Recepcion[];
  const nueva = sp.entrada ? enPlanta.find((r) => r.id === sp.entrada) : undefined;
  const diaDe = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);
  const soyaTodas = todas.filter((r) => esMateriaPrima(r.tipo));
  const deHoy = soyaTodas.filter((r) => diaDe(r.fecha) === hoy);
  const validasHoy = deHoy.filter((r) => !r.anulada_en);
  const enCuarentena = todas.filter((r) => r.tipo === 'aditivo' && estadoRecepcion(r).texto === 'Cuarentena');
  const netoHoy = validasHoy.reduce((s, r) => s + Number(r.neto_kg), 0);
  const humedadMedia = netoHoy > 0 ? validasHoy.reduce((s, r) => s + Number(r.humedad_pct) * Number(r.neto_kg), 0) / netoHoy : null;
  const descuentoHoy = validasHoy.reduce((s, r) => s + Number(r.descuento_kg), 0);

  const lista = todas
    .filter((r) => diaDe(r.fecha) >= desde)
    .filter((r) => (ver === 'anuladas' ? !!r.anulada_en : ver === 'soya' ? esMateriaPrima(r.tipo) && !r.anulada_en : ver === 'aditivos' ? r.tipo === 'aditivo' && !r.anulada_en : true))
    .filter((r) => !productoSel || r.producto_id === productoSel)
    .filter((r) => !q || [r.proveedor?.nombre, r.proveedor?.codigo, r.producto?.nombre, r.placa, r.guia, r.lote?.codigo].some((x) => x?.toLowerCase().includes(q)));
  const enlace = (cambios: Record<string, string>) => {
    const p = new URLSearchParams({ ...(ver !== 'todas' ? { ver } : {}), ...(periodo !== 'semana' ? { periodo } : {}), ...(q ? { q } : {}),
      ...(productoSel ? { producto: productoSel } : {}), ...cambios });
    for (const [k, v] of [...p]) if ((k === 'ver' && v === 'todas') || (k === 'periodo' && v === 'semana')) p.delete(k);
    const s = p.toString();
    return `/produccion/recepciones${s ? `?${s}` : ''}`;
  };
  // Tipos de producto que llegaron en los últimos 30 días (para el filtro).
  const tipos = [...new Map(todas.map((r) => [r.producto_id, r.producto?.nombre ?? '—'])).entries()].sort((a, b) => a[1].localeCompare(b[1], 'es'));
  const totalSilos = silos.reduce((s, x) => s + x.saldoKg, 0);
  const conSaldo = silos.filter((x) => x.saldoKg > 0 || x.capacidadKg);
  const [existencias, { data: tiposSilo }] = await Promise.all([
    existenciasPorTipo(supabase, silos),
    supabase.from('productos').select('id, nombre').in('tipo_material', ['materia_prima', 'aditivo']),
  ]);
  const nombreTipo = new Map((tiposSilo ?? []).map((p) => [p.id as string, p.nombre as string]));

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera(
        <div className="rp-acciones">
          {permisos.veReportesPlanta && <Link className="boton secundario" href="/reportes/recepciones">Reportes</Link>}
          <a className="boton secundario" href={`/produccion/recepciones/exportar?desde=${desde}`}>Excel</a>
          {permisos.registraRecepciones && <Link className="boton" href="/produccion/recepciones/nueva">+ Entrada de camión</Link>}
        </div>,
      )}
      {porLlegar !== null && <div className="erp erp-incrustado"><PestanasRecepciones vista="soya" porLlegar={porLlegar} /></div>}

      {nueva && <div role="status" className="mensaje-ok">Entrada registrada: {placaTexto(nueva.placa)} quedó en planta con {kg(nueva.bruto_kg)}. {esperaCalidad(nueva) ? 'Falta la evaluación de Calidad antes de descargar.' : 'Cuando salga vacío, use «Pesar salida».'}</div>}
      {enPlanta.length > 0 && (
        <section className="rp-cola" aria-labelledby="rp-cola-titulo">
          <h2 id="rp-cola-titulo">Camiones en planta · falta la tara <span className="rp-pildora oro">{enPlanta.length}</span></h2>
          <ul>
            {enPlanta.map((r) => {
              const entrada = r.entrada_en ?? r.fecha;
              return (
                <li key={r.id}>
                  <div><strong>{placaTexto(r.placa)}</strong><small>{origenRecepcion(r)}{esperaCalidad(r) ? ' · Falta Calidad: no descarga' : ''}</small></div>
                  <div><small>Entró {fechaHora(entrada)}</small><span>{kg(r.bruto_kg)} bruto · {r.silo?.codigo}</span></div>
                  <div className="rp-cola-espera"><small>En planta</small><strong>{espera(entrada)}</strong></div>
                  <div className="rp-cola-acciones">
                    <Link href={`/produccion/recepciones/${r.id}`} className="boton secundario boton-chico">Ver</Link>
                    {esMateriaPrima(r.tipo) && <Link href={`/calidad/recepcion?r=${r.id}`} className={`boton boton-chico${esperaCalidad(r) ? '' : ' secundario'}`}>{esperaCalidad(r) ? 'Evaluar' : 'Calidad'}</Link>}
                    {permisos.registraRecepciones && !esperaCalidad(r) && <Link href={`/produccion/recepciones/${r.id}/salida`} className="boton boton-chico">Pesar salida</Link>}
                  </div>
                </li>
              );
            })}
          </ul>
        </section>
      )}

      <div className="rp-cifras">
        <div><small>Camiones hoy</small><strong>{validasHoy.length}</strong>
          <span>{deHoy.length - validasHoy.length > 0 ? `${deHoy.length - validasHoy.length} anulada${deHoy.length - validasHoy.length === 1 ? '' : 's'}` : 'De soya'}</span></div>
        <div><small>Soya recibida hoy</small><strong className="verde">{kg(netoHoy)}</strong>
          <span>Neto físico · {(netoHoy / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t</span></div>
        <div><small>Humedad media</small><strong>{pct(humedadMedia)}</strong>
          <span className={descuentoHoy > 0 ? 'oro' : undefined}>Base {bases.humedad} % · descuento {kg(descuentoHoy)}</span></div>
        <div><small>Aditivos en cuarentena</small><strong className={enCuarentena.length > 0 ? 'oro' : undefined}>{enCuarentena.length}</strong>
          <span>{enCuarentena.length > 0 ? `${kg(enCuarentena.reduce((s, r) => s + Number(r.neto_kg), 0))} esperan análisis` : 'Nada pendiente de liberar'}</span></div>
      </div>

      <div className="rp-dos">
        <div className="rp-principal">
          <form className="rp-filtros" action="/produccion/recepciones">
            <nav className="rp-segmentos" aria-label="Qué recepciones ver">
              {FILTROS.map(([c, t]) => (
                <Link key={c} href={enlace({ ver: c })} className={ver === c ? 'activo' : undefined} aria-current={ver === c ? 'page' : undefined}>{t}</Link>
              ))}
            </nav>
            <div className="rp-filtros-derecha">
              {ver !== 'todas' && <input type="hidden" name="ver" value={ver} />}
              <label className="rp-buscar"><span className="solo-lector">Buscar</span>
                <input type="search" name="q" defaultValue={sp.q ?? ''} placeholder="Proveedor, placa o lote" /></label>
              {tipos.length > 1 && (
                <label><span className="solo-lector">Tipo de producto</span>
                  <select name="producto" defaultValue={productoSel}>
                    <option value="">Todos los tipos</option>
                    {tipos.map(([id, nombre]) => <option key={id} value={id}>{nombre}</option>)}
                  </select></label>
              )}
              <label><span className="solo-lector">Periodo</span>
                <select name="periodo" defaultValue={periodo}>
                  {Object.entries(PERIODOS).map(([c, p]) => <option key={c} value={c}>{p.titulo}</option>)}
                </select></label>
              <button className="boton secundario boton-chico">Ver</button>
            </div>
          </form>

          <div className="rp-tabla" role="table" aria-label="Recepciones">
            <div className="rp-fila-tabla rp-encabezado" role="row">
              <span role="columnheader">Lote</span><span role="columnheader">Origen</span><span role="columnheader">Neto físico</span>
              <span role="columnheader">Hum. · Imp.</span><span role="columnheader">Silo</span><span role="columnheader">Estado</span>
            </div>
            {lista.length === 0 ? (
              <p className="vacio-catalogo">No hay recepciones cerradas en este periodo.{permisos.registraRecepciones ? ' Use «Entrada de camión» cuando llegue un camión.' : ''}</p>
            ) : lista.map((r) => {
              const anulada = !!r.anulada_en;
              const sobre = Number(r.descuento_kg) > 0;
              const est = estadoRecepcion(r);
              return (
                <Link key={r.id} href={`/produccion/recepciones/${r.id}`} className={`rp-fila-tabla ${anulada ? 'anulada' : ''}`} role="row">
                  <span role="cell" data-etiqueta="Lote"><strong>{r.lote?.codigo ?? placaTexto(r.placa)}</strong><small>{diaDe(r.fecha) === hoy ? `Hoy ${fechaHora(r.fecha).slice(6)}` : fechaHora(r.fecha)}</small></span>
                  <span role="cell" data-etiqueta="Origen"><span>{origenRecepcion(r)}</span>
                    <small>{anulada ? `Anulada: ${r.motivo_anulacion}` : r.estado === 'rechazada' ? `Rechazado: ${r.decision_motivo ?? ''}` : [r.placa ? `Placa ${r.placa}` : r.sacos != null ? `${r.sacos} sacos` : 'En sacos', r.guia && `Guía ${r.guia}`].filter(Boolean).join(' · ')}</small></span>
                  <span role="cell" data-etiqueta="Neto físico"><strong>{anulada || r.estado === 'rechazada' ? '0 kg' : kg(r.neto_kg)}</strong>
                    {r.grado != null && !anulada && <small>Grado {textoGrado(Number(r.grado))} · líquido {kg(Number(r.neto_kg) - Number(r.descuento_kg))}</small>}</span>
                  <span role="cell" data-etiqueta="Hum. · Imp." className={sobre && !anulada ? 'oro' : undefined}>{pct(r.humedad_pct)} · {pct(r.impurezas_pct)}</span>
                  <span role="cell" data-etiqueta="Silo">{r.silo?.codigo}</span>
                  <span role="cell" data-etiqueta="Estado"><span className={`rp-pildora ${est.clase}`}>{est.texto}</span>{faltaFotoBoleta(r) && <small>Falta la foto de la boleta</small>}</span>
                </Link>
              );
            })}
          </div>
        </div>

        <aside className="rp-lateral">
          <div className="rp-resumen">
            <div className="rp-resumen-cabeza">
              <small>Materia prima disponible</small>
              <strong>{kg(totalSilos)}</strong>
              <span>{existencias.length ? `${existencias.length} ${existencias.length === 1 ? 'tipo' : 'tipos'} en` : 'En'} {silos.filter((x) => x.saldoKg > 0).length} silos o almacenes</span>
            </div>
            {existencias.length > 0 && (
              <ul className="rp-existencias">
                {existencias.map((e) => (
                  <li key={e.productoId} className={e.cuarentenaKg > 0 ? 'oro' : undefined}>
                    <strong>{e.nombre} · {kg(e.kg)}</strong>
                    <small>{[e.silos.map((x) => `${x.codigo}${x.llenoPct != null ? ` ${x.llenoPct} %` : ''}`).join(' · ') || 'sin silo',
                      e.cuarentenaKg > 0 ? `${kg(e.cuarentenaKg)} en cuarentena` : ''].filter(Boolean).join(' · ')}</small>
                  </li>
                ))}
              </ul>
            )}
            <div className="rp-silos-barras">
              {conSaldo.length === 0 ? <p className="ayuda">Todavía no hay silos. Agréguelos en <Link href="/catalogos/planta?seccion=silos">Catálogos → Planta</Link>.</p>
                : conSaldo.map((x) => {
                  const lleno = x.capacidadKg ? Math.min(100, Math.round((x.saldoKg / x.capacidadKg) * 100)) : null;
                  return (
                    <div key={x.id} className="rp-silo-barra">
                      <div><strong>{x.codigo}{x.productoId && nombreTipo.has(x.productoId) ? <span className="rp-silo-tipo"> · {nombreTipo.get(x.productoId)}</span> : null}</strong><small>{x.capacidadKg ? `${x.saldoKg.toLocaleString('es-BO')} de ${x.capacidadKg.toLocaleString('es-BO')} kg` : kg(x.saldoKg)}</small></div>
                      <span className="rp-barra" aria-label={lleno == null ? undefined : `${lleno} % lleno`}><span style={{ width: `${lleno ?? (x.saldoKg > 0 ? 100 : 0)}%` }} /></span>
                    </div>
                  );
                })}
            </div>
            <Link href="/produccion/materia-prima" className="rp-resumen-enlace">Ver por proveedor ›</Link>
          </div>
        </aside>
      </div>
    </section>
    </>
  );
}
