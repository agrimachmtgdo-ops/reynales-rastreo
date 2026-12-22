import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { empresaPublica } from '@/lib/empresa';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { leerCuentaCliente } from '@/lib/cobranzasServidor';
import { cifra, estadoCuenta, monedasCliente, monto, type AbonoCxc, type Moneda } from '@/lib/cobranzas';
import BotonImprimir from '@/componentes/BotonImprimir';

export const dynamic = 'force-dynamic';

const fechaValida = (v: string | undefined) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);
const diaAnterior = (f: string) => new Date(Date.parse(`${f}T12:00:00Z`) - 86_400_000).toISOString().slice(0, 10);

/**
 * R3 · Estado de cuenta PARA EL CLIENTE (diseño «Cobranzas - R3 estado de cuenta para el cliente (impreso)»):
 * membrete, período y moneda, solo lo confirmado en banco, pagos en verificación aparte, cuentas para depositar
 * (4 últimos dígitos) y sin notas internas. Se imprime o se guarda como PDF desde el navegador.
 */
export default async function EstadoParaCliente({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas || !sp.cliente) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Estado de cuenta</h1><p>Elija un cliente en Cobranzas.</p><Link href="/cobranzas">Volver a Cobranzas</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const [{ data: cli }, { data: ctas }, { data: exp }, todo] = await Promise.all([
    supabase.from('clientes').select('id, razon_social, nit_ruc, pais').eq('id', sp.cliente).maybeSingle(),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4').eq('activa', true).eq('clase', 'banco').in('uso', ['cobros', 'cobros_pagos']).order('banco'),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
    leerCuentaCliente(supabase, sp.cliente),
  ]);
  const cliente = cli as { id: string; razon_social: string; nit_ruc: string | null; pais: string } | null;
  if (!cliente || todo.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Estado de cuenta</h1><p>No se encontró el cliente o no tiene permiso para verlo.</p><Link href="/cobranzas">Volver a Cobranzas</Link></section></>;
  }
  const monedas = monedasCliente(todo.cuotas, todo.abonos);
  const moneda: Moneda = sp.moneda === 'BOB' && monedas.includes('BOB') ? 'BOB' : sp.moneda === 'USD' && monedas.includes('USD') ? 'USD' : monedas[0] ?? 'USD';
  const hasta = fechaValida(sp.hasta) && sp.hasta! <= hoy ? sp.hasta! : hoy;
  const desde = fechaValida(sp.desde) && sp.desde! <= hasta ? sp.desde! : hasta.slice(0, 8) + '01';
  const cuentas = new Map(((ctas ?? []) as { id: string; banco: string; moneda: Moneda; ultimos4: string }[]).map((c) => [c.id, c]));
  // Para el cliente: el depósito con su n.º de operación, sin nombres internos.
  const etiqueta = (b: AbonoCxc) => ['Pago recibido', b.numero_operacion ? `op. ${b.numero_operacion}` : null].filter(Boolean).join(' · ');
  const ec = estadoCuenta(moneda, todo.cuotas, todo.abonos, todo.aplicaciones, todo.ajustes, { desde, hasta, hoy }, { formato: formatoFecha, etiquetaAbono: etiqueta });
  const filas = ec.filas.filter((f) => !f.porConfirmar);
  const enVerificacion = todo.abonos.filter((b) => b.estado === 'declarado' && b.moneda === moneda);
  const e = (exp ?? {}) as Record<string, string>;
  const empresa = e.razon_social || (await empresaPublica()).razon_social;
  const datosEmpresa = [e.nit ? `NIT ${e.nit}` : null, [e.direccion, e.ciudad].filter(Boolean).join(', ') || null, e.telefono || null, e.correo || null].filter(Boolean).join(' · ');
  const deposito = [...cuentas.values()].filter((c) => c.moneda === moneda);
  const mon = moneda === 'USD' ? 'dólares (USD)' : 'bolivianos (Bs)';
  // Detalle para el cliente: toneladas y vencimiento, sin términos internos.
  const detalle = (titulo: string, d: string) => `${titulo}${d.match(/vence [^·]+/) ? ` · ${d.match(/vence [^·]+/)![0].trim()}` : ''}`;
  return (
    <>
    <AvisoLectura />
    <div className="cob-impreso-pagina">
      <div className="cob-impreso-barra no-imprimir">
        <Link className="boton secundario" href={`/cobranzas?cliente=${cliente.id}&desde=${desde}&hasta=${hasta}&moneda=${moneda}`}>Volver al estado de cuenta</Link>
        <BotonImprimir principal texto="Imprimir o guardar PDF" />
      </div>
      <article className="cob-hoja">
        <header className="cob-membrete">
          <div className="cob-membrete-empresa">
            <span className="cob-logo" aria-hidden="true">R</span>
            <div><strong>{empresa}</strong>{datosEmpresa && <small>{datosEmpresa}</small>}</div>
          </div>
          <div className="cob-membrete-titulo"><h1>Estado de cuenta</h1><small>Emitido el {formatoFecha(hoy)}</small></div>
        </header>
        <div className="cob-hoja-datos">
          <div><span>CLIENTE</span><strong>{cliente.razon_social}</strong><small>{[cliente.nit_ruc ? `${cliente.pais === 'PE' ? 'RUC' : 'NIT'} ${cliente.nit_ruc}` : null, cliente.pais === 'PE' ? 'Perú' : 'Bolivia'].filter(Boolean).join(' · ')}</small></div>
          <div className="derecha"><span>PERÍODO</span><strong>{formatoFecha(desde)} al {formatoFecha(hasta)}</strong><small>Moneda: {mon}</small></div>
        </div>
        <table className="cob-hoja-tabla">
          <thead><tr><th>Fecha</th><th>Documento</th><th className="num">Cargo</th><th className="num">Pago</th><th className="num">Saldo</th></tr></thead>
          <tbody>
            <tr><td>{formatoFecha(diaAnterior(desde))}</td><td>Saldo anterior</td><td /><td /><td className="num"><strong>{cifra(ec.anterior)}</strong></td></tr>
            {filas.map((f) => (
              <tr key={`${f.tipo}-${f.id}`}>
                <td>{formatoFecha(f.fecha)}</td>
                <td>{f.tipo === 'cargo' ? detalle(f.titulo.replace(/ · cuota \d+ de PED-\w+/, ''), f.detalle) : f.titulo}</td>
                <td className="num">{f.cargo ? cifra(f.cargo) : ''}</td>
                <td className="num">{f.abono ? cifra(f.abono) : ''}</td>
                <td className="num"><strong>{cifra(f.saldo)}</strong></td>
              </tr>
            ))}
          </tbody>
          <tfoot><tr><th>Totales</th><td /><td className="num"><strong>{cifra(ec.cargos)}</strong></td><td className="num"><strong>{cifra(ec.abonos)}</strong></td><td className="num"><strong>{cifra(ec.final)}</strong></td></tr></tfoot>
        </table>
        <div className="cob-hoja-resumen">
          <div className="cob-hoja-saldo">
            <span>Saldo a su cargo al {formatoFecha(hasta)}</span>
            <strong>{monto(Math.max(ec.final, 0), moneda)}</strong>
            <small>Vencido: {monto(ec.vencido, moneda)}{ec.proximaCuota?.vence_el ? ` · Próximo vencimiento: ${formatoFecha(ec.proximaCuota.vence_el)}` : ''}{ec.final < 0 ? ` · A su favor: ${monto(-ec.final, moneda)}` : ''}</small>
          </div>
          {enVerificacion.length > 0 && (
            <div className="cob-hoja-verificacion">
              <span>Pagos en verificación</span>
              {enVerificacion.map((b) => <strong key={b.id}>{monto(b.monto, b.moneda)}{b.numero_operacion ? ` (op. ${b.numero_operacion})` : ''}</strong>)}
              <small>Se descontarán cuando se acrediten en nuestra cuenta.</small>
            </div>
          )}
        </div>
        {deposito.length > 0 && (
          <div className="cob-hoja-cuentas">
            <span>CUENTAS PARA DEPOSITAR</span>
            {deposito.map((c) => <small key={c.id}>{c.banco} · cuenta en {c.moneda === 'USD' ? 'USD' : 'Bs'} terminada en {c.ultimos4} · a nombre de {empresa}</small>)}
            <small className="tenue">El número completo lo confirma su ejecutivo comercial.</small>
          </div>
        )}
        <footer className="cob-hoja-pie"><small>Consultas: su ejecutivo comercial{e.correo ? ` · ${e.correo}` : ''}</small></footer>
      </article>
    </div>
    </>
  );
}
