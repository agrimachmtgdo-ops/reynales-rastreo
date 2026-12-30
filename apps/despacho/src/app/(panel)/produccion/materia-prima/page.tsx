import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoFecha } from '@/lib/pedidos';
import { hoyBolivia } from '@/lib/reportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { registrarLoteApertura } from '../recepciones/acciones';
import { kg } from '@/lib/recepciones';
import { silosConSaldo } from '@/lib/recepcionesServidor';

export const dynamic = 'force-dynamic';

interface LotePlanta {
  id: string; codigo: string; clase: 'materia_prima' | 'aditivo'; estado: string; origen: string; fecha_produccion: string; kg_producidos: number; saldo_kg: number; silo_id: string | null;
  producto: { nombre: string } | null;
  recepcion: Rec | Rec[] | null;
}
type Rec = { id: string; proveedor: { codigo: string; nombre: string } | null };
/** La recepción de un lote (PostgREST la devuelve como objeto o lista según la relación). */
const recDe = (l: LotePlanta): Rec | null => (Array.isArray(l.recepcion) ? l.recepcion[0] ?? null : l.recepcion);

/** Materia prima: saldo de soya por silo y por proveedor, aditivos con su estado y lotes de apertura. */
export default async function PaginaMateriaPrima() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, silos, { data, error }, { data: prods }] = await Promise.all([
    consultarPermisos(supabase),
    silosConSaldo(supabase),
    supabase.from('lotes_producidos')
      .select('id, codigo, clase, estado, origen, fecha_produccion, kg_producidos, saldo_kg, silo_id, producto:productos(nombre), recepcion:recepciones_planta(id, proveedor:proveedores(codigo, nombre))')
      .in('clase', ['materia_prima', 'aditivo']).gt('saldo_kg', 0).order('fecha_produccion').limit(2000),
    supabase.from('productos').select('id, nombre, tipo_material').in('tipo_material', ['materia_prima', 'aditivo']).eq('activo', true).order('nombre'),
  ]);
  const todos = (data ?? []) as unknown as LotePlanta[];
  const lotes = todos.filter((l) => l.clase === 'materia_prima');
  const aditivos = todos.filter((l) => l.clase === 'aditivo' && l.estado !== 'rechazado');
  const productosApertura = (prods ?? []) as { id: string; nombre: string; tipo_material: string }[];
  const nombreSilo = new Map(silos.map((s) => [s.id, s.codigo]));
  const total = lotes.reduce((s, l) => s + Number(l.saldo_kg), 0);
  const porProveedor = new Map<string, { nombre: string; kg: number; lotes: number }>();
  for (const l of lotes) {
    const p = recDe(l)?.proveedor;
    const clave = p ? `${p.codigo} · ${p.nombre}` : 'Sin recepción (apertura)';
    const v = porProveedor.get(clave) ?? { nombre: clave, kg: 0, lotes: 0 };
    v.kg += Number(l.saldo_kg); v.lotes += 1;
    porProveedor.set(clave, v);
  }

  return (
    <>
    <AvisoLectura /><AvisoSaldoProvisional />
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/recepciones">Recepciones</Link> › <span>Materia prima</span></p>
        <h1>Materia prima</h1>
        <p className="rp-bajada">Soya disponible en planta: {kg(total)} en {lotes.length} {lotes.length === 1 ? 'lote' : 'lotes'}. El saldo de cada lote es el neto físico recibido.{aditivos.length > 0 ? ` Aditivos: ${aditivos.length} ${aditivos.length === 1 ? 'lote' : 'lotes'}.` : ''}</p>
      </div>
      {error ? (
        <div className="mensaje-error">La recepción no está disponible en este momento. Avise al administrador del sistema.</div>
      ) : (
        <div className="rp-dos">
          <div className="rp-principal">
            <section className="rp-tarjeta">
              <h2>Lotes con saldo</h2>
              {lotes.length === 0 ? <p className="vacio-catalogo">No hay materia prima con saldo.</p> : (
                <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
                  <thead><tr><th>Lote</th><th>Proveedor</th><th>Recibido</th><th>Entró</th><th>Saldo</th><th>Silo</th></tr></thead>
                  <tbody>{lotes.map((l) => {
                    const rec = recDe(l);
                    return (
                      <tr key={l.id}>
                        <td><strong>{rec ? <Link href={`/produccion/recepciones/${rec.id}`}>{l.codigo}</Link> : l.codigo}</strong></td>
                        <td data-etiqueta="Proveedor">{rec?.proveedor?.nombre ?? '—'}</td>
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
            <section className="rp-tarjeta">
              <h2>Aditivos</h2>
              {aditivos.length === 0 ? <p className="vacio-catalogo">No hay aditivos con saldo.</p> : (
                <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
                  <thead><tr><th>Lote</th><th>Aditivo</th><th>Proveedor</th><th>Saldo</th><th>Silo</th><th>Estado</th></tr></thead>
                  <tbody>{aditivos.map((l) => {
                    const rec = recDe(l);
                    const libre = l.estado === 'liberado';
                    return (
                      <tr key={l.id}>
                        <td><strong><Link href={rec ? `/produccion/recepciones/${rec.id}` : `/lotes/${l.id}`}>{l.codigo}</Link></strong></td>
                        <td data-etiqueta="Aditivo">{l.producto?.nombre ?? '—'}</td>
                        <td data-etiqueta="Proveedor">{rec?.proveedor?.nombre ?? (l.origen === 'inventario_inicial' ? 'Apertura' : '—')}</td>
                        <td data-etiqueta="Saldo"><strong>{kg(l.saldo_kg)}</strong></td>
                        <td data-etiqueta="Silo">{l.silo_id ? nombreSilo.get(l.silo_id) ?? '—' : '—'}</td>
                        <td data-etiqueta="Estado"><span className={`rp-pildora ${libre ? 'verde' : 'oro'}`}>{libre ? 'Liberado' : 'Cuarentena'}</span>
                          {!libre && <Link href={`/lotes/${l.id}`} className="ayuda-campo"> Analizar ›</Link>}</td>
                      </tr>
                    );
                  })}</tbody>
                </table></div>
              )}
            </section>
          </div>
          <aside className="rp-lateral">
            {permisos.controlaMateriaPrima && (
              <div className="rp-previas" id="apertura">
                <small>Lote de apertura</small>
                <p className="ayuda">Para el inventario que ya estaba en planta al empezar a usar el sistema. Cuente o pese el silo y anótelo aquí.</p>
                {productosApertura.length === 0 || silos.length === 0 ? (
                  <p className="ayuda">Primero cree los productos de materia prima o aditivo y los silos en Catálogos.</p>
                ) : (
                  <FormularioAccion accion={registrarLoteApertura} boton="Registrar apertura" claseBoton="boton secundario" clase="rp-apertura"
                    confirmar="¿Registrar este lote de apertura? Entra en análisis y se usa cuando una persona autorizada para Calidad lo libere.">
                    <label>Producto <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                      <select name="producto_id" required defaultValue="">
                        <option value="" disabled>Elija…</option>
                        {productosApertura.map((p) => <option key={p.id} value={p.id}>{p.nombre}{p.tipo_material === 'aditivo' ? ' (aditivo)' : ''}</option>)}
                      </select></label>
                    <label>Silo o almacén <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                      <select name="silo_id" required defaultValue="">
                        <option value="" disabled>Elija…</option>
                        {silos.map((s) => <option key={s.id} value={s.id}>{s.codigo}{s.nombre ? ` · ${s.nombre}` : ''}</option>)}
                      </select></label>
                    <label>Kilos contados <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                      <input name="kg" required inputMode="decimal" placeholder="Ej. 120.000" /></label>
                    <label>Fecha del conteo<input type="date" name="fecha" defaultValue={hoyBolivia()} /></label>
                    <label>Observaciones<textarea name="observaciones" rows={2} maxLength={300} placeholder="Ej. conteo físico del 1 de diciembre" /></label>
                  </FormularioAccion>
                )}
              </div>
            )}
            <div className="rp-previas">
              <small>Por silo</small>
              {silos.filter((s) => s.saldoKg > 0).map((s) => <div key={s.id}><strong>{s.codigo}</strong><span>{kg(s.saldoKg)}</span></div>)}
              {silos.every((s) => s.saldoKg === 0) && <span className="ayuda">Sin saldo.</span>}
            </div>
            <div className="rp-previas">
              <small>Por proveedor</small>
              {[...porProveedor.values()].sort((a, b) => b.kg - a.kg).map((p) => (
                <div key={p.nombre}><strong>{p.nombre}</strong><span>{kg(p.kg)} · {p.lotes} {p.lotes === 1 ? 'lote' : 'lotes'}</span></div>
              ))}
              {porProveedor.size === 0 && <span className="ayuda">Sin saldo.</span>}
            </div>
          </aside>
        </div>
      )}
    </section>
    </>
  );
}
