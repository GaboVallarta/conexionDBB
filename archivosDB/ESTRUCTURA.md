# archivosDB — Backend

Este directorio contiene los scripts de comunicación entre el hardware IoT (la **Raspberry Pi**, que integra los datos de los ESP8266 y de la cámara con IA de la Jetson Nano) y la base de datos en **Supabase (PostgreSQL)**, así como la documentación de la arquitectura relacional y la automatización SQL del sistema de monitoreo de transporte público.

> La documentación completa de la base de datos (diagrama, catálogo de tablas, flujo de datos y matriz de permisos) está en `docs/BASE_DE_DATOS.md`.

## Contenido de la Carpeta

* `raspDB.py` : Script en Python ejecutado en la Raspberry Pi para autenticar la unidad mediante Supabase Auth e insertar paquetes JSON.
* `bot.py`: Bot asíncrono de Telegram que consulta `unidades` con la llave pública `anon` y muestra la disponibilidad (vacío, baja, media o alta).
* `schema_y_triggers.sql`: Respaldo de las funciones, triggers y la política de baneo desplegados en Supabase. Se puede ejecutar completo sin duplicar nada.
* `respaldo_supabase_completo.sql`: Volcado del esquema `public` (tablas, llaves foráneas y políticas RLS). Ver *Mantenimiento del respaldo*.
* `.gitignore`: Reglas de exclusión para impedir que credenciales sensibles (`.env`) y entornos virtuales (`venv/`) se suban al repositorio remoto.
* `.env` *(archivo local, no versionado)*: Almacena `SUPABASE_URL`, `SUPABASE_KEY` y las credenciales de la cuenta de hardware.

---

## Arquitectura de la Base de Datos (Supabase con PostgreSQL)

El esquema `public` tiene **8 tablas** conectadas mediante llaves foráneas (`uuid`), agrupadas en tres bloques: catálogo y flota, telemetría IoT, y usuarios y comunidad. Opera bajo políticas de **Row Level Security (RLS)**: lectura pública para la app (Ionic con Angular) y el bot, y escritura de telemetría solo para sesiones autenticadas (la cuenta de hardware).

| Tabla | Rol en el Sistema | Columnas y Restricciones Clave |
| :--- | :--- | :--- |
| **`rutas`** | Catálogo de líneas de transporte. | `id` (PK), `codigo` (`UNIQUE`), `descripcion`. |
| **`paradas`** | Paradas ordenadas de cada ruta, con coordenadas para el mapa de la app. | `id` (PK), `ruta_id` (FK $\rightarrow$ `rutas.id`, `CASCADE`), `nombre_parada`, `orden`, `latitud`, `longitud`. |
| **`unidades`** | Inventario de camiones y **caché de estado en tiempo real** consumida por el frontend y el bot. | `id` (PK), `ruta_id` (FK, `CASCADE`), `numero_economico` (`UNIQUE`), `placa` (`UNIQUE`, `NOT NULL`), `ultima_parada_id` (FK $\rightarrow$ `paradas.id`, `ON DELETE SET NULL`), `pasajeros_actuales` (default `0`). |
| **`registros_ocupacion`** | Historial de conteos de pasajeros por parada. | `id` (PK), `unidad_id` (FK, `CASCADE`), `parada_id` (FK, `SET NULL`), `ingresaron`, `salieron`, `pasajeros_totales` (lo calcula un trigger), `fecha_hora` (`timestamptz`). |
| **`registros_ubicacion`** | Historial de paso de cada unidad por parada (sin GPS: la posición se infiere por la parada). | `id` (PK), `unidad_id` (FK, `CASCADE`), `parada_id` (FK, `CASCADE`), `fecha_hora`. |
| **`registros_parada`** | Estado vivo de cada parada. | `id_parada` (FK $\rightarrow$ `paradas.id`, `CASCADE`), `personas_esperando` (default `0`), `camion_detectado` (default `false`), `actualizado_en`. |
| **`perfiles`** | Datos del usuario, espejo de `auth.users`. | `id` (PK y FK $\rightarrow$ `auth.users.id`, `CASCADE`), `nombre`, `email`, `rol` (default `usuario`), `baneado` (default `false`), `created_at`. |
| **`comentarios`** | Retroalimentación de los pasajeros; son inmutables (no existe política `UPDATE`). | `id` (PK), `usuario_id` (FK $\rightarrow$ `perfiles.id`, `CASCADE`), `ruta_id` (FK $\rightarrow$ `rutas.id`, `SET NULL`; nulo = comentario general), `contenido`, `creado_en`. |

