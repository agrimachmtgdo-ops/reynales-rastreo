import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, FORMAS_PAGO, leerYo, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import Condicional from '../Condicional';
import CifraViva from '../CifraViva';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import SelectTercero from '../SelectTercero';
import type { OpcionesCompra } from '@/lib/controlDocumental';
import CamposClasificacion from './CamposClasificacion';
import { anularCompra, recibirCompra, registrarCompra } from '../acciones';

export const dynamic = 'force-dynamic';

type Compra = {
  id: string; numero: number; fecha: string; proveedor: string; area: string | null; solicitante: string | null; con_oc: boolean;
  moneda: 'BOB' | 'USD'; forma_pago: string; plazo_dias: number | null; con_factura: boolean; factura_numero: string | null;
  total: number; estado: string; registrado_por: string; motivo: string | null; pagado: number; puedo_aprobar: boolean;
  tipo?: 'bien' | 'servicio'; recibido?: number;
};

const FILTROS = [['', 'Todas'], ['registrada', 'Por aprobar'], ['aprobada', 'Por recibir'], ['parcial', 'Parciales'], ['recibida', 'Recibidas'], ['anulada', 'Anuladas']] as const;

/** ERP › Compras de insumos y servicios: orden de compra cuando corresponde, firma en dos niveles y la deuda nace al recibir. */
export default async function PaginaCompras({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; estado?: string; nuevo?: string }> }) {
  const { ok, error, estado, nuevo } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Compras" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <><AvisoLectura /><SinAcceso titulo="Compras" /></>;
  const [{ data }, { data: ters }, opc] = await Promise.all([
    completasRpc(supabase, 'erp_compras_lista', { p_estado: estado || null }),
    yo.registra ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
    nuevo === '1' ? supabase.rpc('erp_compra_opciones') : Promise.resolve({ data: null }),
  ]);
  const opciones = opc.data as OpcionesCompra | null;
  const compras = (data ?? []) as Compra[];
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

  const terceros = (ters ?? []) as never[];

  if (nuevo === '1' && yo.registra) {
    return (
      <>
      <AvisoLectura />
      <PaginaFormulario volver="/erp/compras" origen="Compras" titulo="Nueva compra" action={registrarCompra}
        ayuda="Insumos o servicios. Un bien lo recibe Producción al llegar a planta (también por partes); la deuda nace por lo que llega."
        resumen={<>
          <h2>Total de la compra</h2>
          <CifraViva modo="lineas" filas={5} campoMoneda="moneda" grande />
          <Fila k="Deuda" v="Al confirmar la recepción" />
          <NotaFirma>Hasta Bs 20.000 aprueba el jefe adm. financiero; desde Bs 20.000, el Gerente General. Nadie aprueba lo que registró.</NotaFirma>
          <BotonesResumen texto="Registrar compra" volver="/erp/compras" />
        </>}>
        <input type="hidden" name="volver" value="/erp/compras" />
        <Seccion n={1} titulo="Proveedor y condiciones">
          <div className="erp-rejilla">
            <div className="ancho"><Segmentado nombre="tipo" etiqueta="Tipo" opciones={[['bien', 'Bien que entra a planta'], ['servicio', 'Servicio']]} valor="bien" /></div>
            <div className="erp-campo ancho"><SelectTercero terceros={terceros} etiqueta="Proveedor" rol="proveedor" /></div>
            <label className="erp-campo">Fecha<input type="date" name="fecha" defaultValue={hoy} required /></label>
            <label className="erp-campo">Área <span className="erp-obligatorio">opcional</span><input name="area" maxLength={80} placeholder="Ej.: Planta, Mantenimiento" /></label>
            <label className="erp-campo">Solicitante <span className="erp-obligatorio">opcional</span><input name="solicitante" maxLength={80} /></label>
            <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} valor="BOB" />
            <div className="ancho"><Segmentado nombre="forma_pago" etiqueta="Forma de pago" opciones={Object.entries(FORMAS_PAGO) as [string, string][]} valor="contado" /></div>
            <Condicional campo="forma_pago" valores={['credito']}>
              <label className="erp-campo">Plazo en días<input name="plazo_dias" type="number" required min={0} max={365} placeholder="30" /></label>
            </Condicional>
          </div>
        </Seccion>
        {opciones ? <Seccion n={2} titulo="Categoría" nota="Define qué documentos se piden para pagar"><CamposClasificacion opciones={opciones} /></Seccion> : null}
        <Seccion n={opciones ? 3 : 2} titulo="Detalle" nota="Hasta 5 líneas">
          <div className="erp-tabla-envoltura">
            <table className="erp-lineas">
              <thead><tr><th style={{ width: '46%' }}>Descripción</th><th>Cantidad</th><th>Unidad</th><th>Precio unitario</th></tr></thead>
              <tbody>
                {Array.from({ length: 5 }, (_, i) => (
                  <tr key={i}>
                    <td><input name={`desc_${i}`} required={i === 0} maxLength={200} aria-label={`Descripción ${i + 1}`} placeholder={i === 0 ? 'Ej.: Bolsas de polipropileno 50 kg' : undefined} /></td>
                    <td><input name={`cant_${i}`} inputMode="decimal" aria-label={`Cantidad ${i + 1}`} /></td>
                    <td><input name={`unid_${i}`} maxLength={20} aria-label={`Unidad ${i + 1}`} /></td>
                    <td><input name={`precio_${i}`} inputMode="decimal" aria-label={`Precio ${i + 1}`} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Seccion>
        <Seccion n={opciones ? 4 : 3} titulo="Documentos">
          <div className="erp-rejilla">
            <label className="erp-casilla"><input type="checkbox" name="con_oc" value="si" /> Con orden de compra</label>
            <label className="erp-casilla"><input type="checkbox" name="con_factura" value="si" /> Con factura</label>
            <div className="ancho">
              <Condicional campo="con_factura" valores={['si']}>
                <label className="erp-campo">N° de factura <span className="erp-obligatorio">si ya la tiene</span><input name="factura_numero" maxLength={40} /></label>
              </Condicional>
            </div>
            <label className="erp-campo ancho">Nota <span className="erp-obligatorio">opcional</span><textarea name="nota" maxLength={500} rows={2} /></label>
          </div>
        </Seccion>
      </PaginaFormulario>
      </>
    );
  }

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Compras y órdenes" ayuda="Insumos y servicios: orden de compra cuando corresponde, firma en dos niveles y deuda al recibir.">
        {yo.registra && <Link href="/erp/compras?nuevo=1" className="boton erp-boton-link">Nueva compra</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>Hasta Bs 20.000 aprueba el Jefe administrativo financiero; desde Bs 20.000, el Gerente General. Nadie aprueba lo que registró.</p>
        <p>Una compra aprobada queda por recibir. Un bien lo confirma Producción al llegar a planta; si llega incompleto queda Parcial y la deuda nace solo por lo que llegó. Un servicio lo confirma administración.</p>
        <p>Si lo que falta ya no llegará, la contadora cierra el saldo pendiente con su motivo (en el detalle de la compra). Una compra con pagos ya no se puede anular.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <div className="erp-filtros">
        <nav className="segmento-estado" aria-label="Filtrar por estado">
          {FILTROS.map(([k, v]) => (
            <Link key={k} href={k ? `/erp/compras?estado=${k}` : '/erp/compras'} aria-current={(estado ?? '') === k ? 'page' : undefined}>{v}</Link>
          ))}
        </nav>
      </div>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        {compras.length === 0 ? <p className="erp-vacio">No hay compras con ese filtro.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>Proveedor</th><th>Condición</th><th className="num">Total</th><th className="num">Pagado</th><th>Estado</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
              <tbody>
                {compras.map((c) => {
                  const codigo = `${c.con_oc ? 'OC' : 'C'}-${c.numero}`;
                  const puedeAnular = num(c.pagado) === 0 && ((c.estado === 'registrada' && yo.registra) || (['aprobada', 'parcial', 'recibida'].includes(c.estado) && yo.paga));
                  return (
                    <tr key={c.id}>
                      <td><Link href={`/erp/compras/${c.id}`}><strong>{codigo}</strong></Link>
                        <span className="erp-secundario">{c.tipo === 'servicio' ? 'Servicio' : 'Bien'}</span></td>
                      <td>{fechaCorta(c.fecha)}</td>
                      <td>{c.proveedor}<span className="erp-secundario">{[c.area, c.solicitante].filter(Boolean).join(' · ') || `Registró ${c.registrado_por}`}</span></td>
                      <td>{FORMAS_PAGO[c.forma_pago] ?? c.forma_pago}{c.plazo_dias ? ` ${c.plazo_dias} días` : ''}
                        <span className="erp-secundario">{c.con_factura ? `Factura${c.factura_numero ? ` ${c.factura_numero}` : ''}` : 'Sin factura'}</span></td>
                      <td className="num"><strong>{monto(num(c.total), c.moneda)}</strong></td>
                      <td className="num">{num(c.pagado) > 0 ? monto(num(c.pagado), c.moneda) : '—'}</td>
                      <td><Chip tono={tonoEstado(c.estado)}>{ESTADOS[c.estado] ?? c.estado}</Chip>
                        {c.estado === 'parcial' ? <span className="erp-secundario">Llegó {monto(num(c.recibido), c.moneda)}</span> : null}{c.motivo ? <span className="erp-secundario">{c.motivo}</span> : null}</td>
                      <td>
                        <div className="erp-acciones-fila">
                          {c.estado === 'registrada' && c.puedo_aprobar && <Decidir clase="compra" id={c.id} volver="/erp/compras" que={`la compra ${codigo}`} />}
                          {['aprobada', 'parcial'].includes(c.estado) && yo.registra && (
                            <form action={recibirCompra}>
                              <input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value="/erp/compras" />
                              <Confirmar texto={c.estado === 'parcial' ? 'Recibir lo que falta' : 'Recibido'} claseBoton={c.tipo === 'servicio' ? 'boton boton-chico' : 'boton boton-chico secundario'}
                                titulo={`Confirmar la recepción de ${codigo}`}
                                detalle={c.estado === 'parcial'
                                  ? `Llegó todo lo que faltaba: la deuda con ${c.proveedor} sube a ${monto(num(c.total), c.moneda)}.`
                                  : `Todo llegó: la compra pasa a ser deuda con ${c.proveedor} por ${monto(num(c.total), c.moneda)}.${c.tipo === 'servicio' ? '' : ' Lo usual es que Producción la confirme en Recepciones.'}`}
                                confirmar="Confirmar recepción">
                                {c.con_factura ? (
                                  <label className="erp-campo">N° de factura<input name="factura_numero" defaultValue={c.factura_numero ?? ''} maxLength={40} /></label>
                                ) : null}
                              </Confirmar>
                            </form>
                          )}
                          <Menu>
                            <Link href={`/erp/compras/${c.id}`}>{c.con_oc ? 'Ver e imprimir la orden de compra' : 'Ver el detalle'}</Link>
                            {puedeAnular && (
                              <form action={anularCompra}>
                                <input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value="/erp/compras" />
                                <Confirmar texto="Anular compra" peligro motivo titulo={`Anular la compra ${codigo}`}
                                  detalle="La compra queda anulada y no genera deuda. Esto no se puede deshacer." confirmar="Anular" />
                              </form>
                            )}
                          </Menu>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
