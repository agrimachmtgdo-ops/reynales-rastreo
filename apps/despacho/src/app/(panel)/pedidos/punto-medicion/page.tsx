import AvisoLectura from '@/componentes/AvisoLectura';
import { mensajeLectura } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import { consultarPermisos } from '@/lib/permisosServidor';
import { nombrePunto, PUNTOS, puntoSugerido, puntoEnDuda } from '@/lib/causasFalla';
import { fijarPuntoMedicion } from '../acciones';

export const dynamic = 'force-dynamic';

interface Fila {
  id: string; codigo: string; incoterm: string; estado: string;
  cliente: { razon_social: string } | null;
  destino: { nombre: string; ciudad: string | null; tipo: string } | null;
}

/** R2b: revisión única de los pedidos abiertos sin «Dónde se mide la entrega» confirmado. */
export default async function PaginaPuntoMedicion() {
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: permisos }] = await Promise.all([
    supabase.from('pedidos').select('id, codigo, incoterm, estado, cliente:clientes(razon_social), destino:ubicaciones!pedidos_destino_id_fkey(nombre, ciudad, tipo)')
      .is('punto_medicion', null).in('estado', ['borrador', 'confirmado', 'en_ejecucion']).order('creado_en'),
    consultarPermisos(supabase),
  ]);
  const puede = permisos.esAdmin || permisos.editaOperacion || permisos.esComercial || permisos.perfiles.includes('gerencia');
  const filas = ((data ?? []) as unknown as Fila[])
    .map((p) => ({ ...p, sugerido: puntoSugerido(p.incoterm, p.destino?.tipo), duda: puntoEnDuda(p.incoterm, p.destino) }))
    .sort((a, b) => Number(b.duda) - Number(a.duda) || a.codigo.localeCompare(b.codigo));
  const enDuda = filas.filter((f) => f.duda).length;

  return (
    <>
      <AvisoLectura />
      <section className="tarjeta">
        <p className="antetitulo-prioridad">Pedidos · revisión única</p>
        <h1 style={{ margin: '4px 0' }}>Dónde se mide la entrega</h1>
        <p className="ayuda">
          Pedidos abiertos que aún no tienen el punto de medición confirmado: {filas.length}
          {enDuda ? `, ${enDuda} con el punto en duda (el Incoterm no coincide con el destino)` : ''}.
          Hasta confirmarlos, el OTIF se mide como antes (llegada al destino, o la carga en EXW). <Link href="/pedidos">Volver a Pedidos</Link>
        </p>
        {error && <p className="mensaje-error">{mensajeLectura('los pedidos sin punto de medición', error)}</p>}
      </section>
      {filas.length > 0 && (
        <section className="tarjeta">
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr><th>Pedido</th><th>Cliente · Incoterm</th><th>Destino</th><th>Medir en</th></tr></thead>
            <tbody>{filas.map((p) => (
              <tr key={p.id}>
                <td><Link href={`/pedidos/${p.id}#punto-medicion`}>{p.codigo}</Link>{p.duda && <span className="r2b-estado pendiente" style={{ marginLeft: 8 }}>En duda</span>}</td>
                <td data-etiqueta="Cliente · Incoterm">{p.cliente?.razon_social}<span className="ayuda-campo" style={{ display: 'block' }}>{p.incoterm}</span></td>
                <td data-etiqueta="Destino">{p.destino?.nombre ?? '—'}{p.destino?.ciudad && p.destino.ciudad !== p.destino.nombre ? ` (${p.destino.ciudad})` : ''}</td>
                <td data-etiqueta="Medir en">
                  {puede ? (
                    <FormularioAccion accion={fijarPuntoMedicion.bind(null, p.id)} boton="Confirmar">
                      <fieldset className="r2b-puntos" aria-label={`Punto de medición de ${p.codigo}`}>
                        {PUNTOS.map((x) => (
                          <label key={x.id}><input type="radio" name="punto" value={x.id} defaultChecked={x.id === p.sugerido} required />{x.nombre}</label>
                        ))}
                      </fieldset>
                      <input type="hidden" name="sugerido" value={p.sugerido} />
                      <input type="hidden" name="actual" value="" />
                      <label>Motivo (si no es el sugerido: {nombrePunto(p.sugerido)})<input name="motivo" maxLength={500} autoComplete="off" /></label>
                    </FormularioAccion>
                  ) : nombrePunto(p.sugerido)}
                </td>
              </tr>
            ))}</tbody>
          </table></div>
        </section>
      )}
    </>
  );
}
