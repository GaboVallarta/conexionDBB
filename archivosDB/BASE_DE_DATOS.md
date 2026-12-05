# Base de Datos — Monitoreo de Transporte Público IoT

## 1. Visión General en 30 Segundos

Plataforma en **Supabase (PostgreSQL)** que recibe la telemetría que envía la Raspberry Pi de cada parada (integra cámara con IA, sensores y ESP8266), y la expone a la app móvil/web (Ionic + Angular) y a un bot de Telegram (Python).

- **Esquema:** `public`, con 8 tablas.
- **Tres bloques funcionales:**
  1. **Catálogo y Flota:** rutas, paradas y unidades.
  2. **Telemetría IoT:** historial y estado vivo de ocupación y ubicación.
  3. **Usuarios y Comunidad:** perfiles y comentarios.
- **Estado del proyecto:** prototipo probado con una maqueta que simula el paso del camión, con 4 paradas y 2 unidades de prueba.
- **Consumo de datos:** vía Data API (REST) de Supabase.

## 2. Mapa Visual de Relaciones

```mermaid
erDiagram
    AUTH_USERS ||--|| perfiles : "crea perfil"
    perfiles ||--o{ comentarios : escribe
    rutas |o--o{ comentarios : "sobre (opcional)"
    rutas ||--o{ paradas : contiene
    rutas ||--o{ unidades : opera
    paradas |o--o{ unidades : "última parada"
    unidades ||--o{ registros_ocupacion : reporta
    paradas ||--o{ registros_ocupacion : "ocurre en"
    unidades ||--o{ registros_ubicacion : reporta
    paradas ||--o{ registros_ubicacion : "ocurre en"
    paradas ||--o| registros_parada : "estado vivo"
```

## 3. Catálogo de Tablas

### Catálogo y Flota

| Tabla | Propósito | Llaves | Columnas principales |
|---|---|---|---|
| `rutas` | Define cada ruta de transporte | PK `id` | `codigo`, `descripcion` |
| `paradas` | Paradas ordenadas de una ruta | PK `id`; FK `ruta_id` → `rutas` | `nombre_parada`, `orden`, `latitud`, `longitud` |
| `unidades` | Inventario de autobuses (identificados por `placa`) y caché de su estado vivo | PK `id`; FK `ruta_id` → `rutas`, `ultima_parada_id` → `paradas` | `placa` (única; aún sin uso en la maqueta), `numero_economico`, `pasajeros_actuales` |

### Telemetría IoT

| Tabla | Propósito | Llaves | Columnas principales |
|---|---|---|---|
| `registros_ocupacion` | Historial de conteos de pasajeros por parada | PK `id`; FK `unidad_id` → `unidades`, `parada_id` → `paradas` | `ingresaron`, `salieron`, `pasajeros_totales` (calculado por trigger), `fecha_hora` |
| `registros_ubicacion` | Historial de paso de cada unidad por parada (sin GPS; posición inferida por parada) | PK `id`; FK `unidad_id`, `parada_id` | `fecha_hora` |
| `registros_parada` | Estado vivo de cada parada (1:1) | PK y FK `id_parada` → `paradas` | `personas_esperando` (0 por defecto), `camion_detectado` (`false` por defecto), `actualizado_en` |

### Usuarios y Comunidad

| Tabla | Propósito | Llaves | Columnas principales |
|---|---|---|---|
| `perfiles` | Datos del usuario, espejo de `auth.users` | PK y FK `id` → `auth.users` | `nombre`, `email`, `rol` (`usuario` por defecto), `baneado` (`false` por defecto), `created_at` |
| `comentarios` | Retroalimentación de pasajeros; `ruta_id` nulo = comentario general | PK `id`; FK `usuario_id` → `perfiles`, `ruta_id` → `rutas` | `contenido`, `creado_en` |

**Borrados:** al eliminar un usuario se borran en cascada su perfil y sus comentarios. Al eliminar una ruta se borran sus paradas, unidades y el historial de registros de ambas; sus comentarios se conservan como generales (`SET NULL`).

## 4. Automatización y Flujo de Datos

