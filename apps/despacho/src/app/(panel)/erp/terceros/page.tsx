import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { ROLES_TERCERO, leerYo } from '@/lib/erp';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { veFinanzasErp } from '@/lib/menu';
import { Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip } from '../Controles';

export const dynamic = 'force-dynamic';

type Fila = { id: string; nombre: string; documento: string | null; telefono: string | null; ciudad: string | null; roles: string[]; cuenta: string | null };

/** ERP › Terceros: una sola lista de clientes, proveedores, transportistas, cuadrillas y choferes. */
export default async function PaginaTerceros({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; q?: string; rol?: string }> }) {
  const { ok, error, q, rol } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Terceros" /></>;
  const yo = leerYo(yoCrudo);
  // F2: quien tiene plantas asignadas ve los terceros con operaciones en ellas, sin teléfono ni cuenta bancaria.
  const { data: fin } = yo.terceros ? { data: null } : await supabase.rpc('fin_yo');
  const porPlanta = (fin as { ve?: boolean; restringido?: boolean } | null)?.ve === true;
  if (!yo.terceros && !porPlanta) return <><AvisoLectura /><SinAcceso titulo="Terceros" /></>;
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  // Comercial sin cargo de finanzas: registra clientes; no ve la columna de cuentas bancarias.
  const soloCliente = !veFinanzasErp(permisos);
  const { data } = await supabase.rpc(porPlanta ? 'fin_terceros' : 'erp_terceros', { p_buscar: q ?? null });
  const todas = (data ?? []) as Fila[];
  const filas = rol ? todas.filter((t) => t.roles.includes(rol)) : todas;
  const sinDoc = todas.filter((t) => !t.documento).length;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Terceros" ayuda="Cada persona o empresa se registra una sola vez y puede tener varios papeles. El NIT o CI es obligatorio.">
        {porPlanta ? null : <Link className="boton" href="/erp/terceros/nuevo">{soloCliente ? 'Nuevo cliente' : 'Nuevo tercero'}</Link>}
      </Encabezado>
      <Resultado ok={ok} error={error} />
      {sinDoc > 0 && (
        <div className="erp-aviso espera">
          {sinDoc === 1 ? '1 tercero no tiene' : `${sinDoc} terceros no tienen`} NIT o CI. El sistema lo pide antes de registrarles una compra o un pago.
        </div>
      )}

      <div className="erp-filtros">
        <div className="segmento-estado">
          <Link href={`/erp/terceros${q ? `?q=${encodeURIComponent(q)}` : ''}`} aria-current={!rol ? 'page' : undefined}>Todos</Link>
          {Object.entries(ROLES_TERCERO).map(([k, v]) => (
            <Link key={k} href={`/erp/terceros?rol=${k}${q ? `&q=${encodeURIComponent(q)}` : ''}`} aria-current={rol === k ? 'page' : undefined}>{v}</Link>
          ))}
        </div>
        <form action="/erp/terceros" className="erp-buscar" role="search">
          {rol && <input type="hidden" name="rol" value={rol} />}
          <input type="search" name="q" defaultValue={q ?? ''} placeholder="Buscar por nombre, NIT o CI" aria-label="Buscar tercero" />
          <button className="boton secundario">Buscar</button>
        </form>
      </div>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">No hay terceros con ese filtro.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Nombre</th><th>NIT o CI</th><th>Papeles</th><th>Teléfono</th><th>Ciudad</th>{!soloCliente && <th>Cuenta bancaria</th>}</tr></thead>
              <tbody>
                {filas.map((t) => (
                  <tr key={t.id}>
                    <td><Link href={`/erp/terceros/${t.id}`}><strong>{t.nombre}</strong></Link></td>
                    <td>{t.documento ?? <Chip tono="error">Falta NIT/CI</Chip>}</td>
                    <td>{t.roles.map((r) => <Chip key={r}>{ROLES_TERCERO[r] ?? r}</Chip>)}</td>
                    <td>{t.telefono ?? '—'}</td>
                    <td>{t.ciudad ?? '—'}</td>
                    {!soloCliente && <td>{t.cuenta ?? <span className="ayuda">Sin cuenta</span>}</td>}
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
