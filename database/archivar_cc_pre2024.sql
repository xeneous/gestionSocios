-- ============================================================================
-- ARCHIVO DE CUENTAS CORRIENTES DE SOCIOS ANTERIORES A 2024
-- ============================================================================
-- * Mueve a cuentas_corrientes_pre2024 / detalle_cuentas_corrientes_pre2024:
--     - todo movimiento de socio anterior al 01/01/2024
--     - los RDA de períodos 2023 o anteriores, aunque se hayan cargado después
--   La deuda pendiente de esos movimientos queda descartada.
-- * Excepción: los cargos viejos cobrados con recibos del sistema actual se
--   conservan (para poder reimprimir o anular esos recibos).
-- * Lo pendiente se calcula con signo, igual que la cuenta corriente del socio.
-- * Crea por socio un "Saldo apertura 2024" ya cancelado, para que
--   débitos - créditos coincida con lo pendiente.
-- * Todo en una transacción: si un control falla, no se modifica nada.
-- Para deshacer: revertir_cc_pre2024.sql
-- ============================================================================

BEGIN;

LOCK TABLE public.cuentas_corrientes IN SHARE ROW EXCLUSIVE MODE;

-- Falla si ya se ejecutó (las tablas existen)
CREATE TABLE public.cuentas_corrientes_pre2024
  (LIKE public.cuentas_corrientes INCLUDING DEFAULTS, PRIMARY KEY (idtransaccion));
CREATE TABLE public.detalle_cuentas_corrientes_pre2024
  (LIKE public.detalle_cuentas_corrientes INCLUDING DEFAULTS, PRIMARY KEY (idtransaccion, item));
-- El default copiado usaría la secuencia viva: no corresponde en un archivo
ALTER TABLE public.cuentas_corrientes_pre2024 ALTER COLUMN idtransaccion DROP DEFAULT;

-- Solo lectura para usuarios autenticados
ALTER TABLE public.cuentas_corrientes_pre2024 ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.detalle_cuentas_corrientes_pre2024 ENABLE ROW LEVEL SECURITY;
CREATE POLICY lectura_autenticados ON public.cuentas_corrientes_pre2024
  FOR SELECT TO authenticated USING (auth.uid() IS NOT NULL);
CREATE POLICY lectura_autenticados ON public.detalle_cuentas_corrientes_pre2024
  FOR SELECT TO authenticated USING (auth.uid() IS NOT NULL);

INSERT INTO public.tipos_comprobante_socios (comprobante, descripcion, id_tipo_movimiento, signo)
VALUES ('SAP', 'Saldo apertura 2024', 2, 1),
       ('SAC', 'Saldo apertura 2024 (crédito)', 2, -1);

-- 1. Movimientos a archivar
CREATE TEMP TABLE _viejos ON COMMIT DROP AS
SELECT c.idtransaccion
FROM public.cuentas_corrientes c
WHERE c.entidad_id = 0
  AND (c.fecha < DATE '2024-01-01'
       OR (btrim(c.tipo_comprobante) = 'RDA'
           AND c.documento_numero ~ '^20[0-9]{4}$'
           AND c.documento_numero < '202401'));

CREATE TEMP TABLE _retenidos ON COMMIT DROP AS
SELECT v.idtransaccion FROM _viejos v
WHERE EXISTS (SELECT 1 FROM public.operaciones_detalle_cuentas_corrientes o
              WHERE o.idtransaccion = v.idtransaccion);

DELETE FROM _viejos WHERE idtransaccion IN (SELECT idtransaccion FROM _retenidos);

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.cuentas_corrientes c JOIN _retenidos r USING (idtransaccion)
             WHERE c.importe <> COALESCE(c.cancelado, 0)) THEN
    RAISE EXCEPTION 'Hay cargos viejos con recibo actual y saldo pendiente: revisar antes de archivar';
  END IF;
END $$;

-- Foto del pendiente que debe conservar cada socio
CREATE TEMP TABLE _esperado ON COMMIT DROP AS
SELECT c.socio_id, SUM(t.signo * (COALESCE(c.importe, 0) - COALESCE(c.cancelado, 0))) AS pendiente
FROM public.cuentas_corrientes c
JOIN public.tipos_comprobante_socios t ON t.comprobante = c.tipo_comprobante
WHERE c.entidad_id = 0 AND c.idtransaccion NOT IN (SELECT idtransaccion FROM _viejos)
GROUP BY c.socio_id;

-- 2. Archivar
INSERT INTO public.cuentas_corrientes_pre2024
SELECT c.* FROM public.cuentas_corrientes c JOIN _viejos v USING (idtransaccion);

INSERT INTO public.detalle_cuentas_corrientes_pre2024
SELECT d.* FROM public.detalle_cuentas_corrientes d JOIN _viejos v USING (idtransaccion);

-- El detalle se borra en cascada
DELETE FROM public.cuentas_corrientes
WHERE idtransaccion IN (SELECT idtransaccion FROM _viejos);

-- 3. Saldo apertura 2024 = pendiente - (débitos - créditos)
INSERT INTO public.cuentas_corrientes
  (socio_id, entidad_id, fecha, tipo_comprobante, documento_numero, importe, cancelado, vencimiento)
SELECT socio_id, 0, DATE '2024-01-01',
       CASE WHEN dif > 0 THEN 'SAP' ELSE 'SAC' END,
       '2024', ABS(dif), ABS(dif), DATE '2024-01-01'
FROM (
  SELECT c.socio_id,
         SUM(t.signo * (COALESCE(c.importe, 0) - COALESCE(c.cancelado, 0)))
           - SUM(t.signo * COALESCE(c.importe, 0)) AS dif
  FROM public.cuentas_corrientes c
  JOIN public.tipos_comprobante_socios t ON t.comprobante = c.tipo_comprobante
  WHERE c.entidad_id = 0
  GROUP BY c.socio_id
) x
WHERE dif <> 0;

-- 4. Controles
DO $$
DECLARE v_mal INTEGER;
BEGIN
  SELECT COUNT(*) INTO v_mal FROM (
    SELECT c.socio_id
    FROM public.cuentas_corrientes c
    JOIN public.tipos_comprobante_socios t ON t.comprobante = c.tipo_comprobante
    LEFT JOIN _esperado e ON e.socio_id = c.socio_id
    WHERE c.entidad_id = 0
    GROUP BY c.socio_id, e.pendiente
    HAVING SUM(t.signo * COALESCE(c.importe, 0)) <> COALESCE(e.pendiente, 0)
        OR SUM(t.signo * (COALESCE(c.importe, 0) - COALESCE(c.cancelado, 0))) <> COALESCE(e.pendiente, 0)
  ) m;
  IF v_mal > 0 THEN
    RAISE EXCEPTION 'Control fallido: % socios no cierran', v_mal;
  END IF;
END $$;

COMMIT;

-- Resumen
SELECT 'archivados' AS que, COUNT(*) AS filas, SUM(importe - COALESCE(cancelado, 0)) AS importe
FROM public.cuentas_corrientes_pre2024
UNION ALL
SELECT btrim(tipo_comprobante), COUNT(*), SUM(importe)
FROM public.cuentas_corrientes
WHERE tipo_comprobante IN ('SAP', 'SAC')
GROUP BY 1;
