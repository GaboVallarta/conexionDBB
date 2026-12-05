-- ============================================================================
-- Respaldo de Automatización SQL - Sistema IoT de Transporte Público
-- Motor: PostgreSQL (Supabase)
-- ============================================================================
-- Contiene las funciones, triggers y la política de baneo desplegados en
-- Supabase. Es idempotente (create or replace / drop ... if exists): puede
-- ejecutarse completo sin duplicar nada.
--
-- Las tablas, llaves foráneas y el resto de políticas RLS están en
-- respaldo_supabase_completo.sql. Si cambias una función o trigger en Supabase,
-- actualiza también este archivo.
--
-- Orden: columna -> funciones auxiliares -> registro de usuarios -> telemetría
--        -> baneo -> RPC de administración.
-- ============================================================================


-- ============================================================================
-- 1. COLUMNA DE BANEO (perfiles)
-- ============================================================================
alter table public.perfiles
  add column if not exists baneado boolean not null default false;


-- ============================================================================
-- 2. FUNCIONES AUXILIARES (usadas por las políticas RLS)
--    SECURITY DEFINER: leen 'perfiles' sin pasar por RLS (evita recursión).
-- ============================================================================
create or replace function public.es_admin()
returns boolean
language sql
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.perfiles
    where id = auth.uid() and rol = 'admin'
  );
$$;

create or replace function public.esta_baneado()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select baneado from public.perfiles where id = auth.uid()),
    false
  );
$$;


-- ============================================================================
-- 3. REGISTRO DE USUARIOS
--    Al crearse una cuenta en auth.users se crea su fila en public.perfiles.
--    El rol ('usuario') y baneado (false) salen de los valores por defecto.
--    Nota: el trigger vive en el esquema auth, que no aparece en el volcado
--    del esquema public.
-- ============================================================================
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.perfiles (id, email, nombre)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'nombre', '')
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row
execute function public.handle_new_user();


-- ============================================================================
-- 4. TELEMETRÍA: cálculo del total y actualización de la unidad
--    Por cada INSERT en registros_ocupacion:
--      1) BEFORE INSERT -> calcular_pasajeros_totales()
--      2) AFTER  INSERT -> actualizar_estado_camion()
--    La Raspberry envía un registro por petición con ingresaron y salieron.
--    (Los triggers AFTER corren al final de cada sentencia: no insertar varios
--     registros de la misma unidad en una sola sentencia.)
-- ============================================================================

-- 4.1 Calcula pasajeros_totales = total anterior + ingresaron - salieron (mínimo 0).
--     Ignora cualquier valor enviado en pasajeros_totales.
--     El total anterior es unidades.pasajeros_actuales.
create or replace function public.calcular_pasajeros_totales()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_previos int;
begin
  -- Bloquea la fila de la unidad para evitar cruces entre registros simultáneos
  select coalesce(pasajeros_actuales, 0)
    into v_previos
    from public.unidades
   where id = new.unidad_id
     for update;

  new.pasajeros_totales := greatest(
    coalesce(v_previos, 0) + coalesce(new.ingresaron, 0) - coalesce(new.salieron, 0),
    0
  );

  return new;
end;
$$;

drop trigger if exists trigger_calcular_totales on public.registros_ocupacion;
create trigger trigger_calcular_totales
before insert on public.registros_ocupacion
for each row
execute function public.calcular_pasajeros_totales();

-- 4.2 Copia el total calculado y la parada a la unidad (caché de estado vivo).
create or replace function public.actualizar_estado_camion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.unidades
  set
    ultima_parada_id = new.parada_id,
    pasajeros_actuales = new.pasajeros_totales
  where id = new.unidad_id;

  return new;
end;
$$;

drop trigger if exists trigger_actualizar_camion on public.registros_ocupacion;
create trigger trigger_actualizar_camion
after insert on public.registros_ocupacion
for each row
execute function public.actualizar_estado_camion();


-- ============================================================================
-- 5. BANEO DE USUARIOS (impide comentar)
-- ============================================================================

-- 5.1 Solo un administrador puede cambiar 'baneado'. Si no hay sesión de
--     usuario (auth.uid() es NULL, p. ej. el dashboard de Supabase), se permite.
create or replace function public.proteger_campo_baneado()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.baneado is distinct from old.baneado
     and auth.uid() is not null
     and not public.es_admin() then
    raise exception 'No autorizado: solo un administrador puede cambiar el estado de baneo';
  end if;

  return new;
end;
$$;

drop trigger if exists trigger_proteger_baneado on public.perfiles;
create trigger trigger_proteger_baneado
before update on public.perfiles
for each row
execute function public.proteger_campo_baneado();

-- 5.2 RPC para banear / desbanear (solo admin, no sobre sí mismo)
create or replace function public.cambiar_estado_baneo_usuario(
  target_user_id uuid,
  nuevo_estado boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.es_admin() then
    raise exception 'No autorizado: solo un administrador puede banear o desbanear usuarios';
  end if;

  if target_user_id = auth.uid() then
    raise exception 'Un administrador no puede cambiar su propio estado de baneo';
  end if;

  update public.perfiles
     set baneado = nuevo_estado
   where id = target_user_id;

  if not found then
    raise exception 'Usuario no encontrado';
  end if;
end;
$$;

revoke execute on function public.cambiar_estado_baneo_usuario(uuid, boolean) from public, anon;
grant  execute on function public.cambiar_estado_baneo_usuario(uuid, boolean) to authenticated;

-- 5.3 Un baneado no puede comentar. Política RESTRICTIVE: se combina (AND) con
--     la política existente "Usuarios crean sus propios comentarios".
drop policy if exists "Baneados no pueden comentar" on public.comentarios;
create policy "Baneados no pueden comentar"
on public.comentarios
as restrictive
for insert
to authenticated
with check (not public.esta_baneado());


-- ============================================================================
-- 6. RPC DE ADMINISTRACIÓN
-- ============================================================================

-- Elimina una cuenta completa (auth.users). Borra en cascada su perfil y sus
-- comentarios. Evita exponer la llave service_role en el frontend.
create or replace function public.eliminar_usuario_admin(target_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.es_admin() then
    raise exception 'Acceso denegado: se requieren permisos de administrador';
  end if;

  delete from auth.users where id = target_user_id;
end;
$$;

-- obtener_nombres_perfiles(p_ids uuid[]) -> TABLE(id uuid, nombre text)
--   SECURITY DEFINER; ejecutable por anon y authenticated. Devuelve solo id y
--   nombre (nunca correo ni rol) de los autores de comentarios.
--   Su definición no estaba en el volcado anterior. Para completarla, ejecuta:
--     select pg_get_functiondef('public.obtener_nombres_perfiles'::regproc);
--   y pega aquí el resultado.