- **Captura:** cada ESP8266 (parada y autobús) envía sus datos por separado a la Raspberry Pi de la parada (terminal 2); el del autobús, con el RFID, reporta quienes suben. La Jetson Nano analiza la cámara y entrega a la Raspberry (terminal 3) las personas que bajan y la placa. La Jetson nunca escribe en Supabase.
- **Envío:** la Raspberry, desde su terminal 1 y con una cuenta de hardware dedicada, envía solo `ingresaron` y `salieron` con `INSERT` en `registros_ocupacion` y `registros_ubicacion`, y actualiza `registros_parada`.
- **Cálculo automático:** `trigger_calcular_totales` (`BEFORE INSERT` en `registros_ocupacion`) calcula `pasajeros_totales` = total anterior + `ingresaron` − `salieron` (mínimo 0). Luego `trigger_actualizar_camion` (`AFTER INSERT`) ejecuta `actualizar_estado_camion()`, que copia `ultima_parada_id` y `pasajeros_actuales` (= `pasajeros_totales`) a `unidades`. La app y el bot de Telegram leen `unidades` y `registros_parada` por REST; con `pasajeros_actuales` muestran la disponibilidad (vacío, baja, media o alta) con los mismos rangos.
- **Registro de usuario:** al crearse una cuenta en `auth.users`, `on_auth_user_created` ejecuta `handle_new_user()` y crea su fila en `perfiles` con rol `usuario`.

## 5. Matriz de Seguridad y Permisos (RLS y RPC)

| Recurso | Visitante (`anon`) | Pasajero registrado | Administrador | Hardware IoT |
|---|---|---|---|---|
| `rutas`, `paradas`, `unidades` | Leer | Leer | Leer + CRUD completo | Leer |
| `registros_ocupacion`, `registros_ubicacion` | Leer | Leer | Leer | Leer + `INSERT` |
| `registros_parada` | Leer | Leer | Leer | Leer + `INSERT`/`UPDATE` |
| `comentarios` | Leer | Leer, crear (salvo baneado) y borrar los propios | Leer, crear los propios, borrar cualquiera | Leer |
| `perfiles` | ❌ | Ver y editar solo el propio (no su `rol` ni `baneado`) | Ver todos | ❌ |
| RPC `obtener_nombres_perfiles` | ✅ | ✅ | ✅ | ✅ |
| RPC `es_admin()` | `false` | `false` | `true` | `false` |
| RPC `eliminar_usuario_admin` | ❌ Denegado | ❌ Denegado | ✅ | ❌ Denegado |
| RPC `cambiar_estado_baneo_usuario` | ❌ Denegado | ❌ Denegado | ✅ (no a sí mismo) | ❌ Denegado |

**Notas clave**

- **Hardware IoT:** técnicamente, las políticas de escritura en telemetría son `TO authenticated` y no filtran por `rol`, así que cualquier sesión autenticada podría escribir. Operativamente solo lo hace la cuenta de servicio de la Raspberry Pi (credenciales en su `.env`).
- **Comentarios inmutables:** no existe política `UPDATE`.
- **Baneo:** el admin marca `perfiles.baneado` con `cambiar_estado_baneo_usuario`. Un trigger impide que otros usuarios lo modifiquen y una política restrictiva en `comentarios` les impide publicar. Los baneados pueden iniciar sesión y sus comentarios previos siguen visibles.
- **Funciones `SECURITY DEFINER`:** `calcular_pasajeros_totales()` y `actualizar_estado_camion()` acceden a `unidades` aunque el hardware no tenga permiso de escritura ahí; `es_admin()` y `esta_baneado()` evitan recursión en las políticas RLS; `eliminar_usuario_admin` y `cambiar_estado_baneo_usuario` validan `es_admin()` (la primera borra la cuenta completa sin exponer `service_role` en el frontend); `obtener_nombres_perfiles` expone solo `id` y `nombre`, nunca correos ni roles.
- **Clientes:** la app usa `anon` y pasa a `authenticated` al iniciar sesión; `bot.py` usa solo `anon`.
