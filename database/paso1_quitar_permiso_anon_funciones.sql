-- Paso 1: las funciones de la base dejan de poder ejecutarse sin iniciar sesión.
-- El permiso viene por dos vías (PUBLIC y anon): se quitan las dos.
BEGIN;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO authenticated, service_role;

-- Para que las funciones que se creen de ahora en más tampoco queden abiertas
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon;

COMMIT;

-- Verificación: debe devolver 0 filas
SELECT p.proname
FROM pg_proc p
WHERE p.pronamespace = 'public'::regnamespace
  AND has_function_privilege('anon', p.oid, 'EXECUTE');
