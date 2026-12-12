import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import IconoTrazo, { ICONO_MAS } from '@/componentes/IconoTrazo';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { guardarCuentaBancaria } from './acciones';

export const dynamic = 'force-dynamic';

interface Cuenta {
  id: string; banco: string; moneda: 'USD' | 'BOB'; tipo: 'corriente' | 'ahorro'; ultimos4: string;
  titular: string | null; uso: 'cobros' | 'otro'; activa: boolean;
}

const MONEDA = { USD: 'Dólares (USD)', BOB: 'Bolivianos (Bs)' } as const;
const TIPO = { corriente: 'Cuenta corriente', ahorro: 'Caja de ahorro' } as const;

/** Campos de la cuenta (alta y edición). Solo se guardan los 4 últimos dígitos. */
function CamposCuenta({ c }: { c?: Cuenta }) {
  return (
    <div className="rejilla rejilla-tarifario">
      <label>Banco <Req /><input name="banco" required maxLength={80} defaultValue={c?.banco} placeholder="Ej. Banco Fortaleza S.A." /></label>
      <label>Moneda <Req />
        <select name="moneda" defaultValue={c?.moneda ?? 'USD'} required>
          <option value="USD">{MONEDA.USD}</option>
          <option value="BOB">{MONEDA.BOB}</option>
        </select>
      </label>
      <label>4 últimos dígitos <Req /><input name="ultimos4" required inputMode="numeric" maxLength={30} defaultValue={c?.ultimos4} placeholder="Ej. 1831" />
        <span className="ayuda-campo">Si pega el número completo, se guardan solo los 4 últimos.</span>
      </label>
      <label>Tipo
        <select name="tipo" defaultValue={c?.tipo ?? 'corriente'}>
          <option value="corriente">{TIPO.corriente}</option>
          <option value="ahorro">{TIPO.ahorro}</option>
        </select>
      </label>
      <label>Titular<input name="titular" maxLength={120} defaultValue={c?.titular ?? ''} placeholder="A nombre de quién está la cuenta" /></label>
      <label>Uso
        <select name="uso" defaultValue={c?.uso ?? 'cobros'}>
          <option value="cobros">Recibe pagos de clientes</option>
          <option value="otro">Otro uso</option>
        </select>
      </label>
    </div>
  );
}

/** Catálogos → Cuentas bancarias: cuentas de la empresa que reciben pagos de clientes (Cobranzas C1a). */
export default async function PaginaCuentasBancarias() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const { data, error } = await supabase.from('cuentas_bancarias')
    .select('id, banco, moneda, tipo, ultimos4, titular, uso, activa').order('activa', { ascending: false }).order('banco');
  const cuentas = (data ?? []) as Cuenta[];
  const edita = permisos.gestionaCobranzas;
  const aviso = !permisos.veCobranzas
    ? 'Las cuentas bancarias las ven administración, gerencia, tesorería y comercial.'
    : error ? 'Falta aplicar en Supabase la migración de Cobranzas (20270723000100_cobranzas_c1a.sql).' : null;
  const activas = cuentas.filter((c) => c.activa);
  const cifras = [
    { titulo: 'Cuentas activas', valor: String(activas.length), detalle: activas.length ? 'reciben pagos de clientes' : 'aún sin cuentas', destacada: true },
    { titulo: 'En dólares', valor: String(activas.filter((c) => c.moneda === 'USD').length), detalle: 'USD' },
    { titulo: 'En bolivianos', valor: String(activas.filter((c) => c.moneda === 'BOB').length), detalle: 'Bs' },
  ];

  return (
    <div className="pagina-catalogos">
      <CabeceraCatalogo
        activa="cuentas"
        titulo="Cuentas bancarias"
        descripcion="Cuentas de la empresa que reciben los depósitos de los clientes. Un abono solo se registra a una de estas cuentas."
      />
      {aviso ? <div className="mensaje-error">{aviso}</div> : (
        <>
          <div className="franja-cifras">
            {cifras.map((c) => (
              <div key={c.titulo} className={c.destacada ? 'destacada' : undefined}>
                <span>{c.titulo}</span>
                <strong>{c.valor}</strong>
                <small>{c.detalle}</small>
              </div>
            ))}
          </div>

          <section className="tarjeta tarjeta-tabla-pedidos tarjeta-lista-catalogo">
            <div className="cabeza-tarjeta-catalogo">
              <div>
                <h2>Cuentas de la empresa</h2>
                <p className="ayuda">Por seguridad se guardan solo los 4 últimos dígitos. Una cuenta que ya no se usa se desactiva; no se borra.</p>
              </div>
            </div>
            {cuentas.length === 0 ? (
              <p className="vacio-catalogo">Todavía no hay cuentas. Agregue las cuentas donde los clientes depositan.</p>
            ) : (
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-catalogo-v2 tabla-tarjetas">
                <thead><tr><th>Banco</th><th>Cuenta</th><th>Titular</th><th>Estado</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
                <tbody>{cuentas.map((c) => (
                  <tr key={c.id} className={c.activa ? undefined : 'inactivo'}>
                    <td><strong>{c.banco}</strong><div className="ayuda-campo">{c.uso === 'cobros' ? 'Recibe pagos de clientes' : 'Otro uso'}</div></td>
                    <td data-etiqueta="Cuenta">{MONEDA[c.moneda]} · {TIPO[c.tipo]} · terminada en {c.ultimos4}</td>
                    <td data-etiqueta="Titular">{c.titular ?? <span className="texto-suave">Sin titular anotado</span>}</td>
                    <td data-etiqueta="Estado"><span className={`etiqueta ${c.activa ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{c.activa ? 'Activa' : 'Inactiva'}</span></td>
                    {edita && (
                      <td className="acciones-tarifa">
                        <details className="editar-tarifa">
                          <summary>Editar</summary>
                          <FormularioAccion accion={guardarCuentaBancaria.bind(null, c.id)} boton="Guardar" cancelar>
                            <CamposCuenta c={c} />
                            <label className="casilla"><input type="checkbox" name="activa" defaultChecked={c.activa} /> Activa (se ofrece al registrar abonos)</label>
                          </FormularioAccion>
                        </details>
                      </td>
                    )}
                  </tr>
                ))}</tbody>
              </table></div>
            )}
            {edita && (
              <details className="agregar agregar-catalogo" open={cuentas.length === 0}>
                <summary><IconoTrazo d={ICONO_MAS} tamano={16} />Agregar cuenta bancaria</summary>
                <FormularioAccion accion={guardarCuentaBancaria.bind(null, null)} boton="Agregar" cancelar>
                  <CamposCuenta />
                </FormularioAccion>
              </details>
            )}
          </section>
        </>
      )}
    </div>
  );
}
