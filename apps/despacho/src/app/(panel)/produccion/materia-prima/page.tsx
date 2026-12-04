import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { formatoFecha } from '@/lib/pedidos';
import { kg } from '@/lib/recepciones';
import { silosConSaldo } from '@/lib/recepcionesServidor';

export const dynamic = 'force-dynamic';

interface LotePlanta {
  id: string; codigo: string; fecha_produccion: string; kg_producidos: number; saldo_kg: number; silo_id: string | null;
  producto: { nombre: string } | null;
  recepcion: Rec | Rec[] | null;
}
type Rec = { id: string; productor: { codigo: string; nombre: string } | null };
/** La recepción de un lote (PostgREST la devuelve como objeto o lista según la relación). */
const recDe = (l: LotePlanta): Rec | null => (Array.isArray(l.recepcion) ? l.recepcion[0] ?? null : l.recepcion);

/** Materia prima: saldo de soya por silo y por productor, y los lotes con saldo. */
export default async function PaginaMateriaPrima() {
  const supabase = await crearClienteServidor();
  const [silos, { data, error }] = await Promise.all([
    silosConSaldo(supabase),
    supabase.from('lotes_producidos')
      .select('id, codigo, fecha_produccion, kg_producidos, saldo_kg, silo_id, producto:productos(nombre), recepcion:recepciones_planta(id, productor:productores(codigo, nombre))')
      .eq('clase', 'materia_prima').gt('saldo_kg', 0).order('fecha_produccion').limit(2000),
  ]);
  const lotes = (data ?? []) as unknown as LotePlanta[];
  const nombreSilo = new Map(silos.map((s) => [s.id, s.codigo]));
  const total = lotes.reduce((s, l) => s + Number(l.saldo_kg), 0);
  const porProductor = new Map<string, { nombre: string; kg: number; lotes: number }>();
  for (const l of lotes) {
    const p = recDe(l)?.productor;
    const clave = p ? `${p.codigo} · ${p.nombre}` : 'Sin recepción (apertura)';
    const v = porProductor.get(clave) ?? { nombre: clave, kg: 0, lotes: 0 };
    v.kg += Number(l.saldo_kg); v.lotes += 1;
    porProductor.set(clave, v);
  }

  return (
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/recepciones">Recepciones</Link> › <span>Materia prima</span></p>
        <h1>Materia prima</h1>
        <p className="rp-bajada">Soya disponible en planta: {kg(total)} en {lotes.length} {lotes.length === 1 ? 'lote' : 'lotes'}. El saldo de cada lote es el neto físico recibido.</p>
      </div>
      {error ? (
        <div className="mensaje-error">Falta aplicar en Supabase la migración de recepción de soya (20270302000100_recepcion_soya.sql).</div>
      ) : (
        <div className="rp-dos">
          <div className="rp-principal">
            <section className="rp-tarjeta">
              <h2>Lotes con saldo</h2>
              {lotes.length === 0 ? <p className="vacio-catalogo">No hay materia prima con saldo.</p> : (
                <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
                  <thead><tr><th>Lote</th><th>Productor</th><th>Recibido</th><th>Entró</th><th>Saldo</th><th>Silo</th></tr></thead>
                  <tbody>{lotes.map((l) => {
                    const rec = recDe(l);
                    return (
                      <tr key={l.id}>
                        <td><strong>{rec ? <Link href={`/produccion/recepciones/${rec.id}`}>{l.codigo}</Link> : l.codigo}</strong></td>
                        <td data-etiqueta="Productor">{rec?.productor?.nombre ?? '—'}</td>
                        <td data-etiqueta="Recibido">{formatoFecha(l.fecha_produccion)}</td>
                        <td data-etiqueta="Entró">{kg(l.kg_producidos)}</td>
                        <td data-etiqueta="Saldo"><strong>{kg(l.saldo_kg)}</strong></td>
                        <td data-etiqueta="Silo">{l.silo_id ? nombreSilo.get(l.silo_id) ?? '—' : '—'}</td>
                      </tr>
                    );
                  })}</tbody>
                </table></div>
              )}
            </section>
          </div>
          <aside className="rp-lateral">
            <div className="rp-previas">
              <small>Por silo</small>
              {silos.filter((s) => s.saldoKg > 0).map((s) => <div key={s.id}><strong>{s.codigo}</strong><span>{kg(s.saldoKg)}</span></div>)}
              {silos.every((s) => s.saldoKg === 0) && <span className="ayuda">Sin saldo.</span>}
            </div>
            <div className="rp-previas">
              <small>Por productor</small>
              {[...porProductor.values()].sort((a, b) => b.kg - a.kg).map((p) => (
                <div key={p.nombre}><strong>{p.nombre}</strong><span>{kg(p.kg)} · {p.lotes} {p.lotes === 1 ? 'lote' : 'lotes'}</span></div>
              ))}
              {porProductor.size === 0 && <span className="ayuda">Sin saldo.</span>}
            </div>
          </aside>
        </div>
      )}
    </section>
  );
}
