'use client';
import Link from 'next/link';
import { useState } from 'react';
import { BarraFiltros, Buscador, EncabezadoListado, Etiqueta, Indicadores, MenuFila, Selector, TarjetaListado } from '@/componentes/listado/Listado';
import { fechaCorta } from '@/lib/tesoreria';
import {
  bs, estadoCobro, estadoComercial, estadoSalida, filtrarNotas, FILTROS_ESTADO, indicadoresNotas, MODALIDADES, notaVigente, numeroFactura, PERIODOS_NOTA, sacosNota, textoPago,
  type EstadoSeparado, type FiltroNotas, type NotaLista, type YoVl,
} from '@/lib/ventaLocal';
import Ayuda from '../Ayuda';

const RUTA = '/erp/ventas-locales';
const ICONOS = {
  importe: 'M2 6h20v12H2zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM6 12h.01M18 12h.01',
  notas: 'M6 2h9l4 4v16l-3-2-2 2-2-2-2 2-2-2-3 2zM9 9h6M9 13h6',
  sacos: 'M9 7L6.5 3h11L15 7M8 7h8M9 7C3 13 3 21 8 21.5h8c5-.5 5-8.5-1-14.5M9 17h6',
  salida: 'M2 6h12v11H2zM14 10h4l4 4v3h-8M6.5 17a2 2 0 1 0 0 4 2 2 0 0 0 0-4M18 17a2 2 0 1 0 0 4 2 2 0 0 0 0-4',
};

export type NotaDeLista = NotaLista & { id: string; planta: string; documento: string | null; ocasional: boolean; modalidad: string; plazo_dias: number; descuento_max_pct: number };

const Estado = ({ e }: { e: EstadoSeparado }) => e.clave === 'no_corresponde' ? <span className="ls-na">{e.texto}</span> : <Etiqueta tono={e.tono}>{e.clave === 'salio' ? <span aria-hidden="true">✓</span> : null}{e.texto}</Etiqueta>;
const Rotulo = ({ children }: { children: string }) => <span className="ls-rotulo">{children}</span>;

/**
 * Lista de Ventas locales de Yacuiba (rediseño 23-dic-2026). Recibe las notas que el usuario ya puede ver y filtra en el equipo:
 * lo que se busca no viaja en la dirección de la página. Planta, periodo y estado sí quedan en ella, para volver a la misma vista.
 */
