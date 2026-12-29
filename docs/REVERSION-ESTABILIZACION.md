# Respaldo y vuelta atrás · Estabilización del ERP

Para quien publique las migraciones `20280813000100` en adelante. Nada de esto se ejecuta en producción sin autorización de Gerencia. `$BASE` es la conexión a la base que corresponda; las claves no se escriben en el repositorio.

## 1. Antes de migrar

1. Elegir una hora sin turnos por entregar, cargas en curso ni cierres del día, y anotarla.
2. Respaldar la base, esquema y datos, en un equipo fuera de Supabase:

   ```bash
   pg_dump -Fc -d "$BASE" -f antes.dump
   pg_dump -s -O -x -d "$BASE" -f antes_esquema.sql
   ```

3. Respaldar los archivos aparte (punto 5). **El respaldo de la base de Supabase no incluye los archivos del almacenamiento: solo su lista.**
4. Probar el respaldo, no solo guardarlo. Restaurarlo en una base vacía y comparar con el original, tomado a la misma hora:

   | Qué comparar | Cómo |
   |---|---|
   | Filas | `count(*)` de turnos, eventos de turno, movimientos de lote, cobros, pagos, cotizaciones y pedidos |
   | Saldos | saldo por cuenta y existencias por lote en las pantallas o funciones de siempre |
   | Seguridad | `supabase/tests/900_guardia_seguridad.sql` |
   | Archivos | cantidad y huella SHA-256 de cada uno |

5. Anotar la versión publicada del sitio, para poder volver a ella, y qué controles están encendidos.

Si algo no coincide, no se migra.

## 2. Qué conviene revertir

| Situación | Qué hacer |
|---|---|
| Falla una pantalla o un texto | **Solo el sitio.** Es lo primero que se intenta: es inmediato y no toca datos |
| Un control detiene la operación | Apagar ese control. No se revierte nada |
| Una regla de la base está mal | Volver el sitio y revertir desde la última migración hasta esa; o, mejor, corregir con una migración nueva |
| Ya hay varios días de trabajo con lo nuevo | No revertir la base: corregir hacia adelante |
| Se dañaron datos | No sirve la reversión. Restaurar el respaldo en una base aparte y recuperar solo lo afectado |

El sitio anterior puede funcionar con la base nueva: al comparar las dos bases, no falta ninguna tabla, columna, función ni permiso que el sitio anterior pudiera usar; solo hay de más. Las reglas nuevas siguen vigentes y sus avisos pueden verse con textos menos claros.

La base anterior con el sitio nuevo **no** funciona. Por eso, siempre: primero el sitio, después la base.

## 3. Cómo volver atrás

1. Apagar los controles nuevos que estén encendidos.
2. Publicar otra vez la versión anterior del sitio y comprobar que abre.
3. Respaldar la base como está ahora (punto 1.2). Es otro respaldo: no reemplaza el anterior.
4. Ejecutar las reversiones **de la más nueva a la más vieja**, de una en una, y parar en la primera que falle:

   ```bash
   psql -X -v ON_ERROR_STOP=1 -d "$BASE" -f supabase/revertir/20280824000100_conteo_y_registros_tardios.sql
   ```

5. Quitar del historial de migraciones de Supabase las que se revirtieron (`supabase migration repair --status reverted <número>`). Si no, no se volverán a aplicar.
6. Correr `supabase/tests/900_guardia_seguridad.sql` y repetir las comparaciones del punto 1.4.

Cada reversión es una sola transacción: copia lo que va a quitar, comprueba la copia fila por fila y recién entonces quita. Si algo no coincide, si alguien está usando las tablas o si cambiaría un importe ya registrado, se detiene y la base queda como estaba.

### Cuándo se detiene y qué hacer

| Reversión | Se detiene si… | Salida |
|---|---|---|
| `20280824000100` | hay conciliaciones de conteo pendientes | Resolverlas en Producción › Confiabilidad y repetir |
| `20280822000100`, `20280817000100` | cambiaría el saldo de un día, un mes cerrado, una conciliación o un arqueo; el mensaje nombra los cobros | **Dejar puestas las dos** y seguir con las demás. No borrar ni editar cobros para que pase |
| `20280821000200` | hay camiones con el último bulto sin facturar | Facturarlos y repetir |
| `20280813000200` | hay controles de operación encendidos o turnos por regularizar | Apagarlos o decidirlos y repetir |
| `20280813000100` | hay turnos cancelados con registros propios | Dejar puesta esta migración: esos registros son historia |

