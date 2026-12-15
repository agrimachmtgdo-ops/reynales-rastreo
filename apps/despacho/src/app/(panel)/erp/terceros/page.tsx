import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { ROLES_TERCERO, leerYo } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';

export const dynamic = 'force-dynamic';

type Fila = { id: string; nombre: string; documento: string | null; telefono: string | null; ciudad: string | null; roles: string[]; cuenta: string | null };

/** ERP › Terceros: una sola lista de clientes, proveedores, transportistas, cuadrillas y choferes. */
export default async function PaginaTerceros({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; q?: string; rol?: string }> }) {
  const { ok, error, q, rol } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Terceros" />;
  const yo = leerYo(yoCrudo);
  if (!yo.terceros) return <SinAcceso titulo="Terceros" />;
  const { data } = await supabase.rpc('erp_terceros', { p_buscar: q ?? null });
  const todas = (data ?? []) as Fila[];
  const filas = rol ? todas.filter((t) => t.roles.includes(rol)) : todas;
  const sinDoc = todas.filter((t) => !t.documento).length;

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Registro único</p>
          <h1>Terceros</h1>
          <p className="ayuda">Cada persona o empresa se registra una sola vez y puede tener varios papeles. El NIT o CI es obligatorio.</p>
        </div>
        <Link className="boton" href="/erp/terceros/nuevo">Nuevo tercero</Link>
      </div>
      {yo.acceso && <PestanasErp activa="terceros" />}
      <Resultado ok={ok} error={error} />
      {sinDoc > 0 && <p className="ayuda">{sinDoc} tercero(s) sin NIT o CI: el sistema lo pide antes de registrarles una compra o un pago.</p>}

      <div className="teso-filtros">
        <div className="segmento-estado">
          <Link href={`/erp/terceros${q ? `?q=${encodeURIComponent(q)}` : ''}`} aria-current={!rol ? 'page' : undefined}>Todos</Link>
          {Object.entries(ROLES_TERCERO).map(([k, v]) => (
            <Link key={k} href={`/erp/terceros?rol=${k}${q ? `&q=${encodeURIComponent(q)}` : ''}`} aria-current={rol === k ? 'page' : undefined}>{v}</Link>
          ))}
        </div>
        <form action="/erp/terceros" className="teso-buscar">
          {rol && <input type="hidden" name="rol" value={rol} />}
          <input type="search" name="q" defaultValue={q ?? ''} placeholder="Nombre, NIT o CI" aria-label="Buscar tercero" />
        </form>
      </div>

      <section className="tarjeta teso-tabla-tarjeta">
        {filas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay terceros con ese filtro.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Nombre</th><th>NIT o CI</th><th>Papeles</th><th>Teléfono</th><th>Ciudad</th><th>Cuenta bancaria</th></tr></thead>
              <tbody>
                {filas.map((t) => (
                  <tr key={t.id}>
                    <td><Link href={`/erp/terceros/${t.id}`}><strong>{t.nombre}</strong></Link></td>
                    <td>{t.documento ?? <span className="teso-chip">Falta</span>}</td>
                    <td>{t.roles.map((r) => <span key={r} className="teso-chip">{ROLES_TERCERO[r] ?? r}</span>)}</td>
                    <td>{t.telefono ?? '—'}</td>
                    <td>{t.ciudad ?? '—'}</td>
                    <td>{t.cuenta ?? '—'}</td>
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
