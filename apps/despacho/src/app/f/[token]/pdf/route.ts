import { pdfContratoPorEnlace } from '@/lib/pdf/contratoServidor';
import { nombreArchivoContrato } from '@/lib/contrato';
import { empresaPublica } from '@/lib/empresa';

const nombreEmpresa = async () => (await empresaPublica()).nombre_corto;

export const dynamic = 'force-dynamic';

/**
 * W5b · PDF del contrato desde el enlace del cliente: lo abre el cliente antes de firmar y lo descarga WhatsApp para
 * adjuntarlo (al enviar el enlace y la copia final). La base solo lo entrega con un enlace vigente o firmado hace < 90 días.
 */
export async function GET(_: Request, { params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  if (!/^[0-9a-f]{32}$/.test(token)) return new Response('Enlace no válido.', { status: 404 });
  let r: Awaited<ReturnType<typeof pdfContratoPorEnlace>>;
  try {
    r = await pdfContratoPorEnlace(token);
  } catch (e) {
    // El enlace es válido pero el PDF no se pudo armar (por ejemplo, la base no dio los datos de la empresa):
    // no se entrega un contrato con otro nombre o sin logo; se vuelve a intentar.
    console.error('PDF por enlace', e);
    return new Response('No se pudo armar el PDF del contrato. Vuelva a intentarlo en un momento.', {
      status: 503, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Retry-After': '30', 'Cache-Control': 'no-store' },
    });
  }
  if (!r) return new Response(`El enlace venció o ya no es válido. Pida uno nuevo a ${await nombreEmpresa()}.`, { status: 404 });
  const archivo = nombreArchivoContrato(r.contrato.numero).replace(/\s+/g, '-').replace(/\.pdf$/, r.contrato.estado === 'firmado' ? '-firmado.pdf' : '.pdf');
  return new Response(new Uint8Array(r.pdf), {
    headers: {
      'Content-Type': 'application/pdf',
      'Content-Disposition': `inline; filename="${archivo}"`,
      'Cache-Control': 'private, no-store',
      'X-Robots-Tag': 'noindex, nofollow',
    },
  });
}
