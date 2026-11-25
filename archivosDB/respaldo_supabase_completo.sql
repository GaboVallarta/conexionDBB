--
-- PostgreSQL database dump
--

\restrict RKuZzqkUPTBnWQgjvr8bhXWLOegQWR8mNeVErMOMcD4dgpsN7PGyyBsdBVbc50T

-- Dumped from database version 17.11
-- Dumped by pg_dump version 19.0

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: pg_database_owner
--

CREATE SCHEMA public;


ALTER SCHEMA public OWNER TO pg_database_owner;

--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: pg_database_owner
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: actualizar_estado_camion(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.actualizar_estado_camion() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  update public.unidades
  set 
    ultima_parada_id = new.parada_id,
    pasajeros_actuales = new.pasajeros_totales
  where id = new.unidad_id;
  
  return new;
end;
$$;


ALTER FUNCTION public.actualizar_estado_camion() OWNER TO postgres;

--
-- Name: eliminar_usuario_admin(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.eliminar_usuario_admin(target_user_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  if not public.es_admin() then
    raise exception 'Acceso denegado: se requieren permisos de administrador';
  end if;

  delete from auth.users where id = target_user_id;
end;
$$;


ALTER FUNCTION public.eliminar_usuario_admin(target_user_id uuid) OWNER TO postgres;

--
-- Name: es_admin(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.es_admin() RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.perfiles
    where id = auth.uid() and rol = 'admin'
  );
$$;


ALTER FUNCTION public.es_admin() OWNER TO postgres;

--
-- Name: handle_new_user(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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


ALTER FUNCTION public.handle_new_user() OWNER TO postgres;

--
-- Name: rls_auto_enable(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.rls_auto_enable() RETURNS event_trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


ALTER FUNCTION public.rls_auto_enable() OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: comentarios; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.comentarios (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    usuario_id uuid NOT NULL,
    ruta_id uuid,
    contenido text NOT NULL,
    creado_en timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.comentarios OWNER TO postgres;

--
-- Name: paradas; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.paradas (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ruta_id uuid NOT NULL,
    nombre_parada character varying NOT NULL,
    orden integer NOT NULL,
    latitud double precision,
    longitud double precision
);


ALTER TABLE public.paradas OWNER TO postgres;

--
-- Name: TABLE paradas; Type: COMMENT; Schema: public; Owner: postgres
--

COMMENT ON TABLE public.paradas IS 'Tabla con: id, ruta_id, nombre_parada y orden';


--
-- Name: perfiles; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.perfiles (
    id uuid NOT NULL,
    nombre text NOT NULL,
    email text NOT NULL,
    rol text DEFAULT 'usuario'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.perfiles OWNER TO postgres;

--
-- Name: registros_ocupacion; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.registros_ocupacion (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    unidad_id uuid NOT NULL,
    ingresaron integer DEFAULT 0 NOT NULL,
    salieron integer DEFAULT 0 NOT NULL,
    pasajeros_totales integer DEFAULT 0 NOT NULL,
    fecha_hora timestamp with time zone DEFAULT now() NOT NULL,
    parada_id uuid
);


ALTER TABLE public.registros_ocupacion OWNER TO postgres;

--
-- Name: TABLE registros_ocupacion; Type: COMMENT; Schema: public; Owner: postgres
--

COMMENT ON TABLE public.registros_ocupacion IS 'Tabla con: id, unidad_id, ingresaron, salieron, pasajeros_totales y fecha_hora';


--
-- Name: registros_parada; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.registros_parada (
    id_parada uuid NOT NULL,
    personas_esperando integer DEFAULT 0 NOT NULL,
    camion_detectado boolean DEFAULT false NOT NULL,
    actualizado_en timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.registros_parada OWNER TO postgres;

--
-- Name: TABLE registros_parada; Type: COMMENT; Schema: public; Owner: postgres
--

COMMENT ON TABLE public.registros_parada IS 'Tabla con personas esperando en la parada';


--
-- Name: registros_ubicacion; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.registros_ubicacion (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    unidad_id uuid NOT NULL,
    parada_id uuid NOT NULL,
    fecha_hora timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.registros_ubicacion OWNER TO postgres;

--
-- Name: TABLE registros_ubicacion; Type: COMMENT; Schema: public; Owner: postgres
--

COMMENT ON TABLE public.registros_ubicacion IS 'Tabla con: id, unidad_id, parada_id y fecha_hora';


--
-- Name: rutas; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.rutas (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    codigo character varying NOT NULL,
    descripcion text
);


ALTER TABLE public.rutas OWNER TO postgres;

--
-- Name: TABLE rutas; Type: COMMENT; Schema: public; Owner: postgres
--

COMMENT ON TABLE public.rutas IS 'Tabla con: id, código y descripción de la ruta';


--
-- Name: unidades; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.unidades (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ruta_id uuid NOT NULL,
    numero_economico character varying NOT NULL,
    raspi_mac character varying NOT NULL,
    estado_actual character varying NOT NULL,
    ultima_parada_id uuid,
    placa text NOT NULL,
    pasajeros_actuales integer DEFAULT 0 NOT NULL
);


ALTER TABLE public.unidades OWNER TO postgres;

--
-- Name: TABLE unidades; Type: COMMENT; Schema: public; Owner: postgres
--

COMMENT ON TABLE public.unidades IS 'Tabla con: id, ruta_id, numero_economico, raspi_mac y estado_actual';


--
-- Data for Name: comentarios; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.comentarios (id, usuario_id, ruta_id, contenido, creado_en) FROM stdin;
\.


--
-- Data for Name: paradas; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.paradas (id, ruta_id, nombre_parada, orden, latitud, longitud) FROM stdin;
94e70cfe-4f65-4657-b8a9-f10edd5e3036	b1e4b232-ea33-48ad-b876-080a75953729	PrimerParada	1	\N	\N
\.


--
-- Data for Name: perfiles; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.perfiles (id, nombre, email, rol, created_at) FROM stdin;
\.


--
-- Data for Name: registros_ocupacion; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.registros_ocupacion (id, unidad_id, ingresaron, salieron, pasajeros_totales, fecha_hora, parada_id) FROM stdin;
3521f28b-0e4b-4d85-85cc-64901f2db570	2ddeb88a-8609-4b40-b469-f1c9d9400dde	0	0	12	2026-10-21 20:30:22.978205+00	94e70cfe-4f65-4657-b8a9-f10edd5e3036
38196057-0513-4307-9d88-8a8bbe108163	2ddeb88a-8609-4b40-b469-f1c9d9400dde	2	2	12	2026-10-03 00:36:34+00	94e70cfe-4f65-4657-b8a9-f10edd5e3036
0a382fc9-5042-4c95-ab9e-bc9fb97f96b4	5a53112e-6091-4eb6-a848-8b560b8afaca	0	0	26	2026-11-17 15:18:53.572269+00	94e70cfe-4f65-4657-b8a9-f10edd5e3036
\.


--
-- Data for Name: registros_parada; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.registros_parada (id_parada, personas_esperando, camion_detectado, actualizado_en) FROM stdin;
94e70cfe-4f65-4657-b8a9-f10edd5e3036	0	f	2026-11-17 20:47:40.534991+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	1	f	2026-11-17 20:47:49.628314+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	0	f	2026-11-17 20:47:53.5513+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	2	f	2026-11-17 20:47:57.600519+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	1	f	2026-11-17 20:48:03.660407+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	2	f	2026-11-17 20:48:05.68079+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	3	f	2026-11-17 20:48:11.76102+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	4	f	2026-11-17 20:48:19.872577+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	3	f	2026-11-17 20:48:21.846461+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	4	f	2026-11-17 20:48:23.871108+00
94e70cfe-4f65-4657-b8a9-f10edd5e3036	2	f	2026-11-17 20:48:25.904684+00
\.


--
-- Data for Name: registros_ubicacion; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.registros_ubicacion (id, unidad_id, parada_id, fecha_hora) FROM stdin;
\.


--
-- Data for Name: rutas; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.rutas (id, codigo, descripcion) FROM stdin;
b1e4b232-ea33-48ad-b876-080a75953729	C110-B	Ruta B
42444e2e-2c36-44ed-8d03-05ebed687f7f	C72	Ruta 2
\.


--
-- Data for Name: unidades; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.unidades (id, ruta_id, numero_economico, raspi_mac, estado_actual, ultima_parada_id, placa, pasajeros_actuales) FROM stdin;
2ddeb88a-8609-4b40-b469-f1c9d9400dde	b1e4b232-ea33-48ad-b876-080a75953729	068	berry	vacio	94e70cfe-4f65-4657-b8a9-f10edd5e3036	PRUEBA-123	0
5a53112e-6091-4eb6-a848-8b560b8afaca	42444e2e-2c36-44ed-8d03-05ebed687f7f	687	rasp2	vacio	94e70cfe-4f65-4657-b8a9-f10edd5e3036	PRUEBA-12345	26
\.


--
-- Name: comentarios comentarios_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.comentarios
    ADD CONSTRAINT comentarios_pkey PRIMARY KEY (id);


--
-- Name: paradas paradas_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.paradas
    ADD CONSTRAINT paradas_pkey PRIMARY KEY (id);


--
-- Name: perfiles profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.perfiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);


--
-- Name: registros_ocupacion registros_ocupacion_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_ocupacion
    ADD CONSTRAINT registros_ocupacion_pkey PRIMARY KEY (id);


--
-- Name: registros_ubicacion registros_ubicacion_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_ubicacion
    ADD CONSTRAINT registros_ubicacion_pkey PRIMARY KEY (id);


--
-- Name: rutas rutas_codigo_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rutas
    ADD CONSTRAINT rutas_codigo_key UNIQUE (codigo);


--
-- Name: rutas rutas_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rutas
    ADD CONSTRAINT rutas_pkey PRIMARY KEY (id);


--
-- Name: unidades unidades_numero_economico_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.unidades
    ADD CONSTRAINT unidades_numero_economico_key UNIQUE (numero_economico);


--
-- Name: unidades unidades_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.unidades
    ADD CONSTRAINT unidades_pkey PRIMARY KEY (id);


--
-- Name: unidades unidades_placa_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.unidades
    ADD CONSTRAINT unidades_placa_key UNIQUE (placa);


--
-- Name: unidades unidades_raspi_mac_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.unidades
    ADD CONSTRAINT unidades_raspi_mac_key UNIQUE (raspi_mac);


--
-- Name: registros_ocupacion trigger_actualizar_camion; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trigger_actualizar_camion AFTER INSERT ON public.registros_ocupacion FOR EACH ROW EXECUTE FUNCTION public.actualizar_estado_camion();


--
-- Name: comentarios comentarios_ruta_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.comentarios
    ADD CONSTRAINT comentarios_ruta_id_fkey FOREIGN KEY (ruta_id) REFERENCES public.rutas(id) ON DELETE SET NULL;


--
-- Name: comentarios comentarios_usuario_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.comentarios
    ADD CONSTRAINT comentarios_usuario_id_fkey FOREIGN KEY (usuario_id) REFERENCES public.perfiles(id) ON DELETE CASCADE;


--
-- Name: paradas paradas_ruta_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.paradas
    ADD CONSTRAINT paradas_ruta_id_fkey FOREIGN KEY (ruta_id) REFERENCES public.rutas(id) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: perfiles profiles_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.perfiles
    ADD CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: registros_ocupacion registros_ocupacion_parada_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_ocupacion
    ADD CONSTRAINT registros_ocupacion_parada_id_fkey FOREIGN KEY (parada_id) REFERENCES public.paradas(id) ON UPDATE CASCADE ON DELETE SET NULL;


--
-- Name: registros_ocupacion registros_ocupacion_unidad_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_ocupacion
    ADD CONSTRAINT registros_ocupacion_unidad_id_fkey FOREIGN KEY (unidad_id) REFERENCES public.unidades(id) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: registros_parada registros_parada_id_parada_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_parada
    ADD CONSTRAINT registros_parada_id_parada_fkey FOREIGN KEY (id_parada) REFERENCES public.paradas(id) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: registros_ubicacion registros_ubicacion_parada_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_ubicacion
    ADD CONSTRAINT registros_ubicacion_parada_id_fkey FOREIGN KEY (parada_id) REFERENCES public.paradas(id) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: registros_ubicacion registros_ubicacion_unidad_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_ubicacion
    ADD CONSTRAINT registros_ubicacion_unidad_id_fkey FOREIGN KEY (unidad_id) REFERENCES public.unidades(id) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: unidades unidades_ruta_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.unidades
    ADD CONSTRAINT unidades_ruta_id_fkey FOREIGN KEY (ruta_id) REFERENCES public.rutas(id) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: unidades unidades_ultima_parada_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.unidades
    ADD CONSTRAINT unidades_ultima_parada_id_fkey FOREIGN KEY (ultima_parada_id) REFERENCES public.paradas(id) ON UPDATE CASCADE ON DELETE SET NULL;


--
-- Name: paradas Admins gestionan paradas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins gestionan paradas" ON public.paradas USING (public.es_admin()) WITH CHECK (public.es_admin());


--
-- Name: rutas Admins gestionan rutas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins gestionan rutas" ON public.rutas USING (public.es_admin()) WITH CHECK (public.es_admin());


--
-- Name: unidades Admins gestionan unidades; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins gestionan unidades" ON public.unidades USING (public.es_admin()) WITH CHECK (public.es_admin());


--
-- Name: comentarios Admins o autores eliminan comentarios; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins o autores eliminan comentarios" ON public.comentarios FOR DELETE USING ((public.es_admin() OR (auth.uid() = usuario_id)));


--
-- Name: registros_parada Enable insert for authenticated users only; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Enable insert for authenticated users only" ON public.registros_parada FOR INSERT TO authenticated WITH CHECK (true);


--
-- Name: registros_parada Enable read access for all users; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Enable read access for all users" ON public.registros_parada FOR SELECT USING (true);


--
-- Name: registros_parada Hardware actualiza estado de parada; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Hardware actualiza estado de parada" ON public.registros_parada FOR UPDATE TO authenticated USING (true) WITH CHECK (true);


--
-- Name: registros_ocupacion Insercion para usuarios verificados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Insercion para usuarios verificados" ON public.registros_ocupacion FOR INSERT TO authenticated WITH CHECK (true);


--
-- Name: registros_ubicacion Insercion para usuarios verificados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Insercion para usuarios verificados" ON public.registros_ubicacion FOR INSERT TO authenticated WITH CHECK (true);


--
-- Name: comentarios Lectura publica de comentarios; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Lectura publica de comentarios" ON public.comentarios FOR SELECT USING (true);


--
-- Name: paradas Lectura publica de paradas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Lectura publica de paradas" ON public.paradas FOR SELECT USING (true);


--
-- Name: registros_ocupacion Lectura publica de paradas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Lectura publica de paradas" ON public.registros_ocupacion FOR SELECT USING (true);


--
-- Name: registros_ubicacion Lectura publica de paradas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Lectura publica de paradas" ON public.registros_ubicacion FOR SELECT USING (true);


--
-- Name: unidades Lectura publica de paradas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Lectura publica de paradas" ON public.unidades FOR SELECT USING (true);


--
-- Name: rutas Lectura publica de rutas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Lectura publica de rutas" ON public.rutas FOR SELECT USING (true);


--
-- Name: perfiles Usuarios actualizan su perfil sin cambiar rol; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Usuarios actualizan su perfil sin cambiar rol" ON public.perfiles FOR UPDATE USING ((auth.uid() = id)) WITH CHECK (((auth.uid() = id) AND ((rol = 'usuario'::text) OR public.es_admin())));


--
-- Name: comentarios Usuarios crean sus propios comentarios; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Usuarios crean sus propios comentarios" ON public.comentarios FOR INSERT WITH CHECK ((auth.uid() = usuario_id));


--
-- Name: perfiles Usuarios ven su perfil y admins ven todos; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Usuarios ven su perfil y admins ven todos" ON public.perfiles FOR SELECT USING (((auth.uid() = id) OR public.es_admin()));


--
-- Name: comentarios; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.comentarios ENABLE ROW LEVEL SECURITY;

--
-- Name: paradas; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.paradas ENABLE ROW LEVEL SECURITY;

--
-- Name: perfiles; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.perfiles ENABLE ROW LEVEL SECURITY;

--
-- Name: registros_ocupacion; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.registros_ocupacion ENABLE ROW LEVEL SECURITY;

--
-- Name: registros_parada; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.registros_parada ENABLE ROW LEVEL SECURITY;

--
-- Name: registros_ubicacion; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.registros_ubicacion ENABLE ROW LEVEL SECURITY;

--
-- Name: rutas; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.rutas ENABLE ROW LEVEL SECURITY;

--
-- Name: unidades; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.unidades ENABLE ROW LEVEL SECURITY;

--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: pg_database_owner
--

GRANT USAGE ON SCHEMA public TO postgres;
GRANT USAGE ON SCHEMA public TO anon;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA public TO service_role;


--
-- Name: TABLE comentarios; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.comentarios TO anon;
GRANT ALL ON TABLE public.comentarios TO authenticated;
GRANT ALL ON TABLE public.comentarios TO service_role;


--
-- Name: TABLE paradas; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.paradas TO anon;
GRANT ALL ON TABLE public.paradas TO authenticated;
GRANT ALL ON TABLE public.paradas TO service_role;


--
-- Name: TABLE perfiles; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.perfiles TO anon;
GRANT ALL ON TABLE public.perfiles TO authenticated;
GRANT ALL ON TABLE public.perfiles TO service_role;


--
-- Name: TABLE registros_ocupacion; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.registros_ocupacion TO anon;
GRANT ALL ON TABLE public.registros_ocupacion TO authenticated;
GRANT ALL ON TABLE public.registros_ocupacion TO service_role;


--
-- Name: TABLE registros_parada; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.registros_parada TO anon;
GRANT ALL ON TABLE public.registros_parada TO authenticated;
GRANT ALL ON TABLE public.registros_parada TO service_role;


--
-- Name: TABLE registros_ubicacion; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.registros_ubicacion TO anon;
GRANT ALL ON TABLE public.registros_ubicacion TO authenticated;
GRANT ALL ON TABLE public.registros_ubicacion TO service_role;


--
-- Name: TABLE rutas; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.rutas TO anon;
GRANT ALL ON TABLE public.rutas TO authenticated;
GRANT ALL ON TABLE public.rutas TO service_role;


--
-- Name: TABLE unidades; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.unidades TO anon;
GRANT ALL ON TABLE public.unidades TO authenticated;
GRANT ALL ON TABLE public.unidades TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--

ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON SEQUENCES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO postgres;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--

ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON FUNCTIONS TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON FUNCTIONS TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON FUNCTIONS TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--

ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON TABLES TO service_role;


--
-- PostgreSQL database dump complete
--

\unrestrict RKuZzqkUPTBnWQgjvr8bhXWLOegQWR8mNeVErMOMcD4dgpsN7PGyyBsdBVbc50T

