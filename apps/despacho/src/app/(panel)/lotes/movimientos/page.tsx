import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import BotonImprimir from '@/componentes/BotonImprimir';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { formatoHora } from '@/lib/tipos';
import { nombreMotivo, saldoTexto, TIPOS_MOVIMIENTO } from '@/lib/lotesProducidos';
import {
  calcularKardex, cantidadSinSigno, consultaKardex, ingresosEgresos, detalleMovimiento, esAjuste, esCorreccion, kgTexto, leerFiltrosKardex,
} from '@/lib/kardexLotes';
import { cargarKardex, textoFiltrosKardex } from '@/lib/kardexLotesServidor';
import PestanasLotes from '../PestanasLotes';

export const dynamic = 'force-dynamic';

const MOSTRAR = 300;

const restarDias = (d: string, n: number) => {
  const x = new Date(`${d}T12:00:00Z`); x.setUTCDate(x.getUTCDate() - n); return x.toISOString().slice(0, 10);
};

/** L2 · Kardex general: todos los movimientos de todos los lotes, con filtros, totales, Excel y PDF. */
export default async function PaginaMovimientosLotes({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltrosKardex(p, hoy);
  const supabase = await crearClienteServidor();
  const { movs, opciones, error } = await cargarKardex(supabase, f);
  const { filas, totales: t } = calcularKardex(movs, f);
  const ie = ingresosEgresos(filas.map((x) => x.m));
  const q = consultaKardex(f);
  const atajos = [
    { texto: 'Últimos 7 días', desde: restarDias(hoy, 6), hasta: hoy },
    { texto: 'Este mes', desde: `${hoy.slice(0, 8)}01`, hasta: hoy },
    { texto: 'Hoy', desde: hoy, hasta: hoy },
  ];
  const ajustesQ = consultaKardex(f, { soloAjustes: !f.soloAjustes, tipo: null });

  return (
    <>
    <AvisoLectura />
    <section className="tarjeta pagina-lotes pagina-kardex">
      <div className="almacen-cabecera">
        <div>
          <h1>Lotes</h1>
          <p>Todos los movimientos de todos los lotes: entradas, salidas y ajustes, con quién y por qué.</p>
        </div>
        <div className="acciones-lotes no-imprimir">
          <a className="boton secundario" href={`/lotes/movimientos/exportar?${q}`}>Excel</a>
          <a className="boton secundario" href={`/lotes/movimientos/pdf?${q}`} target="_blank" rel="noopener">PDF</a>
          <BotonImprimir texto="Imprimir" />
        </div>
      </div>
      <PestanasLotes activa="movimientos" />
      <p className="solo-imprimir kx-filtros-texto">{textoFiltrosKardex(f, opciones)}</p>

      <form className="kx-filtros no-imprimir" method="get" action="/lotes/movimientos">
        <label>Desde<input type="date" name="desde" defaultValue={f.desde} max={hoy} /></label>
        <label>Hasta<input type="date" name="hasta" defaultValue={f.hasta} max={hoy} /></label>
        <label>Lotes
          <select name="clase" defaultValue={f.clase}>
            <option value="terminado">Producto terminado</option>
            <option value="materia">Materia prima y aditivos</option>
            <option value="todos">Todos</option>
          </select>
        </label>
        <label>Producto o calibre
          <select name="producto" defaultValue={f.producto ?? ''}>
            <option value="">Todos</option>
            {opciones.productos.map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}
          </select>
        </label>
        <label>Lote<input name="lote" defaultValue={f.lote} placeholder="Ej. SG-0112-01" autoComplete="off" /></label>
        <label>Tipo
          <select name="tipo" defaultValue={f.tipo ?? ''}>
            <option value="">Todos</option>
            {opciones.tipos.map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}
          </select>
        </label>
        <label>Registró
          <select name="usuario" defaultValue={f.usuario ?? ''}>
            <option value="">Todos</option>
            {opciones.usuarios.map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}
          </select>
        </label>
        {f.soloAjustes && <input type="hidden" name="ajustes" value="1" />}
        <button className="boton" type="submit">Filtrar</button>
        <div className="kx-atajos">
          {atajos.map((a) => (
            <Link key={a.texto} className={`kx-atajo${a.desde === f.desde && a.hasta === f.hasta ? ' activo' : ''}`}
              href={`/lotes/movimientos?${consultaKardex(f, { desde: a.desde, hasta: a.hasta })}`}>{a.texto}</Link>
          ))}
        </div>
      </form>

      {error && <div className="mensaje-error">No se pudieron leer los movimientos: {error}</div>}

      <div className="kx-cifras" aria-label="Totales del período">
        <div className="kx-cifra entrada"><span>Entradas</span><strong>+ {kgTexto(t.entradasKg)}</strong><small>{t.entradas} {t.entradas === 1 ? 'movimiento' : 'movimientos'} · producción, recepción y devoluciones</small></div>
        <div className="kx-cifra salida"><span>Salidas</span><strong>− {kgTexto(t.salidasKg)}</strong><small>{t.salidas} {t.salidas === 1 ? 'movimiento' : 'movimientos'} · cargas y consumos</small></div>
        <div className={`kx-cifra ajuste${t.ajustes > 0 ? ' con-ajustes' : ''}`}>
          <span>Ajustes</span>
          <strong>{t.ajustes}{t.ajustes > 0 ? ` · neto ${t.ajustesMasKg - t.ajustesMenosKg >= 0 ? '+' : '−'} ${kgTexto(Math.abs(t.ajustesMasKg - t.ajustesMenosKg))}` : ''}</strong>
          <small>{t.ajustes > 0 ? `+${kgTexto(t.ajustesMasKg)} / −${kgTexto(t.ajustesMenosKg)}${t.ajustesError > 0 ? ` · ${t.ajustesError} corrigen errores` : ''}` : 'Sin ajustes en el período'}</small>
        </div>
        <div className="kx-cifra"><span>Saldo al cierre del período</span><strong>{kgTexto(t.saldoCierreKg)}</strong><small>{t.saldoCierreUnidades > 0 ? `${t.saldoCierreUnidades.toLocaleString('es-BO')} sacos o big bags · ` : ''}{t.lotesConSaldo} {t.lotesConSaldo === 1 ? 'lote' : 'lotes'} con saldo</small></div>
      </div>

      <section className="kx-tabla" aria-label="Movimientos del período">
        <div className="kx-tabla-cabeza">
          <h2>Movimientos del período</h2>
          <div>
            <Link className={`kx-atajo ajustes no-imprimir${f.soloAjustes ? ' activo' : ''}`} href={`/lotes/movimientos?${ajustesQ}`}>
              {f.soloAjustes ? 'Ver todos' : `Solo ajustes (${t.ajustes})`}
            </Link>
            <span className="kx-gris">{filas.length} {filas.length === 1 ? 'movimiento' : 'movimientos'} · más reciente primero</span>
          </div>
        </div>
        {filas.length === 0 ? (
          <p className="vacio-kx">No hay movimientos con estos filtros.</p>
        ) : (
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas tabla-pedidos tabla-kardex">
              <thead>
                <tr><th>Fecha</th><th>Lote · calibre</th><th>Movimiento</th><th className="num">Ingreso</th><th className="num">Egreso</th><th className="num">Saldo del lote</th><th>Detalle / motivo</th><th>Registró</th></tr>
              </thead>
              <tbody>
                {filas.slice(0, MOSTRAR).map(({ m, saldoKg, saldoUnidades, dobleDescuento }) => {
                  const ajuste = esAjuste(m.tipo);
                  const v = Number(m.kg);
                  const detalle = detalleMovimiento(m);
                  return (
                    <tr key={m.id} className={ajuste ? 'kx-fila-ajuste' : undefined}>
                      <td data-etiqueta="Fecha">{formatoHora(m.creado_en)}</td>
                      <td data-etiqueta="Lote">
                        <Link href={`/lotes/${m.lote_id}`} className="kx-lote">{m.lote?.codigo ?? '—'}</Link>
                        <div className="detalle">{m.lote?.producto?.nombre ?? ''}</div>
                      </td>
                      <td data-etiqueta="Movimiento">
                        {ajuste ? <strong className="texto-ambar">Ajuste</strong> : (m.tipo === 'produccion' && m.evento ? 'Envasado en turno' : TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo)}
                        {m.motivo_tipo && <div className="detalle">{nombreMotivo(m.motivo_tipo)}</div>}
                      </td>
                      <td data-etiqueta="Ingreso" className="num kx-nowrap texto-verde">{v > 0 ? cantidadSinSigno(m) : ''}</td>
                      <td data-etiqueta="Egreso" className="num kx-nowrap texto-rojo">{v < 0 ? cantidadSinSigno(m) : ''}</td>
                      <td data-etiqueta="Saldo del lote" className="num kx-nowrap">{kgTexto(saldoKg)}{(saldoUnidades ?? 0) > 0 && m.lote?.presentacion && m.lote.presentacion !== 'granel' && <span className="kx-gris"><br />{saldoTexto(m.lote.presentacion, saldoUnidades, saldoKg)}</span>}</td>
                      <td data-etiqueta="Detalle">
                        {m.motivo && <div>«{m.motivo}»{ajuste && esCorreccion(m) ? <span className="kx-marca">corrige un error</span> : null}</div>}
                        {detalle && <div className={m.asignacion?.mision ? 'texto-verde' : 'detalle'}>{detalle}</div>}
                        {dobleDescuento && <div className="texto-rojo kx-aviso">Igual a una carga de este lote ({kgTexto(Math.abs(v))}): ¿doble descuento?</div>}
                        {!m.motivo && !detalle && !dobleDescuento && '—'}
                      </td>
                      <td data-etiqueta="Registró">{m.usuario?.nombre ?? '—'}</td>
                    </tr>
                  );
                })}
              </tbody>
              <tfoot>
                <tr className="kx-total">
                  <td colSpan={3}>Total del período ({filas.length} movimientos)</td>
                  <td data-etiqueta="Ingreso" className="num kx-nowrap texto-verde">{kgTexto(ie.ingresoKg)}</td>
                  <td data-etiqueta="Egreso" className="num kx-nowrap texto-rojo">{kgTexto(ie.egresoKg)}</td>
                  <td colSpan={3} />
                </tr>
              </tfoot>
            </table>
          </div>
        )}
        {filas.length > MOSTRAR && (
          <p className="kx-gris kx-pie">Se muestran {MOSTRAR} de {filas.length}. Acote las fechas o descargue el Excel para verlos todos.</p>
        )}
        <p className="kx-gris kx-pie">Incluye los lotes agotados. El saldo del lote es el que quedó justo después de cada movimiento.</p>
      </section>
    </section>
    </>
  );
}