export default function ListadoNotas({ notas, plantas, yo, hoy, inicial, error }: {
  notas: NotaDeLista[]; plantas: { unidad_id: string; planta: string }[]; yo: YoVl; hoy: string; inicial: Omit<FiltroNotas, 'texto'>; error: string | null;
}) {
  const [f, setF] = useState<FiltroNotas>({ ...inicial, texto: '' });
  const cambiar = (parte: Partial<FiltroNotas>) => {
    const n = { ...f, ...parte };
    setF(n);
    const q = new URLSearchParams();
    q.set('planta', n.unidad || 'todas');
    if (n.periodo !== 'abiertas') q.set('ver', n.periodo);
    if (n.estado) q.set('estado', n.estado);
    window.history.replaceState(null, '', `${RUTA}?${q}`);
  };
  const visibles = filtrarNotas(notas, f, hoy);
  const t = indicadoresNotas(visibles);
  const dePlanta = f.unidad ? notas.filter((n) => n.unidad_id === f.unidad) : notas;
  const cuantas = (estado: string) => dePlanta.filter((n) => n.estado === estado).length;
  const porAprobar = cuantas('por_aprobar');
  const porCobrar = cuantas('por_cobrar');
  const conPlanta = (ruta: string) => `${ruta}${f.unidad ? `?planta=${f.unidad}` : ''}`;
  const conFiltros = f.texto.trim() !== '' || f.estado !== '';

  return (
    <div className="ls">
      <EncabezadoListado
        migas={['Comercial y Ventas', 'Ventas locales', plantas.find((p) => p.unidad_id === f.unidad)?.planta ?? 'Todas las plantas']} titulo="Ventas locales"
        ayuda={<Ayuda>
          <p>El vendedor registra la nota con el precio de lista de la planta; puede descontar hasta {yo.descuento_max.toLocaleString('es-BO')} %. Un descuento mayor, o un crédito fuera del límite del cliente, lo aprueba gerencia.</p>
          <p>Al contado, la contadora cobra (efectivo, QR o transferencia) antes de cargar. A crédito (15 o 30 días), la nota queda como cuenta por cobrar del ERP.</p>
          <p>Cada planta lleva su numeración. La nota no suma IVA: la factura, si el cliente la pide, se emite en el otro sistema y se anota su número.</p>
        </Ayuda>}
      >
        {yo.cobra && <Link className="boton secundario" href={conPlanta(`${RUTA}/caja`)}>Caja del día{porCobrar ? ` (${porCobrar})` : ''}</Link>}
        {yo.carga && <Link className="boton secundario" href={conPlanta(`${RUTA}/carga`)}>Carga de almacén</Link>}
        {yo.porteria && <Link className="boton secundario" href="/porteria#pt-vl">Portería</Link>}
        {(!yo.cobra || yo.fija_precios || yo.configura) && <Link className="boton secundario" href={`${RUTA}/precios`}>Precios y plantas</Link>}
        {yo.vende && <Link className="boton" href={`${RUTA}?nuevo=nota${f.unidad ? `&planta=${f.unidad}` : ''}`}>+ Nueva nota</Link>}
      </EncabezadoListado>

      {!error && <Indicadores etiqueta="Resumen de las notas visibles" lista={[
        { nombre: 'Importe de notas', valor: bs(t.importe), icono: ICONOS.importe },
        { nombre: 'Notas visibles', valor: t.notas.toLocaleString('es-BO'), icono: ICONOS.notas, nota: t.sinEfecto ? `${t.sinEfecto} sin efecto` : undefined },
        { nombre: 'Sacos', valor: t.sacos.toLocaleString('es-BO'), icono: ICONOS.sacos, nota: t.aGranel ? `${t.aGranel} ${t.aGranel === 1 ? 'nota' : 'notas'} a granel` : undefined },
        { nombre: 'Con salida', valor: t.conSalida.toLocaleString('es-BO'), icono: ICONOS.salida },
      ]} />}

      <TarjetaListado>
        <BarraFiltros conFiltros={conFiltros} limpiar={() => cambiar({ texto: '', estado: '' })}>
          <Buscador valor={f.texto} cambiar={(texto) => setF({ ...f, texto })} texto="Nota, cliente, vendedor o factura" />
          <Selector etiqueta="Periodo" valor={f.periodo} cambiar={(periodo) => cambiar({ periodo })} opciones={Object.entries(PERIODOS_NOTA).map(([valor, p]) => ({ valor, texto: p.texto }))} />
          {plantas.length > 1 && <Selector etiqueta="Planta" valor={f.unidad} cambiar={(unidad) => cambiar({ unidad })} opciones={[{ valor: '', texto: 'Todas las plantas' }, ...plantas.map((p) => ({ valor: p.unidad_id, texto: p.planta }))]} />}
          <Selector etiqueta="Estado" valor={f.estado} cambiar={(estado) => cambiar({ estado })} opciones={[{ valor: '', texto: 'Todos los estados' }, ...FILTROS_ESTADO]} />
        </BarraFiltros>
        {error ? <p role="alert" className="ls-vacio">{error}</p>
          : visibles.length === 0 ? <p className="ls-vacio">{conFiltros ? 'No hay coincidencias. Pruebe con otros filtros.' : f.periodo === 'abiertas' ? 'No hay notas abiertas. Para ver las terminadas, elija un periodo.' : 'No hay notas en este periodo.'}</p> : (
            <table className="ls-tabla" aria-label="Notas de venta local">
              <thead><tr><th>Nota</th><th>Cliente</th><th>Entrega y condición</th><th className="num">Sacos</th><th className="num">Total</th><th>Venta</th><th>Cobro</th><th>Despacho</th><th className="acciones">Acciones</th></tr></thead>
              <tbody>
                {visibles.map((n) => {
                  const cobro = estadoCobro(n);
                  const factura = numeroFactura(n.factura_numero);
                  return (
                    <tr key={n.id} className={notaVigente(n.estado) ? undefined : 'ls-sin-efecto'}>
                      <td className="ls-orden-1"><Link className="ls-codigo" href={`${RUTA}?id=${n.id}`}>{n.codigo}</Link><small>{f.unidad ? '' : `${n.planta} · `}{fechaCorta(n.fecha)}</small></td>
                      <td className="ls-orden-2">{n.cliente}<small><span className="ls-junto">{n.documento ?? 'Sin NIT o CI'}</span>{n.ocasional ? ' · ocasional' : ''}</small></td>
                      <td className="ls-orden-4">{MODALIDADES[n.modalidad] ?? n.modalidad}<small>{textoPago(n.forma_pago, n.plazo_dias)}{factura ? <> · <span className="ls-junto">factura {factura}</span></> : null}</small></td>
                      <td className="num ls-orden-5"><Rotulo>Sacos</Rotulo>{sacosNota(Number(n.sacos))}</td>
                      <td className="num ls-total ls-orden-3"><strong>{bs(Number(n.total))}</strong>{Number(n.descuento_max_pct) > 0 ? <small>desc. hasta {Number(n.descuento_max_pct).toLocaleString('es-BO')} %</small> : null}</td>
                      <td className="ls-orden-6"><Rotulo>Venta</Rotulo><Estado e={estadoComercial(n)} />{n.vendedor ? <small>{n.vendedor}</small> : null}</td>
                      <td className="ls-orden-7"><Rotulo>Cobro</Rotulo><Estado e={cobro} />{cobro.clave === 'con_saldo' ? <small>{bs(Number(n.saldo))}</small> : null}</td>
                      <td className="ls-orden-8"><Rotulo>Despacho</Rotulo><Estado e={estadoSalida(n)} /></td>
                      <td className="acciones ls-orden-9">
                        <div className="ls-fila-acciones">
                          <Link className="boton secundario" aria-label={`Ver la nota ${n.codigo}`} href={`${RUTA}?id=${n.id}`}>Ver</Link>
                          {notaVigente(n.estado) && <MenuFila etiqueta={`Más acciones de la nota ${n.codigo}`}><Link href={`${RUTA}/${n.id}/imprimir`}>Imprimir nota</Link></MenuFila>}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
              <tfoot>
                <tr>
                  <td colSpan={3}>{t.notas} {t.notas === 1 ? 'nota' : 'notas'}</td>
                  <td className="num"><Rotulo>Sacos</Rotulo>{t.sacos.toLocaleString('es-BO')}</td>
                  <td className="num ls-total">{bs(t.importe)}</td>
                  <td colSpan={4} className="ls-relleno"></td>
                </tr>
              </tfoot>
            </table>
          )}
      </TarjetaListado>
      <p className="ls-pie">
        {porAprobar + porCobrar > 0 && <>Pendientes de la planta elegida: {[porAprobar ? `${porAprobar} por aprobar` : '', porCobrar ? `${porCobrar} por cobrar` : ''].filter(Boolean).join(' y ')}. </>}
        «Salió» indica la salida de planta, no el cobro. El cobro sale del saldo registrado en Tesorería. Anuladas y rechazadas no suman importe ni sacos, y las ventas a granel suman solo su importe.
      </p>
    </div>
  );
}