**Borrados:** al eliminar una ruta se borran en cascada sus paradas, sus unidades y el historial de registros asociado; sus comentarios se conservan como generales. Al eliminar un usuario se borran su perfil y sus comentarios.

---

## Automatización en Base de Datos (Triggers y Funciones SQL)

Para evitar que la Raspberry Pi realice cálculos o múltiples peticiones HTTP por parada, y que la aplicación móvil procese todo el historial de telemetría, la sincronización del estado vivo ocurre automáticamente dentro de PostgreSQL. La Raspberry solo envía `ingresaron` y `salieron`.

| Trigger | Tabla y momento | Función | Qué hace |
| :--- | :--- | :--- | :--- |
| `trigger_calcular_totales` | `registros_ocupacion`, `BEFORE INSERT` | `calcular_pasajeros_totales()` | Calcula `pasajeros_totales` = total anterior de la unidad + `ingresaron` − `salieron` (mínimo 0). Ignora cualquier valor enviado en esa columna. |
| `trigger_actualizar_camion` | `registros_ocupacion`, `AFTER INSERT` | `actualizar_estado_camion()` | Copia `parada_id` y `pasajeros_totales` a `ultima_parada_id` y `pasajeros_actuales` en `unidades`. |
| `trigger_proteger_baneado` | `perfiles`, `BEFORE UPDATE` | `proteger_campo_baneado()` | Impide que un usuario que no sea administrador cambie `baneado`. |
| `on_auth_user_created` | `auth.users`, `AFTER INSERT` | `handle_new_user()` | Crea la fila del usuario en `perfiles` con rol `usuario`. |

> **Importante:** insertar **un registro por petición** en `registros_ocupacion`. Los triggers `AFTER` se ejecutan al final de cada sentencia, así que un `INSERT` con varias filas de la misma unidad calcularía los totales sobre el valor anterior.

**Funciones auxiliares y RPC** (todas `SECURITY DEFINER`):

* `es_admin()`: indica si el usuario autenticado tiene `rol = 'admin'`; la usan las políticas RLS.
* `esta_baneado()`: indica si el usuario autenticado está baneado; la usa la política que impide comentar.
* `eliminar_usuario_admin(target_user_id)`: elimina una cuenta completa (solo administradores), sin exponer `service_role` en el frontend.
* `cambiar_estado_baneo_usuario(target_user_id, nuevo_estado)`: banea o desbanea a un usuario (solo administradores).
* `obtener_nombres_perfiles(p_ids)`: devuelve únicamente `id` y `nombre` de los autores de comentarios, sin correos ni roles.

---

## Seguridad (RLS)

* **Lectura pública (`SELECT`):** rutas, paradas, unidades, registros y comentarios, para visitantes (`anon`) y el bot.
* **Escritura IoT:** `INSERT` en `registros_ocupacion` y `registros_ubicacion`, e `INSERT`/`UPDATE` en `registros_parada`, para sesiones `authenticated`. La Raspberry inicia sesión con una **cuenta de hardware dedicada**; nunca usa la llave `anon` como sesión ni `service_role`.
* **Usuarios:** cada uno ve y edita solo su perfil (sin cambiar su `rol` ni su `baneado`); puede comentar (si no está baneado) y borrar sus propios comentarios.
* **Administrador:** control total sobre `rutas`, `paradas` y `unidades`, ve todos los perfiles, borra cualquier comentario y gestiona cuentas con las funciones RPC.

---

## Configuración e Instalación en Raspberry Pi

1. **Crear el entorno virtual e instalar dependencias:**
   ```bash
   python3 -m venv venv
   source venv/bin/activate
   pip install supabase python-dotenv
   ```

2. **Configurar variables de entorno locales:**
   Crear un archivo `.env` dentro de esta carpeta con las llaves del proyecto en Supabase:
   ```env
   SUPABASE_URL=""
   SUPABASE_KEY=""   # llave pública anon; NUNCA la llave service_role
   ```
   Agregar también las credenciales (correo y contraseña) de la cuenta de hardware, con los nombres de variable que use `raspDB.py`.

3. **Ejecutar validación de conexión:**
   ```bash
   python raspDB.py
   ```

---

## Mantenimiento del respaldo

* **`schema_y_triggers.sql`:** actualizarlo cada vez que se cambie una función, trigger o política de baneo en Supabase.
* **`respaldo_supabase_completo.sql`:** regenerarlo tras cambios de esquema, **solo con la estructura** (sin datos), para no subir correos ni otros datos de usuarios al repositorio:
  ```bash
  pg_dump "<cadena de conexión de Supabase>" --schema=public --schema-only -f respaldo_supabase_completo.sql
  ```
  La cadena de conexión está en el panel de Supabase, en *Connect*. No la guardes en el repositorio.
