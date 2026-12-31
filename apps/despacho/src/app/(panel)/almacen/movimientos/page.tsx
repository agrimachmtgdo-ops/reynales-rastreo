import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import type { PendientesAlmacen } from '@/lib/almacenes';
import type { Panorama } from '@/lib/almacenesV22';
import { falloAlmacen, leerFirmas, leerSectores } from '@/lib/almacenesServidor';
import MarcoV22 from '../v22/Marco';
import Operaciones, { type OperacionHecha, type VistaOperaciones } from './Operaciones';

export const dynamic = 'force-dynamic';
const SELECT = `id, tipo, documento_tipo, documento_id, documento, metodo, estado, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, completos, parciales, detalle, ocurrido_en, registrado_en, observacion, motivo_anulacion, destino_tipo, posicion, entregado_por, recibido_por,
  producto:productos(id, nombre), lote:lotes_producidos(codigo, presentacion), origen:alm_sectores!alm_operaciones_origen_sector_id_fkey(nave, sector), sector:alm_sectores!alm_operaciones_sector_id_fkey(nave, sector), silo:silos(codigo)`;

/** Almacenes › Operaciones internas: transferir, recibir, devolver, reenvasar y entregar lo autorizado. */
export default async function PaginaOperaciones({ searchParams }: { searchParams: Promise<{ op?: string; doc?: string }> }) {
  const aviso = (await avisoSinAcceso('/almacen/movimientos')) ?? (await avisoConteoAbierto('Operaciones internas'));
  if (aviso) return aviso;
  const { op, doc } = await searchParams, s = await crearClienteServidor();
  const [pan, pen, ver, sec, { data: permisos }, hechas, firmas] = await Promise.all([s.rpc('alm_panorama'), s.rpc('alm_pendientes'), s.rpc('alm_operaciones_ver'), leerSectores(s), consultarPermisos(s),
    s.from('alm_operaciones').select(SELECT).order('registrado_en', { ascending: false }).limit(200), leerFirmas(s)]);
  const mal = pan.error ?? pen.error ?? ver.error ?? sec.error ?? hechas.error;
  return (<><AvisoLectura /><MarcoV22>
    <Operaciones inicial={op ?? ''} busca={doc ?? ''} error={mal ? falloAlmacen('pudieron leer las operaciones', mal) : null} p={pan.data as Panorama | null} pendientes={pen.data as PendientesAlmacen | null}
      v={ver.data as VistaOperaciones | null} sectores={sec.sectores.filter((x) => x.activo)} hechas={(hechas.data ?? []) as unknown as OperacionHecha[]} firmas={firmas} registra={permisos.registraLotes} jefe={permisos.operaPlanta} anulaTodo={permisos.veBalance} />
  </MarcoV22></>);
}
