import type { Metadata, Viewport } from 'next';
import { headers } from 'next/headers';
import { createClient } from '@supabase/supabase-js';
import { ErrorConsulta } from '@/lib/errores';
import FirmaCliente from './FirmaCliente';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';
import { NombreEmpresa, RazonSocialEmpresa } from '@/componentes/EmpresaContexto';

export const dynamic = 'force-dynamic';

export async function generateMetadata(): Promise<Metadata> {
  return {
    title: tituloPagina(await empresaPublica(), 'Firmar contrato'),
    robots: { index: false, follow: false },
    referrer: 'no-referrer',
  };
}

export const viewport: Viewport = { width: 'device-width', initialScale: 1, themeColor: '#00963f' };

interface EnlaceContrato {
  estado: 'para_firmar' | 'firmado' | 'vencido' | 'no_disponible' | 'anulado' | 'no_existe';
  numero?: string;
  huella?: string;
  codigo?: string;
  titulo?: string[];
  partes?: { vendedor?: string; comprador?: string };
  clausulas?: { titulo: string; texto: string }[];
  contacto?: string;
  cargo?: string | null;
  vence_en?: string;
  firmado_en?: string | null;
  firma_reynales?: { nombre: string | null; cargo: string | null; en: string | null };
}

const hora = (iso: string) => new Date(iso).toLocaleString('es-BO', {
  timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false,
});
const dia = (iso: string) => new Date(iso).toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric' });

/**
 * W5b · Página del enlace de firma que recibe el cliente por WhatsApp: 1 revisar, 2 firmar con el dedo, 3 confirmar.
 * Pública (sin sesión): la base solo responde a un enlace vigente, enviado al número registrado del contacto.
 */
export default async function FirmarContrato({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  let k: EnlaceContrato = { estado: 'no_existe' };
  if (/^[0-9a-f]{32}$/.test(token)) {
    const supabase = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const agente = (await headers()).get('user-agent');
    const { data, error } = await supabase.rpc('contrato_por_enlace', { p_token: token, p_agente: agente });
    // Un fallo de la consulta no es «enlace inexistente»: se muestra la pantalla de error con «Reintentar».
    if (error) throw new ErrorConsulta('el contrato', error);
    if (data) k = data as EnlaceContrato;
  }
  const comprador = k.partes?.comprador ?? 'el comprador';

  return (
    <main className="firmar-contrato">
      <header className="cabeza-firma">
        <span><NombreEmpresa /></span>
        <h1>{k.numero ? `Contrato ${k.numero}` : 'Contrato'}</h1>
        {k.titulo?.[1] && <p>{k.titulo[1].replace(/\s*N\.º.*$/, '').toLowerCase().replace(/^de /, '').replace(/^\w/, (l) => l.toUpperCase())} · {comprador}</p>}
      </header>

      {k.estado === 'no_existe' && (
        <section className="paso-firma"><p className="alerta">Este enlace no existe o fue reemplazado por uno nuevo. Revise el último mensaje de <NombreEmpresa /> en WhatsApp.</p></section>
      )}
      {k.estado === 'anulado' && (
        <section className="paso-firma"><p className="alerta">Este contrato fue anulado y ya no se puede firmar. <NombreEmpresa /> le enviará el contrato correcto.</p></section>
      )}
      {k.estado === 'vencido' && (
        <section className="paso-firma"><p className="alerta">El enlace venció el {k.vence_en ? dia(k.vence_en) : ''}. Pida uno nuevo a <NombreEmpresa /> por WhatsApp.</p></section>
      )}
      {k.estado === 'no_disponible' && (
        <section className="paso-firma"><p className="alerta">Este contrato todavía no está listo para su firma.</p></section>
      )}

      {k.estado === 'firmado' && (
        <section className="paso-firma">
          <p className="firmado-ok">✓ Contrato firmado{k.firmado_en ? ` el ${hora(k.firmado_en)}` : ''}</p>
          <p className="ayuda">Gracias. Recibirá la copia firmada por ambas partes, con su hoja de constancia, por este mismo WhatsApp.</p>
          <a className="boton secundario boton-bloque" href={`/f/${token}/pdf`} target="_blank" rel="noopener noreferrer">Ver contrato firmado (PDF)</a>
        </section>
      )}

      {k.estado === 'para_firmar' && (
        <>
          <section className="paso-firma">
            <p className="paso-titulo">1 · REVISE EL CONTRATO</p>
            <div className="resumen-contrato" tabIndex={0} aria-label="Cláusulas del contrato">
              <strong>{(k.titulo ?? []).join(' ')}</strong>
              <span className="ayuda">Vendedor: {k.partes?.vendedor ?? <RazonSocialEmpresa />} · Comprador: {comprador}</span>
              {(k.clausulas ?? []).map((c, i) => (
                <p key={i}><b>{c.titulo.toUpperCase()}.</b> {c.texto}</p>
              ))}
              {k.firma_reynales?.en && (
                <span className="ayuda">Firmado por <NombreEmpresa /> el {hora(k.firma_reynales.en)} ({k.firma_reynales.nombre}, {k.firma_reynales.cargo}).</span>
              )}
            </div>
            <a className="boton secundario boton-bloque" href={`/f/${token}/pdf`} target="_blank" rel="noopener noreferrer">Ver contrato completo (PDF)</a>
          </section>
          <FirmaCliente token={token} nombre={k.contacto ?? ''} cargo={k.cargo ?? null} empresa={comprador} vence={k.vence_en ? dia(k.vence_en) : ''} />
        </>
      )}

      {k.huella && (
        <p className="pie-firma">Huella del contrato {k.huella.slice(0, 16).toUpperCase()}… · verificable en <a href={`/v/${k.codigo}`}>/v/{k.codigo}</a></p>
      )}
    </main>
  );
}
