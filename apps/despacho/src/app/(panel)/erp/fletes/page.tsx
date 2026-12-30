import AvisoLectura from '@/componentes/AvisoLectura';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, leerYo, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, tonoEstado } from '../Controles';
import { BarraSeleccion, MarcarTodos } from '../grupoB-Seleccion';
import { liquidarFletes } from '../acciones';
import BotonEnviar from '../Envio';

export const dynamic = 'force-dynamic';

/** Campos claros sobre la barra oscura de selección. */

type Pendiente = { asignacion_id: string; tercero_id: string | null; transportista: string; mision: string; placa: string | null; conductor: string | null; fecha: string; toneladas: number; monto_bs: number };
type Liq = { id: string; numero: number; transportista: string; modalidad: string; viajes: number; total: number; estado: string; registrado_por: string; registrado_en: string; motivo: string | null; nota: string | null; puedo_aprobar: boolean };

/** ERP › Fletes: despacho liquida los viajes entregados (por viaje o por quincena); se aprueban en dos niveles. */
export default async function PaginaFletes({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Liquidación de fletes" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.fletes) return <><AvisoLectura /><SinAcceso titulo="Liquidación de fletes" /></>;
  const [pend, lista] = await Promise.all([
    yo.fletes ? supabase.rpc('erp_fletes_pendientes') : Promise.resolve({ data: [] }),
    completasRpc(supabase, 'erp_fletes_lista'),
  ]);
  const pendientes = (pend.data ?? []) as Pendiente[];
  const liqs = (lista.data ?? []) as Liq[];
  const porTransportista = new Map<string, Pendiente[]>();
  for (const p of pendientes) porTransportista.set(p.transportista, [...(porTransportista.get(p.transportista) ?? []), p]);

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Liquidación de fletes" ayuda="Marque los viajes entregados de un transportista y liquídelos por viaje o por quincena." />
      <ComoFunciona>
        <p>Despacho liquida los viajes entregados de un transportista. Hasta Bs 20.000 aprueba el Jefe administrativo financiero
          y desde Bs 20.000 el Gerente General.</p>
        <p>Los anticipos al chofer se registran en «Pagos y anticipos».</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {yo.fletes && (
        pendientes.length === 0 ? (
          <section className="erp-tarjeta"><h2 style={{ fontSize: 16, margin: 0 }}>Viajes entregados sin liquidar</h2><p className="erp-vacio">No hay viajes por liquidar.</p></section>
        ) : [...porTransportista.entries()].map(([nombre, viajes]) => {
          const total = viajes.reduce((s, v) => s + num(v.monto_bs), 0);
          return (
            <form key={nombre} action={liquidarFletes} className="erp-tarjeta erp-tarjeta-tabla">
              <input type="hidden" name="volver" value="/erp/fletes" />
              <div className="erp-tarjeta-cabeza">
                <h2>{nombre}</h2>
                <span className="ayuda">
                  {viajes.length} {viajes.length === 1 ? 'viaje' : 'viajes'} sin liquidar · {monto(total, 'BOB')}
                  {viajes[0]?.tercero_id ? null : <> · <Chip tono="espera">No está ligado a un tercero</Chip></>}
                </span>
              </div>
              <div className="erp-tabla-envoltura">
                <table className="erp-tabla">
                  <thead><tr><th style={{ width: 40 }}><MarcarTodos nombre="viaje" etiqueta={`Marcar todos los viajes de ${nombre}`} /></th><th>Fecha</th><th>Misión</th><th>Placa</th><th>Chofer</th><th className="num">Toneladas</th><th className="num">Flete</th></tr></thead>
                  <tbody>
                    {viajes.map((v) => (
                      <tr key={v.asignacion_id}>
                        <td><input type="checkbox" name="viaje" value={v.asignacion_id} data-monto={num(v.monto_bs)} aria-label={`Liquidar ${v.mision}`} /></td>
                        <td>{fechaCorta(v.fecha)}</td><td>{v.mision}</td><td>{v.placa ?? '—'}</td><td>{v.conductor ?? '—'}</td>
                        <td className="num">{num(v.toneladas).toLocaleString('es-BO')}</td><td className="num">{monto(num(v.monto_bs), 'BOB')}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <BarraSeleccion nombre="viaje" singular="viaje marcado" plural="viajes marcados">
                <select name="modalidad" aria-label="Modalidad" className="erp-campo-c erp-campo-barra"><option value="viaje">Por viaje (uno)</option><option value="quincena">Por quincena (varios)</option></select>
                <input name="nota" placeholder="Nota (opcional)" maxLength={500} aria-label="Nota" className="erp-campo-c erp-campo-barra" />
                <BotonEnviar texto="Liquidar" className="boton boton-chico" />
              </BarraSeleccion>
            </form>
          );
        })
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Liquidaciones</h2></div>
        {liqs.length === 0 ? <p className="erp-vacio">Todavía no hay liquidaciones.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Transportista</th><th>Modalidad</th><th className="num">Viajes</th><th className="num">Total</th><th>Registró</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {liqs.map((l) => (
                  <tr key={l.id}>
                    <td><strong>F-{l.numero}</strong></td><td>{l.transportista}</td><td>{l.modalidad === 'viaje' ? 'Por viaje' : 'Por quincena'}</td>
                    <td className="num">{l.viajes}</td><td className="num">{monto(num(l.total), 'BOB')}</td>
                    <td>{l.registrado_por}<span className="erp-secundario">{fechaCorta(l.registrado_en)}</span></td>
                    <td><Chip tono={tonoEstado(l.estado)}>{ESTADOS[l.estado] ?? l.estado}</Chip>{l.motivo ? <span className="erp-secundario">{l.motivo}</span> : null}</td>
                    <td><div className="erp-acciones-fila">{l.estado === 'registrada' && l.puedo_aprobar && <Decidir clase="flete" id={l.id} volver="/erp/fletes" que={`la liquidación F-${l.numero}`} />}</div></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
