import { descarga } from '@/lib/supabase/server';
import type { NextRequest } from 'next/server';
import { asegurarContrato, guardarPdfContrato } from '@/lib/pdf/contratoServidor';
import { nombreArchivoContrato } from '@/lib/contrato';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/**
 * W5a · PDF del contrato (hoja del contrato + hoja de constancia), dibujado desde el contenido congelado con las firmas
 * que tenga en este momento. Si la proforma está aprobada y todavía no hay contrato, lo genera.
 * Cada cambio de estado deja además una copia guardada en los documentos de la cotización.
 */
async function generar(req: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('No encontrado.', { status: 404 });
  const r = await asegurarContrato(id);
  if (!r.ok) return new Response(r.mensaje, { status: 404, headers: { 'Content-Type': 'text/plain; charset=utf-8' } });
  const g = await guardarPdfContrato(r.contrato);
  if (!g.pdf) return new Response(g.mensaje ?? 'No se pudo armar el PDF.', { status: 500, headers: { 'Content-Type': 'text/plain; charset=utf-8' } });
  return new Response(new Uint8Array(g.pdf), {
    headers: {
      'Content-Type': 'application/pdf',
      'Content-Disposition': `${req.nextUrl.searchParams.has('descargar') ? 'attachment' : 'inline'}; filename="${nombreArchivoContrato(r.contrato.numero)}"`,
      'Cache-Control': 'no-store',
      'Referrer-Policy': 'no-referrer',
    },
  });
}

export const GET = descarga(generar);