Con un aviso, pero sin detenerse: `20280820000100` si quedan salidas irregulares sin regularizar, y `20280821000200` si quedan últimos bultos en planta. Anotarlas y seguirlas a mano.

Las reversiones no borran ni cambian movimientos, cobros, asientos ni bitácoras anteriores. Los contramovimientos ya hechos también se quedan.

## 4. Consultar lo guardado

Lo que se quita queda en el esquema `respaldos`, en una tabla nueva por reversión (`tabla_AAAAMMDDhhmmss…`). Repetir la reversión no pisa las copias anteriores. Los usuarios del sistema no pueden leerlas; solo el administrador de la base.

```sql
-- Qué hay, de qué reversión y con cuántas filas
select c.relname, obj_description(c.oid) from pg_class c
 where c.relnamespace = 'respaldos'::regnamespace and c.relkind = 'r' order by 1;

-- Un caso
select * from respaldos."salidas_irregulares_AAAAMMDDhhmmss…" where numero = 1;
```

Al volver a aplicar una migración, sus tablas nacen vacías y lo guardado **no vuelve solo**. Se devuelve con `insert into public.tabla select … from respaldos.copia`, primero las tablas principales y después sus detalles, ensayado antes en una copia de la base. La prueba 689 lo hace con todas las tablas.

No borrar copias de `respaldos` sin autorización de Gerencia.

## 5. Archivos: evidencias y comprobantes

| Evidencia | Depósito y carpeta |
|---|---|
| Salidas irregulares | `erp/salidas` |
| Excepciones de Calidad | `erp/excepciones-calidad` |
| Aprobación excepcional de un turno | `erp/turnos-excepcion` |
| Evidencias del turno | `erp/evidencias-turno` |
| Comprobante del cobro reconocido en un pedido | `erp/regularizaciones` |
| Comprobantes de las pantallas anteriores (solo lectura) | `cobranzas`, `tesoreria` |

El respaldo de HIS-EXT guarda la referencia escrita del documento, no un archivo.

**Respaldar.** Copiar todos los depósitos a un lugar fuera de Supabase, el mismo día que la base, con una lista de depósito, ruta, tipo y huella SHA-256. Hace falta la clave de servicio, que solo maneja el administrador. Repetirlo al menos una vez por semana y antes de cada migración: lo que se suba después de la última copia no se puede recuperar.

**Si se pierde un archivo.** El panel dice «El archivo está registrado, pero falta en el almacenamiento». El registro y su historia siguen.

1. No borrar el registro ni subir otra foto en su lugar.
2. Buscarlo en la copia y comprobar su huella.
3. Subirlo con la clave de servicio al mismo depósito y ruta, permitiendo reemplazar (`x-upsert: true`).
4. Abrirlo desde el panel.

**Si se pierde todo.** Primero restaurar la base, que devuelve la lista de archivos; después subirlos desde la copia; al final comparar todas las huellas.

## 6. Pruebas repetibles

| Prueba | Qué comprueba |
|---|---|
| `bash supabase/tests/689_reversion_conserva_historial.sh BASE` | Revierte y vuelve a aplicar con datos: nada se pierde, nada más cambia. Con `20280828000100` como segundo dato recorre las 21 migraciones |
| `node supabase/tests/690_reversiones_con_copia.mjs` | Ninguna reversión borra sin copiar antes. Obligatoria para toda reversión nueva |
| `bash supabase/tests/691_evidencias_almacenamiento.sh BASE` | Subida, permisos, pérdida y recuperación con el almacenamiento verdadero. Necesita Docker |
| `supabase/tests/692_evidencias_por_perfil.sql` | Quién lee cada carpeta de evidencias |

Todas usan copias locales y datos inventados. Nunca se corren contra producción.

No se ensayó con el proyecto real de Supabase: el tiempo que tarda una copia completa de la base y de los archivos se mide en el ensayo previo a publicar.
