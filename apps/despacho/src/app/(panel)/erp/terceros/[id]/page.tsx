import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { leerYo, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import FormTercero, { type DatosTercero } from '../FormTercero';
import { registrarCuenta } from '../../acciones';

export const dynamic = 'force-dynamic';

type Mov = { id: string; fecha: string; tipo: string; concepto: string; moneda: 'BOB' | 'USD'; monto: number; saldo: number; registrado_por: string | null };

/** Ficha de un tercero: datos, cuenta bancaria y su libro de deudas. */
export default async function PaginaTercero({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string; error?: string }>;
}) {
  const { id } = await params;
  const { ok, error } = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Tercero" />;
  const yo = leerYo(yoCrudo);
  if (!yo.terceros && !yo.acceso) return <SinAcceso titulo="Tercero" />;
  const [{ data: lista }, libro] = await Promise.all([
    supabase.rpc('erp_terceros', { p_buscar: null }),
    yo.acceso ? supabase.rpc('erp_libro_tercero', { p_tercero: id }) : Promise.resolve({ data: [] }),
  ]);
  const t = ((lista ?? []) as (DatosTercero & { id: string; cuenta: string | null })[]).find((x) => x.id === id);
  if (!t) notFound();
  const movs = (libro.data ?? []) as Mov[];
  const volver = `/erp/terceros/${id}`;

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div><p className="teso-antetitulo"><Link href="/erp/terceros">Terceros</Link></p><h1>{t.nombre}</h1>
          <p className="ayuda">{t.documento ? `NIT o CI ${t.documento}` : 'Falta el NIT o CI: complételo para poder registrarle compras o pagos.'}</p></div>
      </div>
      {yo.acceso && <PestanasErp activa="terceros" />}
      <Resultado ok={ok} error={error} />

      {yo.terceros && <section className="tarjeta"><FormTercero t={t} volver={volver} /></section>}

      <section className="tarjeta">
        <h2>Cuenta bancaria</h2>
        <p>{t.cuenta ?? 'Sin cuenta registrada.'}</p>
        {yo.cargo === 'jefe_adm_financiero' ? (
          <form action={registrarCuenta} className="formulario-pedido">
            <input type="hidden" name="tercero" value={id} /><input type="hidden" name="volver" value={volver} />
            <div className="rejilla">
              <label>Banco<input name="banco" required maxLength={80} /></label>
              <label>Número de cuenta<input name="numero" required maxLength={40} /></label>
              <label>Titular<input name="titular" required maxLength={120} defaultValue={t.nombre ?? ''} /></label>
              <label>Moneda<select name="moneda"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
            </div>
            <p className="ayuda">Al cambiar la cuenta, los pagos ya aprobados a este tercero pierden la firma y el Gerente General recibe un aviso.</p>
            <button className="boton secundario">{t.cuenta ? 'Cambiar cuenta' : 'Registrar cuenta'}</button>
          </form>
        ) : <p className="ayuda">La cuenta bancaria solo la registra o cambia el Jefe administrativo financiero.</p>}
      </section>

      {yo.acceso && (
        <section className="tarjeta teso-tabla-tarjeta">
          <h2 style={{ padding: '16px 20px 0' }}>Libro de deudas</h2>
          {movs.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Sin movimientos.</p> : (
            <div className="tabla-desplazable">
              <table className="teso-tabla">
                <thead><tr><th>Fecha</th><th>Concepto</th><th className="num">Debe la empresa</th><th className="num">Pagado o anticipado</th><th className="num">Saldo</th></tr></thead>
                <tbody>
                  {movs.map((m) => (
                    <tr key={m.id}>
                      <td>{fechaCorta(m.fecha)}</td>
                      <td>{m.concepto}</td>
                      <td className="num">{num(m.monto) > 0 ? monto(num(m.monto), m.moneda) : ''}</td>
                      <td className="num">{num(m.monto) < 0 ? monto(-num(m.monto), m.moneda) : ''}</td>
                      <td className="num">{monto(num(m.saldo), m.moneda)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      )}
    </div>
  );
}
