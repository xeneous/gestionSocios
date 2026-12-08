-- ============================================================================
-- Paso 5: ninguna operación puede dejar descuadrada una cuenta corriente
-- Regla, por socio o profesional: lo cancelado en los débitos es igual a lo
-- cancelado en los créditos  ->  SUM(signo * cancelado) = 0
-- (equivale a que "completo" y "solo pendiente" den el mismo saldo).
--
-- Se verifica al final de cada transacción (DEFERRED), así las funciones
-- pueden pasar por estados intermedios. Rige para la app, las funciones y el
-- SQL Editor.
--
-- PARA DESACTIVARLO:
--   DROP TRIGGER control_cuenta_cierra ON public.cuentas_corrientes;
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.verificar_cuenta_cierra(p_socio INTEGER, p_profesional INTEGER)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_dif NUMERIC;
BEGIN
  SELECT COALESCE(SUM(t.signo * COALESCE(c.cancelado, 0)), 0) INTO v_dif
  FROM public.cuentas_corrientes c
  JOIN public.tipos_comprobante_socios t ON t.comprobante = c.tipo_comprobante
  WHERE (p_socio IS NOT NULL AND c.socio_id = p_socio)
     OR (p_profesional IS NOT NULL AND c.profesional_id = p_profesional);

  IF ABS(v_dif) > 0.01 THEN
    RAISE EXCEPTION 'Operación rechazada: la cuenta corriente del % % quedaría descuadrada en $%',
      CASE WHEN p_socio IS NOT NULL THEN 'socio' ELSE 'profesional' END,
      COALESCE(p_socio, p_profesional), ABS(v_dif);
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.control_cuenta_cierra()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Se omiten los cambios que no pueden alterar la regla (ej.: generar cuotas)
  IF TG_OP = 'INSERT' AND COALESCE(NEW.cancelado, 0) = 0 THEN RETURN NULL; END IF;
  IF TG_OP = 'DELETE' AND COALESCE(OLD.cancelado, 0) = 0 THEN RETURN NULL; END IF;
  IF TG_OP = 'UPDATE'
     AND (NEW.cancelado, NEW.tipo_comprobante, NEW.socio_id, NEW.profesional_id)
         IS NOT DISTINCT FROM
         (OLD.cancelado, OLD.tipo_comprobante, OLD.socio_id, OLD.profesional_id) THEN
    RETURN NULL;
  END IF;

  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM public.verificar_cuenta_cierra(OLD.socio_id, OLD.profesional_id);
  END IF;
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM public.verificar_cuenta_cierra(NEW.socio_id, NEW.profesional_id);
  END IF;
  RETURN NULL;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.verificar_cuenta_cierra(INTEGER, INTEGER) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.control_cuenta_cierra() FROM PUBLIC, anon;

-- No se activa si ya hay cuentas descuadradas (quedarían bloqueadas)
DO $$
DECLARE v_mal TEXT;
BEGIN
  SELECT string_agg(cuenta, ', ') INTO v_mal FROM (
    SELECT CASE WHEN c.socio_id IS NOT NULL THEN 'socio ' || c.socio_id
                ELSE 'profesional ' || c.profesional_id END AS cuenta
    FROM public.cuentas_corrientes c
    JOIN public.tipos_comprobante_socios t ON t.comprobante = c.tipo_comprobante
    GROUP BY c.socio_id, c.profesional_id
    HAVING ABS(SUM(t.signo * COALESCE(c.cancelado, 0))) > 0.01
  ) x;
  IF v_mal IS NOT NULL THEN
    RAISE EXCEPTION 'Hay cuentas descuadradas, corregir antes de activar: %', v_mal;
  END IF;
END $$;

DROP TRIGGER IF EXISTS control_cuenta_cierra ON public.cuentas_corrientes;
CREATE CONSTRAINT TRIGGER control_cuenta_cierra
  AFTER INSERT OR UPDATE OR DELETE ON public.cuentas_corrientes
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.control_cuenta_cierra();

COMMIT;
