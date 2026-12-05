import Link from 'next/link';
import FormularioCotizacion from '@/componentes/FormularioCotizacion';
import { opcionesCotizacion } from '@/lib/cotizacionesServidor';
import { permisosPedidos } from '@/lib/pedidosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { TONELADAS_POR_CAMION } from '@/lib/pedidos';
import type { LineaCotizacion } from '@/lib/cotizaciones';
import type { DatosCotizacion } from '../acciones';

export const dynamic = 'force-dynamic';

type DesdeProspecto = { id: string; empresa: string | null; cliente_id: string | null; producto_id: string | null; camiones_mes: number | null; incoterm: string | null; lugar_id: string | null };

export default async function PaginaNuevaCotizacion({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const { puedeCargar } = await permisosPedidos();
  if (!puedeCargar) {
    return <section className="tarjeta"><h1>Nueva cotización</h1><p>Solo el administrador o un comercial cotizan.</p><Link href="/pedidos/cotizaciones">Volver</Link></section>;
  }
  const sp = await searchParams;
  const o = await opcionesCotizacion();

  // «Cotizar» desde un prospecto (W3a): el cliente ya se creó; se ponen cliente, contacto, Incoterm, lugar y el producto con su volumen.
  let prospecto: DesdeProspecto | null = null;
  let inicial: Partial<DatosCotizacion> | undefined;
  let lineasIniciales: LineaCotizacion[] = [];
  if (sp.prospecto && /^[0-9a-f-]{36}$/i.test(sp.prospecto)) {
    const supabase = await crearClienteServidor();
    const [{ data }, { data: contacto }] = await Promise.all([
      supabase.from('prospectos').select('id, empresa, cliente_id, producto_id, camiones_mes, incoterm, lugar_id').eq('id', sp.prospecto).maybeSingle(),
      supabase.from('prospectos_contactos').select('nombre').eq('prospecto_id', sp.prospecto).order('principal', { ascending: false }).order('creado_en').limit(1).maybeSingle(),
    ]);
    prospecto = (data ?? null) as DesdeProspecto | null;
    if (prospecto?.cliente_id && o.clientes.some((c) => c.id === prospecto!.cliente_id)) {
      inicial = {
        cliente_id: prospecto.cliente_id,
        contacto: (contacto as { nombre: string } | null)?.nombre ?? '',
        ...(prospecto.incoterm ? { incoterm: prospecto.incoterm } : {}),
        ...(prospecto.lugar_id ? { lugar_id: prospecto.lugar_id } : {}),
      };
      if (prospecto.producto_id) {
        const ref = o.precios[`${prospecto.producto_id}|${prospecto.incoterm ?? 'FCA'}|${prospecto.lugar_id ?? ''}`];
        lineasIniciales = [{
          id: '', orden: 1, producto_id: prospecto.producto_id, presentacion: null,
          toneladas: Math.round(Number(prospecto.camiones_mes ?? 1) * TONELADAS_POR_CAMION * 100) / 100 || TONELADAS_POR_CAMION,
          tolerancia_pct: null,
          // Sin precio de lista vigente, el campo queda vacío para escribirlo.
          precio_base: (ref?.precio_lista ?? null) as unknown as number,
          precio_piso: ref?.precio_piso ?? null, ficha_id: null, pedido_id: null, descuentos: [],
        }];
      }
    }
  }

  return (
    <div className="pagina-formulario-pedido">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link></p>
          <h1>Nueva cotización</h1>
          <p className="ayuda">Al emitirla recibe el número de proforma {o.siguienteNumero} y queda válida {o.validez === 1 ? '1 día hábil' : `${o.validez} días hábiles`}.</p>
          {prospecto && inicial && (
            <p className="ayuda">Datos tomados del prospecto <Link href={`/comercial/prospectos/${prospecto.id}`}>{prospecto.empresa}</Link>
              {prospecto.producto_id ? ` (volumen de un mes: ${prospecto.camiones_mes != null ? `${String(prospecto.camiones_mes).replace('.', ',')} camiones` : '1 camión'} de ${TONELADAS_POR_CAMION} t; ajústelo si cotiza otra cantidad)` : ''}.</p>
          )}
        </div>
      </div>
      {o.clientes.length === 0
        ? <section className="tarjeta"><p>No tiene clientes disponibles. Pida al administrador que le asigne clientes en Catálogos → Clientes.</p></section>
        : <FormularioCotizacion id={null} {...o} inicial={inicial} lineasIniciales={lineasIniciales} />}
    </div>
  );
}
