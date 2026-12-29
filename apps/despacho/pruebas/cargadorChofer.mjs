// Cargador para probar la lógica de la app de choferes sin teléfono: los módulos nativos se cambian por memoria.
// «globalThis.telefono» es lo que queda guardado en el aparato; sobrevive a un reinicio (cargar el módulo otra vez con «?v=2»).
import { existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const CHOFER = new URL('../../chofer/src/', import.meta.url).href;
const FALSOS = {
  'expo-sqlite/kv-store': 'export default { getItem: async (k) => globalThis.telefono.estado[k] ?? null, setItem: async (k, v) => { globalThis.telefono.estado[k] = v; } };',
  'expo-sqlite': `
    const base = { withTransactionAsync: (f) => f(), execAsync: async () => {},
      getAllAsync: async (q) => q.startsWith('PRAGMA') ? [{ name: 'solo_wifi' }, { name: 'a' }] : q.includes('fotos_pendientes') ? [...globalThis.telefono.fotos] : [],
      getFirstAsync: async (q) => q.includes('fotos_pendientes') ? { n: globalThis.telefono.fotos.length } : { n: 0 },
      runAsync: async (q, ...p) => {
        const f = globalThis.telefono.fotos;
        if (q.startsWith('INSERT') && !f.some((x) => x.ruta === p[0])) f.push({ ruta: p[0], asignacion: p[1], archivo: p[2], intentos: 0, solo_wifi: p[4] });
        if (q.startsWith('DELETE FROM fotos')) globalThis.telefono.fotos = f.filter((x) => x.ruta !== p[0]);
      } };
    export const openDatabaseAsync = async () => base;`,
  'expo-file-system': `
    export const Paths = { document: 'doc' };
    export class Directory { exists = true; create() {} }
    export class File { constructor(a) { this.uri = a; } get exists() { return globalThis.telefono.archivos.has(this.uri); } delete() { globalThis.telefono.archivos.delete(this.uri); } async arrayBuffer() { return new ArrayBuffer(1); } copy() {} }`,
  'expo-location': 'export const getLastKnownPositionAsync = async () => null;',
  'expo-network': "export const NetworkStateType = { WIFI: 'WIFI' }; export const getNetworkStateAsync = async () => ({ type: 'WIFI', isConnected: true });",
  './supabase': 'export const supabase = { rpc: (...a) => globalThis.servidor.rpc(...a), storage: { from: () => ({ upload: (...a) => globalThis.servidor.upload(...a) }) } };',
  './telefono': 'export const estadoTelefono = async () => ({}); export const hayInternet = async () => true;',
  './demora': 'export const enviarDemorasPendientes = async () => {};',
  './avisos': 'export const confirmarAvisos = async () => {}; export const recibirAvisos = async () => {};',
};

export async function resolve(especificador, contexto, siguiente) {
  const desde = contexto.parentURL ?? '';
  if (desde.startsWith(CHOFER)) {
    if (FALSOS[especificador]) return { url: `data:text/javascript,${encodeURIComponent(FALSOS[especificador])}`, shortCircuit: true };
    if (especificador === '@reynales/shared') return { url: new URL('../../../packages/shared/src/index.ts', import.meta.url).href, shortCircuit: true };
    if (especificador.startsWith('./')) {
      // El reinicio («?v=2») alcanza también a lo que importa: nada queda en memoria.
      const u = new URL(`${especificador}.ts`, desde);
      if (existsSync(fileURLToPath(u))) return { url: u.href + new URL(desde).search, shortCircuit: true };
    }
  }
  if (/\/packages\/shared\//.test(desde) && especificador.startsWith('./')) return { url: new URL(`${especificador}.ts`, desde).href, shortCircuit: true };
  return siguiente(especificador, contexto);
}
