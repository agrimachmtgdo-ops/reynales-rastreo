import Link from 'next/link';
import BotonImprimir from '@/componentes/BotonImprimir';
import {
  ajustesNetoKg, consultaResumen, ingresosKg, kgResumen, numResumen, salidaNetaKg, textoFiltrosResumen, tResumen,
  type CifrasResumen, type FiltrosResumen, type PeriodoResumen, type ResultadoResumen,
} from '@/lib/resumenProductoLotes';
import type { ReactNode } from 'react';

const PERIODOS: { id: Exclude<PeriodoResumen, 'rango'>; texto: string }[] = [
  { id: 'hoy', texto: 'Hoy' }, { id: 'semana', texto: 'Esta semana' }, { id: 'mes', texto: 'Este mes' }, { id: 'mes_anterior', texto: 'Mes anterior' },
];

const fecha = (d: string) => `${d.slice(8)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;
const fechaCorta = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;
const sacos = (n: number) => `${n.toLocaleString('es-BO')} ${n === 1 ? 'saco' : 'sacos'}`;

/** Pantalla del resumen por producto (sin base de datos: recibe el resultado ya calculado). */
export default function VistaResumenProducto({ f, r, comparado, error, hoy, pestanas }: {
  f: FiltrosResumen; r: ResultadoResumen; comparado: boolean; error: string | null; hoy: string; pestanas: ReactNode;
}) {
  const t = r.total;
  const url = (cambios: Partial<FiltrosResumen>) => { const q = consultaResumen(f, cambios); return q ? `/lotes/resumen?${q}` : '/lotes/resumen'; };
  const q = consultaResumen(f);
  const kardex = (producto: string) =>
    `/lotes/movimientos/general?desde=${f.desde}&hasta=${f.hasta}${f.clase === 'subproducto' ? '&clase=materia' : ''}&producto=${producto}`;
  const descuadres = r.grupos.flatMap((g): CifrasResumen[] => (g.filas.length ? g.filas : [g])).filter((x) => x.diferenciaKg);
  const lotesTexto = (n: number) => `${n} ${n === 1 ? 'lote' : 'lotes'}`;
  const otrasSalidasCifra = t.otrasSalidasKg > 0 ? ` · otras salidas ${tResumen(t.otrasSalidasKg)}` : '';

  /** Celdas numéricas de una fila (grupo, calibre o total). */
  const celdas = (c: CifrasResumen, granel: boolean, ajustesAltos = false) => {
    const neto = ajustesNetoKg(c);
    return (
      <>
        <td data-etiqueta="Saldo inicial" className="num rsp-gris">{numResumen(c.inicialKg)}</td>
        <td data-etiqueta="+ Producción" className="num">{c.produccionKg ? numResumen(c.produccionKg) : <span className="rsp-vacio">—</span>}</td>
        <td data-etiqueta="+ Inv. inicial" className="num">{c.inventarioInicialKg ? numResumen(c.inventarioInicialKg) : <span className="rsp-vacio">—</span>}</td>
        {r.hayOtrosIngresos && <td data-etiqueta="+ Otros ingresos" className="num">{c.otrosIngresosKg ? numResumen(c.otrosIngresosKg) : <span className="rsp-vacio">—</span>}</td>}
        <td data-etiqueta="± Ajustes" className={`num${ajustesAltos ? ' rsp-ajuste-alto' : ''}`}>
          {c.ajustes === 0 ? <span className="rsp-vacio">—</span> : <>
            <span className={neto > 0 ? 'texto-verde' : neto < 0 ? 'texto-rojo' : undefined}>{numResumen(neto, true)}</span>
            {c.ajustesMasKg > 0 && c.ajustesMenosKg > 0 && <small>+{numResumen(c.ajustesMasKg)} / −{numResumen(c.ajustesMenosKg)}</small>}
          </>}
        </td>
        <td data-etiqueta="− Salidas a clientes" className="num">
          {c.cargadoKg === 0 && c.corregidoKg === 0 ? <span className="rsp-vacio">—</span> : <>
            {numResumen(-salidaNetaKg(c), true)}
            <small>cargado {numResumen(c.cargadoKg)}{c.corregidoKg ? ` · corregido ${numResumen(c.corregidoKg)}` : ''}</small>
          </>}
        </td>
        {r.hayOtrasSalidas && <td data-etiqueta="− Otras salidas" className="num">{c.otrasSalidasKg ? numResumen(-c.otrasSalidasKg, true) : <span className="rsp-vacio">—</span>}</td>}
        <td data-etiqueta="= Saldo final" className={`num rsp-final${c.finalKg === 0 ? ' rsp-agotado' : ''}`}>
          <strong>{kgResumen(c.finalKg)}</strong>
          {!granel && c.finalUnidades > 0 && <small>{sacos(c.finalUnidades)}{c.lotesConSaldo ? ` · ${lotesTexto(c.lotesConSaldo)}` : ''}</small>}
          {granel && c.lotesConSaldo > 0 && <small>{lotesTexto(c.lotesConSaldo)}</small>}
          {c.diferenciaKg ? <small className="texto-rojo">No cuadra: {numResumen(c.diferenciaKg, true)} kg contra el saldo de los lotes</small> : null}
        </td>
      </>
    );
  };

  return (
    <section className="tarjeta pagina-lotes pagina-resumen-producto">
      <div className="almacen-cabecera">
        <div>
          <h1>Lotes</h1>
          <p>Resumen por producto: lo que entró, lo que salió y el saldo, en el período que elija.</p>
        </div>
        <div className="acciones-lotes no-imprimir">
          <a className="boton secundario" href={`/lotes/resumen/exportar${q ? `?${q}` : ''}`}>Excel</a>
          <a className="boton secundario" href={`/lotes/resumen/pdf${q ? `?${q}` : ''}`} target="_blank" rel="noopener">PDF</a>
          <BotonImprimir texto="Imprimir" />
        </div>
      </div>
      {pestanas}
      <p className="solo-imprimir kx-filtros-texto">{textoFiltrosResumen(f)}</p>

      <div className="rsp-filtros no-imprimir">
        <nav className="rsp-segmento" aria-label="Período">
          {PERIODOS.map((x) => (
            <Link key={x.id} href={url({ periodo: x.id })} className={f.periodo === x.id ? 'activo' : undefined} aria-current={f.periodo === x.id ? 'true' : undefined}>{x.texto}</Link>
          ))}
        </nav>
        <form method="get" action="/lotes/resumen" className="rsp-rango">
          <input type="hidden" name="periodo" value="rango" />
          {f.clase !== 'terminado' && <input type="hidden" name="clase" value={f.clase} />}
          {f.vista !== 'calibre' && <input type="hidden" name="vista" value={f.vista} />}
          <label><span className="solo-lector">Desde</span><input type="date" name="desde" defaultValue={f.desde} max={hoy} /></label>
          <span aria-hidden="true">–</span>
          <label><span className="solo-lector">Hasta</span><input type="date" name="hasta" defaultValue={f.hasta} max={hoy} /></label>
          <button className={`boton boton-chico${f.periodo === 'rango' ? '' : ' secundario'}`} type="submit">Ver</button>
        </form>
        <div className="rsp-derecha">
          <nav className="rsp-segmento claro" aria-label="Clase de lotes">
            <Link href={url({ clase: 'terminado' })} className={f.clase === 'terminado' ? 'activo' : undefined}>Producto terminado</Link>
            <Link href={url({ clase: 'subproducto' })} className={f.clase === 'subproducto' ? 'activo' : undefined}>Subproductos y mermas</Link>
          </nav>
          <nav className="rsp-segmento claro" aria-label="Detalle">
            <Link href={url({ vista: 'calibre' })} className={f.vista === 'calibre' ? 'activo' : undefined}>Por calibre</Link>
            <Link href={url({ vista: 'producto' })} className={f.vista === 'producto' ? 'activo' : undefined}>Solo producto</Link>
          </nav>
        </div>
      </div>

      {error && <div className="mensaje-error">No se pudo armar el resumen: {error}</div>}

      <div className="kx-cifras rsp-cifras" aria-label="Totales del período">
        <div className="kx-cifra"><span>Saldo al inicio ({fechaCorta(f.desde)})</span><strong>{tResumen(t.inicialKg)}</strong><small>{t.inicialKg ? kgResumen(t.inicialKg) : 'sin saldo al empezar el período'}</small></div>
        <div className="kx-cifra entrada"><span>Ingresó</span><strong>+ {tResumen(ingresosKg(t))}</strong>
          <small>producción {tResumen(t.produccionKg)}{t.inventarioInicialKg ? ` · inventario inicial ${tResumen(t.inventarioInicialKg)}` : ''}{t.otrosIngresosKg ? ` · otros ${tResumen(t.otrosIngresosKg)}` : ''}</small></div>
        <div className="kx-cifra rsp-salida"><span>Salió a clientes</span><strong>− {tResumen(salidaNetaKg(t))}</strong>
          <small>cargado {tResumen(t.cargadoKg)} − corregido {tResumen(t.corregidoKg)}{otrasSalidasCifra}</small></div>
        <div className="kx-cifra rsp-saldo"><span>Saldo al {fechaCorta(f.hasta)}</span><strong>{tResumen(t.finalKg)}</strong>
          <small>{t.finalUnidades > 0 ? `${sacos(t.finalUnidades)} · ` : ''}{lotesTexto(t.lotesConSaldo)}{t.ajustes ? ` · ajustes netos ${numResumen(ajustesNetoKg(t), true)} kg` : ''}</small></div>
      </div>

      {r.grupos.length === 0 && !error ? (
        <p className="vacio-kx">No hay movimientos ni saldo de {f.clase === 'terminado' ? 'producto terminado' : 'subproductos'} en este período.</p>
      ) : (
        <div className="tabla-desplazable rsp-tabla-marco">
          <table className="tabla-tarjetas tabla-resumen-producto">
            <thead>
              <tr>
                <th>Producto{f.vista === 'calibre' ? ' · calibre' : ''}</th><th className="num">Saldo inicial</th><th className="num">+ Producción</th><th className="num">+ Inv. inicial</th>
                {r.hayOtrosIngresos && <th className="num">+ Otros ingresos</th>}
                <th className="num">± Ajustes</th><th className="num">− Salidas a clientes</th>
                {r.hayOtrasSalidas && <th className="num">− Otras salidas</th>}
                <th className="num">= Saldo final</th>
              </tr>
            </thead>
            {r.grupos.map((g) => (
              <tbody key={g.id}>
                <tr className="rsp-grupo">
                  <th scope="rowgroup" data-etiqueta="Producto">
                    <Link href={kardex(g.id)} title="Ver sus movimientos en el kardex">{g.nombre}</Link>
                    {f.vista === 'calibre' && g.filas.length > 0 && <span className="rsp-gris"> {g.filas.length} {g.filas.length === 1 ? 'calibre' : 'calibres'}</span>}
                    {g.finalKg === 0 && <span className="rsp-gris"> · agotado</span>}
                    {(f.vista === 'producto' || g.filas.length === 0) && g.ajustesAltos && <div><span className="rsp-aviso">Ajustes altos: {numResumen(g.ajustesMasKg + g.ajustesMenosKg)} kg movidos</span></div>}
                  </th>
                  {celdas(g, g.granel)}
                </tr>
                {f.vista === 'calibre' && g.filas.map((x) => (
                  <tr key={x.producto_id} className={`rsp-calibre${x.diferenciaKg ? ' rsp-descuadre' : ''}`}>
                    <td data-etiqueta="Calibre">
                      <Link href={kardex(x.producto_id)} title="Ver sus movimientos en el kardex">{x.etiqueta}</Link>
                      {x.ajustesAltos
                        ? <div><span className="rsp-aviso">Ajustes altos: {numResumen(x.ajustesMasKg + x.ajustesMenosKg)} kg movidos</span></div>
                        : <div className="rsp-gris">{x.lotesConSaldo ? `${lotesTexto(x.lotesConSaldo)} con saldo` : 'agotado'}</div>}
                    </td>
                    {celdas(x, x.granel, x.ajustesAltos)}
                  </tr>
                ))}
              </tbody>
            ))}
            <tfoot>
              <tr className="rsp-total">
                <th scope="row">Total {f.clase === 'terminado' ? 'producto terminado' : 'subproductos y mermas'}</th>
                {celdas(t, t.finalUnidades === 0)}
              </tr>
            </tfoot>
          </table>
        </div>
      )}

      <div className="rsp-pie">
        <div className="rsp-nota">
          {comparado ? (
            descuadres.length === 0
              ? <p><span className="etiqueta-estado ok">Cuadra</span> <strong>Saldo inicial + ingresos ± ajustes − salidas = saldo de los lotes hoy.</strong></p>
              : <p><span className="etiqueta-estado pendiente">No cuadra</span> <strong>{descuadres.length} {descuadres.length === 1 ? 'fila no coincide' : 'filas no coinciden'} con el saldo de los lotes.</strong> Revise sus movimientos en el kardex.</p>
          ) : <p><strong>Saldo inicial + ingresos ± ajustes − salidas = saldo final.</strong> El control contra el saldo de los lotes se hace cuando el período llega a hoy.</p>}
          <p>{numResumen(t.inicialKg)} + {numResumen(ingresosKg(t))} {ajustesNetoKg(t) === 0 ? '± 0' : numResumen(ajustesNetoKg(t), true)} − {numResumen(salidaNetaKg(t))}{t.otrasSalidasKg ? ` − ${numResumen(t.otrasSalidasKg)}` : ''} = {kgResumen(t.finalKg)}.</p>
          <p>«Corregido» son los sacos que se cargaron y luego se bajaron del camión (devoluciones). Se restan para que la salida sea lo que de verdad se fue.</p>
          <p className="no-imprimir">Toque un producto o calibre para ver sus movimientos en el kardex, con el mismo período.</p>
        </div>
        <p className="kx-gris">{textoFiltrosResumen(f)} · desde {fecha(f.desde)} 00:00 hasta {fecha(f.hasta)} 23:59, hora de Bolivia.</p>
      </div>
    </section>
  );
}
