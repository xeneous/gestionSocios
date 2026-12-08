-- Paso 2: desde la app no se puede tocar a mano el 'cancelado', ni editar o
-- eliminar un movimiento que ya tiene pagos aplicados.
-- Solo controla el acceso directo de la app (roles authenticated / anon).
-- Los recibos, débitos, rechazos y bajas pasan por funciones SECURITY DEFINER
-- (corren como postgres) y no se ven afectados; tampoco el SQL Editor.

CREATE OR REPLACE FUNCTION public.proteger_movimientos_con_pagos()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER   -- necesario: current_user debe ser quien hace la operación
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    IF COALESCE(OLD.cancelado, 0) <> 0
       OR EXISTS (SELECT 1 FROM public.operaciones_detalle_cuentas_corrientes
                  WHERE idtransaccion = OLD.idtransaccion) THEN
      RAISE EXCEPTION 'El movimiento % % tiene pagos aplicados: no se puede modificar ni eliminar',
        btrim(OLD.tipo_comprobante), COALESCE(OLD.documento_numero, '');
    END IF;
  END IF;

  IF TG_OP IN ('INSERT', 'UPDATE') AND COALESCE(NEW.cancelado, 0) <> 0 THEN
    RAISE EXCEPTION 'Los pagos se registran desde Cobranzas, no modificando el movimiento';
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS proteger_movimientos_con_pagos ON public.cuentas_corrientes;
CREATE TRIGGER proteger_movimientos_con_pagos
  BEFORE INSERT OR UPDATE OR DELETE ON public.cuentas_corrientes
  FOR EACH ROW EXECUTE FUNCTION public.proteger_movimientos_con_pagos();

-- Para deshacer:
--   DROP TRIGGER proteger_movimientos_con_pagos ON public.cuentas_corrientes;
