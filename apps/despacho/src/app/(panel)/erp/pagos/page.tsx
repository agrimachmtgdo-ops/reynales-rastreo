import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, MEDIOS, leerYo, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Decidir } from '../Controles';
import SelectTercero from '../SelectTercero';
import { anularPago, marcarPagado, registrarPago } from '../acciones';

export const dynamic = 'force-dynamic';

type Pago = {
  id: string; numero: number; tipo: string; tercero: string; beneficiario: string; origen_tipo: string | null; fecha: string;
  moneda: 'BOB' | 'USD'; monto: number; medio: string; nota: string | null; estado: string; registrado_por: string;
  aprobado_por: string | null; cuenta: string | null; referencia: string | null; motivo: string | null; puedo_aprobar: boolean; puedo_pagar: boolean;
};
type Origen = { valor: string; texto: string };

const FILTROS = [['', 'Todos'], ['registrado', 'Por aprobar'], ['aprobado', 'Por pagar'], ['pagado', 'Pagados']] as const;
const ORIGEN: Record<string, string> = { soya: 'Soya', compra: 'Compra', flete: 'Fletes', estiba: 'Estiba' };

/** ERP › Anticipos y pagos: se registran, se aprueban en dos niveles y solo al marcarse pagados bajan la deuda. */
export default async function PaginaPagos({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; estado?: string }> }) {
  const { ok, error, estado } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Anticipos y pagos" />;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <SinAcceso titulo="Anticipos y pagos" />;
  const registra = yo.registra || yo.fletes;
  const [{ data }, ters, lotes, compras, fletes, estiba] = await Promise.all([
    supabase.rpc('erp_pagos_lista', { p_estado: estado || null }),
    registra ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
    registra ? supabase.rpc('erp_soya_lotes') : Promise.resolve({ data: [] }),
    registra ? supabase.rpc('erp_compras_lista', { p_estado: 'recibida' }) : Promise.resolve({ data: [] }),
    registra ? supabase.rpc('erp_fletes_lista') : Promise.resolve({ data: [] }),
    yo.registra ? supabase.rpc('erp_estiba_lista') : Promise.resolve({ data: [] }),
  ]);
  const pagos = (data ?? []) as Pago[];
  type Doc = { id: string; numero: number; estado: string; proveedor?: string; transportista?: string; cuadrilla?: string; moneda?: string; monto?: number; total?: number };
  const origenes: Origen[] = [
    ...((lotes.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobado').map((d) => ({ valor: `soya|${d.id}`, texto: `Soya L-${d.numero} · ${d.proveedor} · ${monto(num(d.monto), (d.moneda ?? 'BOB') as 'BOB')}` })),
    ...((compras.data ?? []) as Doc[]).map((d) => ({ valor: `compra|${d.id}`, texto: `Compra ${d.numero} · ${d.proveedor} · ${monto(num(d.total), (d.moneda ?? 'BOB') as 'BOB')}` })),
    ...((fletes.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobada').map((d) => ({ valor: `flete|${d.id}`, texto: `Fletes F-${d.numero} · ${d.transportista} · ${monto(num(d.total), 'BOB')}` })),
    ...((estiba.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobada').map((d) => ({ valor: `estiba|${d.id}`, texto: `Estiba E-${d.numero} · ${d.cuadrilla} · ${monto(num(d.total), 'BOB')}` })),
  ];
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Pagos</p>
          <h1>Anticipos y pagos</h1>
          <p className="ayuda">Un anticipo deja saldo a favor; un pago no puede pasar lo que se debe. Hasta Bs 20.000 aprueba el Jefe administrativo financiero,
            desde Bs 20.000 el Gerente General; nadie aprueba lo que registró. Desde Bs 50.000 se paga por banco. La transferencia la hacen
            el Gerente General o el Jefe administrativo financiero y aquí la marcan como pagada.</p>
        </div>
      </div>
      <PestanasErp activa="pagos" />
      <Resultado ok={ok} error={error} />

      <div className="teso-filtros">
        <div className="segmento-estado">
          {FILTROS.map(([k, v]) => (
            <Link key={k} href={k ? `/erp/pagos?estado=${k}` : '/erp/pagos'} aria-current={(estado ?? '') === k ? 'page' : undefined}>{v}</Link>
          ))}
        </div>
      </div>

      <section className="tarjeta teso-tabla-tarjeta">
        {pagos.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay anticipos ni pagos con ese filtro.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>A quién</th><th>Concepto</th><th className="num">Monto</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {pagos.map((p) => (
                  <tr key={p.id}>
                    <td>{p.tipo === 'anticipo' ? 'A' : 'P'}-{p.numero}</td>
                    <td>{fechaCorta(p.fecha)}</td>
                    <td>{p.tercero}{p.beneficiario !== p.tercero ? <><br /><span className="ayuda">Se entrega a {p.beneficiario}</span></> : null}</td>
                    <td>{p.tipo === 'anticipo' ? 'Anticipo' : 'Pago'}{p.origen_tipo ? ` de ${ORIGEN[p.origen_tipo]}` : ''} · {MEDIOS[p.medio] ?? p.medio}
                      {p.cuenta ? <><br /><span className="ayuda">{p.cuenta}</span></> : null}
                      {p.referencia ? <><br /><span className="ayuda">Ref. {p.referencia}</span></> : null}
                      {p.nota ? <><br /><span className="ayuda">{p.nota}</span></> : null}</td>
                    <td className="num">{monto(num(p.monto), p.moneda)}</td>
                    <td><span className="teso-chip">{ESTADOS[p.estado] ?? p.estado}</span>
                      <br /><span className="ayuda">Registró {p.registrado_por}{p.aprobado_por ? ` · aprobó ${p.aprobado_por}` : ''}</span>
                      {p.motivo ? <><br /><span className="ayuda">{p.motivo}</span></> : null}</td>
                    <td>
                      {p.estado === 'registrado' && p.puedo_aprobar && <Decidir clase="pago" id={p.id} volver="/erp/pagos" />}
                      {p.estado === 'aprobado' && p.puedo_pagar && (
                        <form action={marcarPagado} className="erp-decidir">
                          <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" />
                          {p.medio !== 'efectivo' && <input name="referencia" required placeholder="N° de transferencia o cheque" aria-label="Referencia" maxLength={80} />}
                          <button className="boton boton-chico">Marcar pagado</button>
                        </form>
                      )}
                      {['registrado', 'aprobado'].includes(p.estado) && (yo.registra || p.puedo_pagar) && (
                        <form action={anularPago} className="erp-decidir">
                          <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" />
                          <input name="motivo" required placeholder="Motivo" aria-label="Motivo de la anulación" maxLength={300} />
                          <button className="boton boton-chico peligro">Anular</button>
                        </form>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {registra && (
        <section className="tarjeta">
          <h2>Registrar anticipo o pago</h2>
          <form action={registrarPago} className="formulario-pedido">
            <input type="hidden" name="volver" value="/erp/pagos" />
            <div className="rejilla">
              <label>Tipo<select name="tipo"><option value="pago">Pago de deuda</option><option value="anticipo">Anticipo</option></select></label>
              <SelectTercero terceros={(ters.data ?? []) as never[]} etiqueta="Proveedor, transportista o cuadrilla" />
              <SelectTercero terceros={(ters.data ?? []) as never[]} nombre="beneficiario" etiqueta="Se entrega a (si es otro, p. ej. el chofer)" rol="chofer" requerido={false} />
              <label>Aplicar a (opcional)
                <select name="origen" defaultValue="">
                  <option value="">—</option>
                  {origenes.map((o) => <option key={o.valor} value={o.valor}>{o.texto}</option>)}
                </select>
              </label>
              <label>Moneda<select name="moneda"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
              <label>Monto<input name="monto" required inputMode="decimal" /></label>
              <label>Medio<select name="medio">{Object.entries(MEDIOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
              <label>Fecha<input type="date" name="fecha" defaultValue={hoy} required /></label>
              <label>Nota<input name="nota" maxLength={300} /></label>
            </div>
            <button className="boton">Registrar</button>
          </form>
        </section>
      )}
    </div>
  );
}
