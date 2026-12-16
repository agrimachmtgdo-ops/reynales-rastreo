import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { CLASES_FIRMA, leerYo, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Decidir } from '../Controles';

export const dynamic = 'force-dynamic';

type Pendiente = { clase: string; id: string; numero: number; tercero: string; descripcion: string; moneda: 'BOB' | 'USD'; monto: number; registrado_por: string | null; registrado_en: string; nivel: string; puedo_aprobar: boolean };

const ENLACE: Record<string, string> = {
  soya_precio: '/erp/soya', soya_ajuste: '/erp/soya', compra: '/erp/compras', flete: '/erp/fletes', estiba: '/erp/estiba', pago: '/erp/pagos',
  venta: '/erp/ventas', cobro: '/erp/cobros', nota_credito: '/erp/cobros',
};

/** ERP › Por aprobar: todo lo que espera firma, primero lo que le toca a quien mira. */
export default async function PaginaFirmas({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Por aprobar" />;
  const yo = leerYo(yoCrudo);
  if (!yo.acceso) return <SinAcceso titulo="Por aprobar" />;
  // Fase 2 (ventas, cobros y notas de crédito): si su migración aún no está, la bandeja muestra solo lo de la fase 1.
  const [{ data }, { data: ventas }] = await Promise.all([supabase.rpc('erp_pendientes'), supabase.rpc('erp_pendientes_ventas')]);
  const filas = [...((data ?? []) as Pendiente[]), ...((ventas ?? []) as Pendiente[])]
    .sort((a, b) => Number(b.puedo_aprobar) - Number(a.puedo_aprobar) || a.registrado_en.localeCompare(b.registrado_en));
  const mias = filas.filter((f) => f.puedo_aprobar).length;

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Firmas</p>
          <h1>Por aprobar</h1>
          <p className="ayuda">{mias > 0 ? `${mias} esperan su firma.` : 'Nada espera su firma.'} Nadie aprueba lo que registró; lo que registra el Gerente General
            lo aprueba el Jefe administrativo financiero. Un cobro se confirma cuando el dinero llegó a la cuenta (un cheque, cuando se acreditó).</p>
        </div>
      </div>
      <PestanasErp activa="firmas" />
      <Resultado ok={ok} error={error} />
      <section className="tarjeta teso-tabla-tarjeta">
        {filas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay nada por aprobar.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Qué</th><th>Tercero</th><th>Detalle</th><th className="num">Monto</th><th>Registró</th><th>Aprueba</th><th></th></tr></thead>
              <tbody>
                {filas.map((f) => (
                  <tr key={`${f.clase}-${f.id}`}>
                    <td><Link href={ENLACE[f.clase] ?? '/erp'}>{CLASES_FIRMA[f.clase] ?? f.clase} {f.numero}</Link></td>
                    <td>{f.tercero}</td><td>{f.descripcion}</td>
                    <td className="num">{monto(num(f.monto), f.moneda)}</td>
                    <td>{f.registrado_por ?? '—'}<br /><span className="ayuda">{fechaCorta(f.registrado_en)}</span></td>
                    <td>{f.nivel}</td>
                    <td>{f.puedo_aprobar
                      ? <Decidir clase={f.clase} id={f.id} volver="/erp/firmas" textoAprobar={f.clase === 'cobro' ? 'Confirmar' : undefined} />
                      : <span className="ayuda">No le corresponde</span>}</td>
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
