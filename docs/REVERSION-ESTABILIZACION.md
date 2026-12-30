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

`20280829000100` no borra nada: los conteos ya confirmados y sus conciliaciones siguen valiendo, y los que se confirmen después dejan de vigilar lo tardío. `20280829000200` devuelve la regla anterior: quien no tiene ficha vuelve a pasar como ajeno, y el inventario inicial vuelve a nacer liberado.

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
| `bash supabase/tests/689_reversion_conserva_historial.sh BASE` | Revierte y vuelve a aplicar con datos: nada se pierde, nada más cambia. Con `20280829000200` como segundo dato recorre las 23 migraciones |
| `node supabase/tests/690_reversiones_con_copia.mjs` | Ninguna reversión borra sin copiar antes. Obligatoria para toda reversión nueva |
| `bash supabase/tests/691_evidencias_almacenamiento.sh BASE` | Subida, permisos, pérdida y recuperación con el almacenamiento verdadero. Necesita Docker |
| `supabase/tests/692_evidencias_por_perfil.sql` | Quién lee cada carpeta de evidencias |
| `bash supabase/tests/693_conteo_sin_diferencia.sh BASE` | Un conteo sin diferencia también concilia lo que se guarda después |
| `supabase/tests/694_produccion_propia_sin_vinculo.sql` | Nadie libera lo propio aunque falte vincularlo; inventario inicial con respaldo de Calidad |

Todas usan copias locales y datos inventados. Nunca se corren contra producción.

No se ensayó con el proyecto real de Supabase: el tiempo que tarda una copia completa de la base y de los archivos se mide en el ensayo previo a publicar.

## 7. Secuencia definitiva de publicación

Un paso no empieza si el anterior no terminó bien. Los pasos 1 a 5 no cambian nada de lo que está en uso. Los controles nuevos se quedan apagados: encenderlos es otra autorización.

| Paso | Qué se hace | Se sigue solo si… | Si falla |
|---|---|---|---|
| 0 · Autorización | Gerencia autoriza por escrito, con el número completo de la versión revisada | La rama sigue en esa versión y sus cuatro comprobaciones están en verde | No se empieza. Un cambio más pide otra autorización |
| 1 · Personas | Cada quien que libera o autoriza tiene ficha de Personal con su usuario, creada por otra persona. Titular y suplente de Calidad confirmados | La lista de «sin ficha» está vacía o Gerencia acepta quién queda sin poder liberar | Se puede seguir, sabiendo que esas personas no podrán liberar lotes de turnos |
| 2 · Hora | Turno recién entregado, sin cargas en curso, sin conteo abierto y sin cierre del día pendiente. Se avisa a Planta, Almacén y Portería | Nadie registra durante los pasos 5 a 8 | Esperar el relevo siguiente |
| 3 · Respaldo de la base | Punto 1.2, y anotar la hora del último respaldo automático de Supabase | La copia se restauró en una base vacía y coinciden filas, saldos y permisos (punto 1.4) | No se migra |
| 4 · Respaldo de archivos | Punto 5: todos los depósitos, con su lista y sus huellas, fuera de Supabase | Coinciden cantidad y huellas | No se migra |
| 5 · Ensayo | Las 23 migraciones sobre la base restaurada en el paso 3, en orden | Terminan todas, existencias y saldos salen iguales y pasa la prueba 900 | No se migra: se corrige y se vuelve al paso 0 |
| 6 · Migrar | Las 23 en producción, de `20280813000100` a `20280829000200`, de una en una | Cada una termina. Al final: historial completo, prueba 900 y existencias iguales a las del paso 3 | Parar en la que falló. Cada una se aplica entera o no se aplica. Ver «Recuperación» |
| 7 · Fusionar y publicar | Enseguida después de migrar: se fusiona la versión autorizada y se publica el sitio | La página muestra la versión nueva | Publicar la versión anterior del sitio: funciona con la base nueva |
| 8 · Comprobar | Entrar con un usuario de cada perfil y abrir Turnos, Lotes, Existencias, Confiabilidad, Controles, Portería, Pedidos y Cobros. Solo mirar, sin registrar pruebas | Abren sin errores y las existencias siguen iguales | Volver el sitio; si es una regla de la base, «Recuperación» |
| 9 · Seguir | Reanudar la operación y vigilar un turno completo: su cierre, una carga y una salida | Sin errores y sin detenciones inesperadas | «Recuperación» |
| 10 · Controles | Encenderlos uno por uno, cada uno con autorización de Gerencia | La comprobación previa de cada control no deja camiones detenidos sin decidir | Apagar ese control |

### Recuperación

| Momento | Camino |
|---|---|
| Falla una migración a mitad de la cadena | Las anteriores quedan puestas y el sitio en uso sigue funcionando con ellas. Revertir solo las aplicadas, de la más nueva a la más vieja (punto 3), o corregir y continuar desde la que falló |
| Falla el sitio, con la base ya migrada | Volver al sitio anterior. No se toca la base |
| Una regla de la base detiene el trabajo, el mismo día | Sitio anterior, respaldo de cómo está ahora y reversiones en orden inverso hasta esa regla |
| Lo mismo, con días de trabajo encima | Corregir con una migración nueva. No revertir |
| Datos dañados | Restaurar el respaldo del paso 3 en una base **aparte** y recuperar solo lo afectado. No restaurar encima de producción: se perdería lo registrado después |
| Falta un archivo | Punto 5: de la copia, a su misma ruta, comprobando su huella |

Decide revertir Gerencia. Quien publica prepara los pasos y avisa el resultado de cada uno.
