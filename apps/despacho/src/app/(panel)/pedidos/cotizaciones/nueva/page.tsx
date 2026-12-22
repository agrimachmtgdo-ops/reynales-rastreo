import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import FormularioCotizacion from '@/componentes/FormularioCotizacion';
import { opcionesCotizacion } from '@/lib/cotizacionesServidor';
import { cargarLibres } from '@/lib/libresServidor';
import { permisosPedidos } from '@/lib/pedidosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { TONELADAS_POR_CAMION } from '@/lib/pedidos';
import type { LineaCotizacion } from '@/lib/cotizaciones';
import type { DatosCotizacion } from '../acciones';
import { incotermDe, juntarDatos, mismoLugar, presentacionNormal, productoPorNombre, volumenToneladas, type DatosChat } from '@/lib/whatsappCotizar';

export const dynamic = 'force-dynamic';

type DesdeProspecto = { id: string; empresa: string | null; cliente_id: string | null; producto_id: string | null; camiones_mes: number | null; incoterm: string | null; lugar_id: string | null };

export default async function PaginaNuevaCotizacion({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const { puedeCargar } = await permisosPedidos();
  if (!puedeCargar) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Nueva cotización</h1><p>Solo el administrador o un comercial cotizan.</p><Link href="/pedidos/cotizaciones">Volver</Link></section></>;
  }
  const sp = await searchParams;
  const [o, libres] = await Promise.all([opcionesCotizacion(), cargarLibres()]);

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

  // A3 · «Cotizar con estos datos» desde una conversación de WhatsApp: lo que la IA ya leyó del chat.
  let desdeChat: { conversacion: string; nombre: string; datos: DatosChat; usados: string[]; faltan: string[]; avisoLugar: string | null } | null = null;
  if (!inicial && sp.conversacion && /^[0-9a-f-]{36}$/i.test(sp.conversacion)) {
    const supabase = await crearClienteServidor();
    const [{ data: conv }, { data: analisis }, { data: pros }] = await Promise.all([
      supabase.from('wa_conversaciones').select('id, telefono, nombre_perfil, cliente_id').eq('id', sp.conversacion).maybeSingle(),
      supabase.from('wa_analisis').select('datos').eq('conversacion_id', sp.conversacion).eq('estado', 'hecho')
        .order('hasta_momento', { ascending: false }).limit(10),
      supabase.from('prospectos').select('producto_id, camiones_mes, incoterm, lugar_id').eq('conversacion_id', sp.conversacion).maybeSingle(),
    ]);
    const c = conv as { id: string; telefono: string; nombre_perfil: string | null; cliente_id: string | null } | null;
    if (c?.cliente_id && o.clientes.some((x) => x.id === c.cliente_id)) {
      const datos = juntarDatos((analisis ?? []) as { datos: DatosChat | null }[]);
      const p = pros as { producto_id: string | null; camiones_mes: number | null; incoterm: string | null; lugar_id: string | null } | null;
      const usados: string[] = [];
      const faltan: string[] = [];
      const producto = productoPorNombre(datos.producto, o.productos) ?? o.productos.find((x) => x.id === p?.producto_id) ?? null;
      const volumen = volumenToneladas(datos.volumen);
      const toneladas = volumen?.toneladas ?? (p?.camiones_mes ? Math.round(p.camiones_mes * TONELADAS_POR_CAMION * 100) / 100 : null);
      // Sin Incoterm dicho: el del prospecto, o CPT para Perú (lo habitual, precio con flete hasta Desaguadero).
      const incoterm = incotermDe(datos.incoterm) ?? incotermDe(p?.incoterm) ?? (c.telefono.startsWith('51') ? 'CPT' : null);
      let lugar: string | null = incoterm && p?.lugar_id && p.incoterm === incoterm ? p.lugar_id : null;
      if (incoterm && !lugar) lugar = ((await supabase.rpc('lugar_precio_habitual', { p_incoterm: incoterm })).data as string | null) ?? null;
      const presentacion = presentacionNormal(datos.presentacion);
      if (producto) usados.push(`producto ${producto.nombre}${datos.producto ? ` («${datos.producto}»)` : ''}`); else faltan.push('producto');
      if (toneladas) usados.push(volumen?.camiones ? `${volumen.camiones} camiones × ${TONELADAS_POR_CAMION} t = ${toneladas} t` : `${toneladas} t`); else faltan.push('cantidad');
      if (presentacion) usados.push(`presentación ${presentacion}`); else faltan.push('presentación');
      if (incoterm) usados.push(`Incoterm ${incoterm}${datos.incoterm ? '' : ' (supuesto)'}`); else faltan.push('Incoterm');
      faltan.push('mes de inicio');
      const nombreLugar = o.lugares.find((l) => l.id === lugar)?.nombre ?? null;
      const ref = producto && incoterm ? o.precios[`${producto.id}|${incoterm}|${lugar ?? ''}`] : undefined;
      if (producto && incoterm && !ref?.precio_lista) faltan.push('precio (no hay precio de lista para ese Incoterm y lugar)');
      inicial = {
        cliente_id: c.cliente_id,
        contacto: c.nombre_perfil ?? `+${c.telefono}`,
        ...(incoterm ? { incoterm } : {}),
        ...(lugar ? { lugar_id: lugar } : {}),
        nota_interna: datos.destino ? `Pidió entrega en ${datos.destino} (WhatsApp).` : null,
      };
      if (producto || toneladas) {
        lineasIniciales = [{
          id: '', orden: 1, producto_id: producto?.id ?? '', presentacion,
          toneladas: (toneladas ?? TONELADAS_POR_CAMION) as number, tolerancia_pct: null,
          precio_base: (ref?.precio_lista ?? null) as unknown as number,
          precio_piso: ref?.precio_piso ?? null, ficha_id: null, pedido_id: null, descuentos: [],
        }];
      }
      desdeChat = {
        conversacion: c.id, nombre: c.nombre_perfil ?? `+${c.telefono}`, datos, usados, faltan,
        // Corrección 3: el aviso de lugar lo muestra el formulario, con «Cambiar a…» y «Mantener».
        avisoLugar: null,
      };
    }
  }

  return (
    <>
    <AvisoLectura />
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
          {desdeChat && (
            <div className="wa-caja oro cot-desde-chat">
              <p><strong>Datos tomados de la conversación de WhatsApp con {desdeChat.nombre}</strong> · <Link href={`/comercial/whatsapp?c=${desdeChat.conversacion}`}>Ver la conversación</Link></p>
              {desdeChat.usados.length > 0 && <p>Se llenó: {desdeChat.usados.join(' · ')}. El precio es el de lista vigente.</p>}
              {desdeChat.faltan.length > 0 && <p><strong>Falta:</strong> {desdeChat.faltan.join(', ')}. Complételo antes de emitir.</p>}
              {desdeChat.avisoLugar && <p className="cot-aviso-lugar">{desdeChat.avisoLugar}</p>}
              <p className="ayuda">Revise cada dato: la IA solo leyó el chat. Al emitir, la proforma sigue el camino de siempre (PDF, envío por WhatsApp y contrato).</p>
            </div>
          )}
        </div>
      </div>
      {o.clientes.length === 0
        ? <section className="tarjeta"><p>No tiene clientes disponibles. Pida al administrador que le asigne clientes en Catálogos → Clientes.</p></section>
        : <FormularioCotizacion id={null} {...o} libres={libres} inicial={inicial} lineasIniciales={lineasIniciales} conversacion={desdeChat?.conversacion ?? null}
            lugarPedidoInicial={desdeChat?.datos.destino ?? null} />}
    </div>
    </>
  );
}
