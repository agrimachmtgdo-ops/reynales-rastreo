import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, kilos, leerYo, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, tonoEstado } from '../Controles';
import { Fila, NotaFirma, Segmentado } from '../Formulario';
import CifraViva from '../CifraViva';
import Confirmar from '../Confirmar';
import BotonEnviar from '../Envio';
import { proponerPrecio, registrarAjuste } from '../acciones';
import Partes from './Partes';
import type { FichaObligacion } from '@/lib/recorridoCompras';

export const dynamic = 'force-dynamic';

type Lote = {
  id: string; numero: number; tercero_id: string; proveedor: string; producto: string; estado: string; camiones: number; kilos: number;
  desde: string | null; hasta: string | null; moneda: 'BOB' | 'USD' | null; precio_t: number | null; monto: number | null;
  ajustes_pendientes: number; pagado: number; rau_copia: boolean; nota: string | null; precio_registrado_por: string | null;
  rechazo_motivo: string | null; puedo_aprobar: boolean;
};
type Camion = { recepcion_id: string; fecha: string; placa: string | null; guia: string | null; ticket: string | null; neto_kg: number; descuento_kg: number; kilos: number };
type Ajuste = { id: string; tipo: string; valor: number; monto: number; motivo: string; estado: string; registrado_por: string; registrado_en: string; rechazo_motivo: string | null; puedo_aprobar: boolean };

const MONEDAS = [['BOB', 'Bolivianos'], ['USD', 'Dólares']] as const;
const TIPOS_AJUSTE = [['precio', 'Nuevo precio por tonelada'], ['kilos', 'Kilos (+ o −)']] as const;

