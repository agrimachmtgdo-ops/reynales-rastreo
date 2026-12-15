import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, leerYo, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Decidir } from '../Controles';
import { liquidarFletes } from '../acciones';

export const dynamic = 'force-dynamic';

type Pendiente = { asignacion_id: string; tercero_id: string | null; transportista: string; mision: string; placa: string | null; conductor: string | null; fecha: string; toneladas: number; monto_bs: number };
type Liq = { id: string; numero: number; transportista: string; modalidad: string; viajes: number; total: number; estado: string; registrado_por: string; registrado_en: string; motivo: string | null; nota: string | null; puedo_aprobar: boolean };

/** ERP › Fletes: despacho liquida los viajes entregados (por viaje o por quincena); se aprueban en dos niveles. */
export default async function PaginaFletes({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Fletes" />;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <SinAcceso titulo="Fletes" />;
  const [pend, lista] = await Promise.all([
    yo.fletes ? supabase.rpc('erp_fletes_pendientes') : Promise.resolve({ data: [] }),
    supabase.rpc('erp_fletes_lista'),
  ]);
  const pendientes = (pend.data ?? []) as Pendiente[];
  const liqs = (lista.data ?? []) as Liq[];
  const porTransportista = new Map<string, Pendiente[]>();
  for (const p of pendientes) porTransportista.set(p.transportista, [...(porTransportista.get(p.transportista) ?? []), p]);

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Compras</p>
          <h1>Fletes</h1>
          <p className="ayuda">Despacho liquida los viajes entregados de un transportista; hasta Bs 20.000 aprueba el Jefe administrativo financiero
            y desde Bs 20.000 el Gerente General. Los anticipos al chofer se registran en «Anticipos y pagos».</p>
        </div>
      </div>
      <PestanasErp activa="fletes" />
      <Resultado ok={ok} error={error} />

      {yo.fletes && (
        <section className="tarjeta">
          <h2>Viajes entregados sin liquidar</h2>
          {pendientes.length === 0 ? <p className="ayuda">No hay viajes por liquidar.</p> : [...porTransportista.entries()].map(([nombre, viajes]) => (
            <form key={nombre} action={liquidarFletes} className="formulario-pedido">
              <input type="hidden" name="volver" value="/erp/fletes" />
              <fieldset><legend>{nombre}{viajes[0]?.tercero_id ? '' : ' (no está ligado a un tercero)'}</legend>
                <div className="tabla-desplazable">
                  <table className="teso-tabla">
                    <thead><tr><th></th><th>Fecha</th><th>Misión</th><th>Placa</th><th>Chofer</th><th className="num">Toneladas</th><th className="num">Flete</th></tr></thead>
                    <tbody>
                      {viajes.map((v) => (
                        <tr key={v.asignacion_id}>
                          <td><input type="checkbox" name="viaje" value={v.asignacion_id} aria-label={`Liquidar ${v.mision}`} /></td>
                          <td>{fechaCorta(v.fecha)}</td><td>{v.mision}</td><td>{v.placa ?? '—'}</td><td>{v.conductor ?? '—'}</td>
                          <td className="num">{num(v.toneladas).toLocaleString('es-BO')}</td><td className="num">{monto(num(v.monto_bs), 'BOB')}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
                <div className="erp-decidir">
                  <select name="modalidad" aria-label="Modalidad"><option value="viaje">Por viaje (uno)</option><option value="quincena">Por quincena (varios)</option></select>
                  <input name="nota" placeholder="Nota" maxLength={500} aria-label="Nota" />
                  <button className="boton boton-chico">Liquidar marcados</button>
                </div>
              </fieldset>
            </form>
          ))}
        </section>
      )}

      <section className="tarjeta teso-tabla-tarjeta">
        <h2 style={{ padding: '16px 20px 0' }}>Liquidaciones</h2>
        {liqs.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Todavía no hay liquidaciones.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>N°</th><th>Transportista</th><th>Modalidad</th><th className="num">Viajes</th><th className="num">Total</th><th>Registró</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {liqs.map((l) => (
                  <tr key={l.id}>
                    <td>F-{l.numero}</td><td>{l.transportista}</td><td>{l.modalidad === 'viaje' ? 'Por viaje' : 'Por quincena'}</td>
                    <td className="num">{l.viajes}</td><td className="num">{monto(num(l.total), 'BOB')}</td>
                    <td>{l.registrado_por}<br /><span className="ayuda">{fechaCorta(l.registrado_en)}</span></td>
                    <td><span className="teso-chip">{ESTADOS[l.estado] ?? l.estado}</span>{l.motivo ? <><br /><span className="ayuda">{l.motivo}</span></> : null}</td>
                    <td>{l.estado === 'registrada' && l.puedo_aprobar && <Decidir clase="flete" id={l.id} volver="/erp/fletes" />}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}
