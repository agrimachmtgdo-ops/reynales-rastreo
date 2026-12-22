import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { agruparIntegridad, MODULOS_INTEGRIDAD, type CasoIntegridad } from '@/lib/integridad';

export const dynamic = 'force-dynamic';

const fecha = (f: string | null) => (f ? f.slice(0, 10).split('-').reverse().join('/') : '—');

/** F0-D · Registros que no coinciden entre módulos. Solo diagnóstico; se llega desde su aviso en Pendientes (sin entrada en el menú hasta F1). */
export default async function PaginaIntegridad({ searchParams }: { searchParams: Promise<{ modulo?: string; regla?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePendientes) return <section className="tarjeta"><h1>Registros que no coinciden</h1><p>Este reporte es solo para gerencia y administración.</p></section>;
  const { data, error } = await supabase.rpc('integridad_operaciones');
  if (error) console.error('integridad_operaciones', error);
  if (error) return <section className="tarjeta"><h1>Registros que no coinciden</h1><p className="mensaje-error">No se pudo leer el control entre módulos. No significa que no haya casos: actualice la página en un momento.</p></section>;
  const casos = (data ?? []) as CasoIntegridad[];
  const modulo = (MODULOS_INTEGRIDAD as readonly string[]).includes(sp.modulo ?? '') ? sp.modulo : undefined;
  const grupos = agruparIntegridad(casos, { modulo, regla: sp.regla });
  const n = grupos.reduce((s, g) => s + g.casos.length, 0);
  return (
    <>
      <AvisoLectura />
      <h1>Registros que no coinciden</h1>
      <p className="ayuda">Compara lo que registró cada módulo sobre la misma operación. Solo avisa: cada caso se corrige en su pantalla y desaparece de aquí.</p>
      <form className="tarjeta" style={{ display: 'flex', gap: 12, alignItems: 'end', flexWrap: 'wrap' }}>
        <label>Módulo
          <select name="modulo" defaultValue={modulo ?? ''}>
            <option value="">Todos</option>
            {MODULOS_INTEGRIDAD.map((m) => <option key={m}>{m}</option>)}
          </select>
        </label>
        <button className="boton secundario">Aplicar</button>
        {(modulo || sp.regla) && <Link href="/reportes/integridad">Ver todos</Link>}
        <strong style={{ marginLeft: 'auto' }}>{n} {n === 1 ? 'caso' : 'casos'} en {grupos.length} {grupos.length === 1 ? 'control' : 'controles'}</strong>
      </form>
      {grupos.length === 0 && <section className="tarjeta"><p>Sin casos en este alcance.</p></section>}
      {grupos.map((g) => (
        <details key={g.regla} className="tarjeta" open={!!sp.regla || grupos.length === 1}>
          <summary style={{ cursor: 'pointer' }}>
            <strong>{g.titulo}</strong> · {g.casos.length} {g.casos.length === 1 ? 'caso' : 'casos'}
            <br /><span className="ayuda">Corrige {g.modulo}, cruce con {g.cruce} · prioridad {g.gravedad}</span>
          </summary>
          {g.propuestas.map((p) => <p key={p}><strong>Propuesta:</strong> {p}</p>)}
          <div className="tabla-desplazable">
            <table>
              <thead><tr><th>Registro</th><th>Qué no coincide</th><th>Desde</th><th><span className="solo-lector">Abrir</span></th></tr></thead>
              <tbody>
                {g.casos.map((c, i) => (
                  <tr key={`${c.referencia}-${i}`}><td>{c.referencia}</td><td>{c.detalle}</td><td>{fecha(c.desde)}</td><td><Link href={c.enlace}>Abrir</Link></td></tr>
                ))}
              </tbody>
            </table>
          </div>
        </details>
      ))}
    </>
  );
}