/** ERP › Soya por lote: los camiones cerrados en báscula entran solos; el precio se negocia por lote y lo aprueba el Gerente General. */
export default async function PaginaSoya({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; lote?: string }> }) {
  const { ok, error, lote: abierto } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Soya por lote" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <><AvisoLectura /><SinAcceso titulo="Soya por lote" /></>;
  await supabase.rpc('erp_soya_sincronizar');
  const { data } = await supabase.rpc('erp_soya_lotes');
  const lotes = (data ?? []) as Lote[];
  const sel = lotes.find((l) => l.id === abierto);
  // La ficha de partes es de F4: sin su migración, la pantalla queda como antes.
  const [camiones, ajustes, ficha] = sel
    ? await Promise.all([supabase.rpc('erp_soya_lote_camiones', { p_lote: sel.id }), supabase.rpc('erp_soya_lote_ajustes', { p_lote: sel.id }), supabase.rpc('erp_compras_obligacion', { p_tipo: 'soya', p_id: sel.id })])
    : [{ data: [] }, { data: [] }, { data: null }];
  const obligacion = ficha.data as FichaObligacion | null;
  const rechazado = sel?.estado === 'en_precio' && sel.precio_t === null;
  const listaAjustes = (ajustes.data ?? []) as Ajuste[];
  const listaCamiones = (camiones.data ?? []) as Camion[];
  const toneladas = sel ? num(sel.kilos) / 1000 : 0;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Soya por lote" ayuda="Elija un lote para ver sus camiones y registrar o aprobar el precio negociado." />
      <ComoFunciona>
        <p>Cada camión de soya cerrado en báscula entra solo al lote abierto de su proveedor. Al registrar el precio, el lote se cierra;
          los camiones siguientes abren un lote nuevo.</p>
        <p>La deuda nace cuando el Gerente General aprueba el precio. Sin factura: respaldan la boleta de pesaje y la copia del RAU.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <div className="erp-dos">
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Lotes</h2><span className="ayuda">{lotes.length} {lotes.length === 1 ? 'lote' : 'lotes'}</span></div>
          {lotes.length === 0 ? <p className="erp-vacio">Todavía no hay soya recibida.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Lote</th><th className="num">Camiones</th><th className="num">Kilos</th><th className="num">Monto</th><th>Estado</th></tr></thead>
                <tbody>
                  {lotes.map((l) => (
                    <tr key={l.id} className={l.id === abierto ? 'seleccionada' : undefined} aria-current={l.id === abierto ? 'true' : undefined}>
                      <td>
                        <Link href={`/erp/soya?lote=${l.id}`}><strong>L-{l.numero}</strong> · {l.proveedor}</Link>
                        <span className="erp-secundario">{l.producto}</span>
                      </td>
                      <td className="num">{l.camiones}</td>
                      <td className="num">{kilos(num(l.kilos))}</td>
                      <td className="num">
                        {l.monto && l.moneda ? monto(num(l.monto), l.moneda) : '—'}
                        {l.moneda && num(l.pagado) > 0 ? <span className="erp-secundario">Pagado {monto(num(l.pagado), l.moneda)}</span> : null}
                      </td>
                      <td>
                        {l.estado === 'en_precio' && l.precio_t === null ? <Chip tono="error">Precio por corregir</Chip> : <Chip tono={tonoEstado(l.estado)}>{ESTADOS[l.estado] ?? l.estado}</Chip>}
                        {l.ajustes_pendientes > 0 && <Chip tono="espera">Ajuste por aprobar</Chip>}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>

        {!sel ? (
          <section className="erp-tarjeta"><p className="erp-vacio">Elija un lote de la lista para ver su detalle.</p></section>
        ) : (
          <section className="erp-tarjeta" style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
            <div>
              <h2 style={{ fontSize: 18, margin: 0 }}>Lote L-{sel.numero} · {sel.proveedor}</h2>
              <p className="ayuda" style={{ margin: '4px 0 0' }}>{sel.producto}{sel.camiones > 0 ? ` · ${sel.camiones} camiones del ${fechaCorta(sel.desde)} al ${fechaCorta(sel.hasta)}` : ''} · <Link href={`/erp/documento?tipo=soya&id=${sel.id}`}>Pagos y documentos</Link></p>
            </div>
            <div>
              <Fila k={sel.estado === 'aprobado' ? 'Kilos a pagar' : 'Kilos sin precio aprobado'} v={kilos(num(sel.kilos))} />
              <Fila k="Precio por tonelada" v={sel.precio_t && sel.moneda ? monto(num(sel.precio_t), sel.moneda) : '—'} />
              <Fila k="Monto" v={sel.monto && sel.moneda ? monto(num(sel.monto), sel.moneda) : 'Sin determinar'} />
              {sel.moneda && num(sel.pagado) > 0 ? <Fila k="Pagado" v={monto(num(sel.pagado), sel.moneda)} /> : null}
              <Fila k="Copia del RAU" v={sel.rau_copia ? 'Recibida' : 'No registrada'} />
              {sel.nota ? <Fila k="Nota" v={sel.nota} /> : null}
            </div>

            {sel.rechazo_motivo && <div className="erp-aviso error">Precio rechazado: {sel.rechazo_motivo}</div>}

            {sel.estado === 'en_precio' && !rechazado && (
              <div className="erp-aviso espera" style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                <span>Espera aprobación. Precio propuesto por {sel.precio_registrado_por}: {sel.moneda && monto(num(sel.precio_t), sel.moneda)} por tonelada
                  = <strong>{sel.moneda && monto(Math.round(num(sel.kilos) * num(sel.precio_t) / 10) / 100, sel.moneda)}</strong>.</span>
                {sel.puedo_aprobar ? <Decidir clase="soya_precio" id={sel.id} volver="/erp/soya" que={`el precio del lote L-${sel.numero}`} /> : <span>Lo aprueba el Gerente General.</span>}
              </div>
            )}

            {obligacion && <Partes o={obligacion} numero={sel.numero} abierto={sel.estado === 'abierto' && num(sel.kilos) > 0} corrige={rechazado && !!obligacion.origen_id} registra={yo.registra} />}

            {(sel.estado === 'abierto' || (rechazado && !obligacion?.origen_id)) && num(sel.kilos) > 0 && yo.registra && (
              <form action={proponerPrecio} className="erp-formulario" style={{ borderTop: '1px solid var(--e-borde)', paddingTop: 16 }}>
                <input type="hidden" name="lote" value={sel.id} /><input type="hidden" name="volver" value="/erp/soya" />
                <h3 style={{ margin: 0, fontSize: 15 }}>Precio negociado del lote</h3>
                <div className="erp-rejilla">
                  <Segmentado nombre="moneda" etiqueta="Moneda" opciones={MONEDAS} valor="BOB" />
                  <label className="erp-campo">Precio por tonelada<input name="precio" required inputMode="decimal" /></label>
                  <label className="erp-campo ancho">Nota <span className="erp-obligatorio">opcional</span><input name="nota" maxLength={300} /></label>
                </div>
                <label className="erp-casilla"><input type="checkbox" name="rau" value="si" /> Tengo la copia del RAU del productor</label>
                <div className="erp-resumen-fila" style={{ alignItems: 'baseline' }}>
                  <span>Monto del lote ({toneladas.toLocaleString('es-BO', { maximumFractionDigits: 3 })} t)</span>
                  <CifraViva modo="por" campo="precio" factor={toneladas} campoMoneda="moneda" grande />
                </div>
                <NotaFirma>Al registrar el precio el lote deja de recibir camiones y espera la aprobación del Gerente General.</NotaFirma>
                <div>
                  <Confirmar texto="Registrar precio" claseBoton="boton" titulo={`Registrar el precio del lote L-${sel.numero}`}
                    detalle="El lote deja de recibir camiones y pasa a esperar la aprobación del Gerente General. Revise el precio y la moneda antes de confirmar."
                    confirmar="Registrar precio" />
                </div>
              </form>
            )}

            {sel.estado === 'aprobado' && yo.registra && (
              <form action={registrarAjuste} className="erp-formulario" style={{ borderTop: '1px solid var(--e-borde)', paddingTop: 16 }}>
                <input type="hidden" name="lote" value={sel.id} /><input type="hidden" name="volver" value="/erp/soya" />
                <h3 style={{ margin: 0, fontSize: 15 }}>Ajuste del lote</h3>
                <Segmentado nombre="tipo" etiqueta="Qué cambia" opciones={TIPOS_AJUSTE} valor="precio" />
                <div className="erp-rejilla">
                  <label className="erp-campo">Valor<input name="valor" required inputMode="decimal" /></label>
                  <label className="erp-campo">Motivo<input name="motivo" required maxLength={300} /></label>
                </div>
                <NotaFirma>El ajuste lo aprueba el Gerente General.</NotaFirma>
                <div><BotonEnviar texto="Registrar ajuste" className="boton secundario" /></div>
              </form>
            )}

            {listaAjustes.length > 0 && (
              <div>
                <h3 style={{ margin: '0 0 4px', fontSize: 15 }}>Ajustes</h3>
                <ul className="erp-lista-simple">
                  {listaAjustes.map((a) => (
                    <li key={a.id}>
                      <span>
                        {a.tipo === 'precio' ? `Precio ${num(a.valor).toLocaleString('es-BO')} por t` : `Kilos ${num(a.valor) > 0 ? '+' : ''}${num(a.valor).toLocaleString('es-BO')}`}
                        {' '}= {sel.moneda && monto(num(a.monto), sel.moneda)}
                        <span className="erp-secundario">{fechaCorta(a.registrado_en)} · {a.registrado_por} · {a.motivo}{a.rechazo_motivo ? ` · Rechazo: ${a.rechazo_motivo}` : ''}</span>
                      </span>
                      <span className="erp-acciones-fila">
                        <Chip tono={tonoEstado(a.estado)}>{ESTADOS[a.estado] ?? a.estado}</Chip>
                        {a.estado === 'propuesto' && a.puedo_aprobar && <Decidir clase="soya_ajuste" id={a.id} volver="/erp/soya" que="el ajuste" />}
                      </span>
                    </li>
                  ))}
                </ul>
              </div>
            )}

            {!obligacion?.origen_id && <div>
              <h3 style={{ margin: '0 0 8px', fontSize: 15 }}>Camiones</h3>
              <div className="erp-tabla-envoltura" style={{ border: '1px solid var(--e-borde)', borderRadius: 10 }}>
                <table className="erp-tabla">
                  <thead><tr><th>Fecha</th><th>Placa</th><th>Boleta</th><th className="num">Neto</th><th className="num">Desc.</th><th className="num">A pagar</th></tr></thead>
                  <tbody>
                    {listaCamiones.length === 0 ? <tr><td colSpan={6} className="erp-vacio">Sin camiones.</td></tr> : listaCamiones.map((c) => (
                      <tr key={c.recepcion_id}>
                        <td>{fechaCorta(c.fecha)}</td>
                        <td>{c.placa ?? '—'}{c.guia ? <span className="erp-secundario">Guía {c.guia}</span> : null}</td>
                        <td>{c.ticket ?? '—'}</td>
                        <td className="num">{kilos(num(c.neto_kg))}</td><td className="num">{kilos(num(c.descuento_kg))}</td><td className="num">{kilos(num(c.kilos))}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>}
          </section>
        )}
      </div>
    </>
  );
}
