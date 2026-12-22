import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { leerYo, num } from '@/lib/erp';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { veFinanzasErp } from '@/lib/menu';
import { Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import Confirmar from '../../Confirmar';
import { Segmentado } from '../../Formulario';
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
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Tercero" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.terceros && !yo.acceso) return <><AvisoLectura /><SinAcceso titulo="Tercero" /></>;
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  const soloCliente = !veFinanzasErp(permisos);
  const [{ data: lista }, libro] = await Promise.all([
    supabase.rpc('erp_terceros', { p_buscar: null }),
    yo.acceso ? supabase.rpc('erp_libro_tercero', { p_tercero: id }) : Promise.resolve({ data: [] }),
  ]);
  const t = ((lista ?? []) as (DatosTercero & { id: string; cuenta: string | null })[]).find((x) => x.id === id);
  if (!t) notFound();
  const movs = (libro.data ?? []) as Mov[];
  const volver = `/erp/terceros/${id}`;

  return (
    <>
      <AvisoLectura />
      <Resultado ok={ok} error={error} />
      {yo.terceros
        ? <FormTercero t={t} volver={volver} soloCliente={soloCliente}
            ayuda={t.documento ? `NIT o CI ${t.documento}` : 'Falta el NIT o CI: complételo para poder registrarle compras o pagos.'} />
        : <Encabezado titulo={t.nombre ?? 'Tercero'} ayuda={<><Link href="/erp/terceros">Terceros</Link> · {t.documento ? `NIT o CI ${t.documento}` : 'Falta el NIT o CI'}</>} />}

      {!soloCliente && <section className="erp-tarjeta">
        <div className="erp-seccion-cabeza"><h2>Cuenta bancaria</h2></div>
        <p>{t.cuenta ?? <span className="ayuda">Sin cuenta registrada.</span>}</p>
        {yo.cargo === 'jefe_adm_financiero' ? (
          <form action={registrarCuenta} className="erp-formulario">
            <input type="hidden" name="tercero" value={id} /><input type="hidden" name="volver" value={volver} />
            <div className="erp-rejilla">
              <label className="erp-campo">Banco<input name="banco" required maxLength={80} /></label>
              <label className="erp-campo">Número de cuenta<input name="numero" required maxLength={40} /></label>
              <label className="erp-campo">Titular<input name="titular" required maxLength={120} defaultValue={t.nombre ?? ''} /></label>
              <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} />
            </div>
            <div>
              {t.cuenta
                ? <Confirmar texto="Cambiar cuenta" claseBoton="boton secundario" titulo="Cambiar la cuenta bancaria"
                    detalle="Si hay una propuesta de pagos ya firmada para este tercero, su firma se anula y el Gerente General recibe un aviso para volver a aprobarla."
                    confirmar="Cambiar cuenta" />
                : <button className="boton secundario">Registrar cuenta</button>}
            </div>
          </form>
        ) : <p className="ayuda">La cuenta bancaria solo la registra o cambia el Jefe administrativo financiero.</p>}
      </section>}

      {yo.acceso && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Libro de deudas</h2></div>
          {movs.length === 0 ? <p className="erp-vacio">Sin movimientos.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Fecha</th><th>Concepto</th><th className="num">Debe la empresa</th><th className="num">Pagado o anticipado</th><th className="num">Saldo</th></tr></thead>
                <tbody>
                  {movs.map((m) => (
                    <tr key={m.id}>
                      <td>{fechaCorta(m.fecha)}</td>
                      <td>{m.concepto}</td>
                      <td className="num">{num(m.monto) > 0 ? monto(num(m.monto), m.moneda) : ''}</td>
                      <td className="num">{num(m.monto) < 0 ? monto(-num(m.monto), m.moneda) : ''}</td>
                      <td className="num"><strong>{monto(num(m.saldo), m.moneda)}</strong></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      )}
    </>
  );
}
