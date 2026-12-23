import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaHoraBo } from '@/lib/fechas';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import FormularioCotizacion from '@/componentes/FormularioCotizacion';
import { opcionesCotizacion } from '@/lib/cotizacionesServidor';
import { cargarLibres } from '@/lib/libresServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { codigoCotizacion, COLUMNAS_LINEAS, normalizarLineas, type Cotizacion } from '@/lib/cotizaciones';

export const dynamic = 'force-dynamic';

export default async function PaginaEditarCotizacion({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sinAcceso = await avisoSinAcceso(`/pedidos/cotizaciones/${id}/editar`);
  if (sinAcceso) return sinAcceso;
  const supabase = await crearClienteServidor();
  const [{ data }, { data: filas }, o, libres] = await Promise.all([
    supabase.from('cotizaciones').select('*').eq('id', id).maybeSingle(),
    supabase.from('cotizacion_lineas').select(COLUMNAS_LINEAS).eq('cotizacion_id', id),
    opcionesCotizacion(),
    cargarLibres(supabase),
  ]);
  const c = data as Cotizacion | null;
  if (!c) notFound();
  const codigo = codigoCotizacion(c, false);
  if (c.estado !== 'borrador') {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta"><h1>Cotización {codigo ?? ''}</h1>
        <p>Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión desde su ficha.</p>
        <Link href={`/pedidos/cotizaciones/${id}`}>Volver a la cotización</Link>
      </section>
      </>
    );
  }
  // Si el cliente ya no está entre los propios (por ejemplo, otro comercial), se muestra igual para no perderlo.
  const clientes = o.clientes.some((x) => x.id === c.cliente_id) ? o.clientes
    : [...o.clientes, { id: c.cliente_id, contacto: null, nombre: (await supabase.from('clientes').select('razon_social').eq('id', c.cliente_id).maybeSingle()).data?.razon_social ?? 'Cliente' }];
  // Corrección 3: quién decidió «Mantener» el lugar y a qué hora.
  const quienMantuvo = c.lugar_mantenido_por
    ? `${(await supabase.from('usuarios').select('nombre').eq('id', c.lugar_mantenido_por).maybeSingle()).data?.nombre ?? 'Usuario'}${c.lugar_mantenido_en
      ? `, ${fechaHoraBo(c.lugar_mantenido_en)}` : ''}`
    : null;
  // I4 · quién decidió «Mantener» la regla marítima y a qué hora.
  const quienRegla = c.regla_mantenida_por
    ? `${(await supabase.from('usuarios').select('nombre').eq('id', c.regla_mantenida_por).maybeSingle()).data?.nombre ?? 'Usuario'}${c.regla_mantenida_en
      ? `, ${fechaHoraBo(c.regla_mantenida_en)}` : ''}`
    : null;
  return (
    <>
    <AvisoLectura />
    <div className="pagina-formulario-pedido">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link> › <Link href={`/pedidos/cotizaciones/${id}`}>{codigo ? `Proforma ${codigo}` : 'Borrador'}</Link></p>
          <h1>{codigo ? `Proforma ${codigo} · versión ${c.version}` : 'Cotización en borrador'}</h1>
          <p className="ayuda">{codigo ? `Al emitirla conserva el número ${codigo} y reemplaza a la versión ${c.version - 1}.` : `Al emitirla recibe el número ${o.siguienteNumero}.`}</p>
        </div>
      </div>
      <FormularioCotizacion id={id} {...o} clientes={clientes} numeroAnterior={codigo} libres={libres}
        inicial={{ ...c,
          anticipo_pct: c.anticipo_pct != null ? Number(c.anticipo_pct) : null, recargo_pct_semana: c.recargo_pct_semana != null ? Number(c.recargo_pct_semana) : null,
          recargo_tope_pct: c.recargo_tope_pct != null ? Number(c.recargo_tope_pct) : null }}
        lineasIniciales={normalizarLineas(filas)}
        puertoInicial={c.puerto_embarque_id ?? null} fronteraInicial={c.frontera_salida_id ?? null} cargaInicial={c.lugar_carga_id ?? null}
        parcialesInicial={{ permitidos: c.embarques_parciales ?? null, detalle: c.embarques_parciales_detalle ?? null }} lugarPedidoInicial={c.lugar_pedido ?? null} mantenidoPara={c.lugar_mantenido_para ?? null} mantenidoPor={quienMantuvo}
        reglaMantenidaPara={c.regla_mantenida_para ?? null} reglaMantenidaPor={quienRegla} />
    </div>
    </>
  );
}
