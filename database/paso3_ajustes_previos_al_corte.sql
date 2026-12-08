-- ============================================================================
-- Paso 3: 22 ajustes previos al corte 2024 (solo cuentas corrientes de socios)
--   A. Reintegro (REI, ya cancelado): pagos de más que administración devuelve
--   B. Crédito por Migración (CM, ya cancelado): cargos que venían pagados
--   C. Reposición de los dos cobros 3711 borrados por una baja
-- No toca contabilidad ni modifica movimientos existentes: solo agrega filas.
--
-- USO: ejecutar con ensayo := true (no graba, informa el resultado en el
-- mensaje de error). Si dice "ENSAYO OK", cambiar a false y volver a ejecutar.
-- Si el saldo de un socio cambió desde el análisis, se detiene sin grabar.
-- ============================================================================
-- Para deshacer (solo antes de correr el corte), con la fecha en que se grabó:
--   DELETE FROM public.cuentas_corrientes
--    WHERE tipo_comprobante IN ('REI','CM') AND fecha = DATE 'AAAA-MM-DD';
--   DELETE FROM public.cuentas_corrientes
--    WHERE tipo_comprobante = 'COB' AND documento_numero = '3711'
--      AND socio_id IN (5153, 5396);
-- ============================================================================

DO $$
DECLARE
  ensayo  BOOLEAN := true;     -- <<< true = ensayo. false = grabar.
  r       RECORD;
  v_dif   NUMERIC;
  v_json  JSONB;
  v_n     INTEGER := 0;
BEGIN
  INSERT INTO public.tipos_comprobante_socios (comprobante, descripcion, id_tipo_movimiento, signo)
  VALUES ('REI', 'Reintegro', 2, 1)
  ON CONFLICT (comprobante) DO NOTHING;

  -- dif = saldo completo - saldo solo pendiente, según el análisis
  CREATE TEMP TABLE _ajustes (socio INTEGER, tipo TEXT, importe NUMERIC) ON COMMIT DROP;
  INSERT INTO _ajustes VALUES
    (3336,'REI',42000), (1759,'REI',39000), (5169,'REI',42000), (5203,'REI',18000),
    (5321,'REI',19000), (5353,'REI',19000), (5655,'REI',18000), (3596,'REI',15800),
    (5159,'REI',11500), (5133,'REI',61000),
    (1197,'CM',11500), (1373,'CM',11500), (2146,'CM',11500), (1436,'CM',11500),
    (3025,'CM',11500), (3945,'CM',11500), (3627,'CM',57500), (5001,'CM',57500),
    (2141,'CM',28500), (2149,'CM',28500),
    (5153,'COB',28500), (5396,'COB',175000);

  FOR r IN SELECT * FROM _ajustes LOOP
    SELECT COALESCE(SUM(t.signo * COALESCE(c.cancelado, 0)), 0) INTO v_dif
    FROM public.cuentas_corrientes c
    JOIN public.tipos_comprobante_socios t ON t.comprobante = c.tipo_comprobante
    WHERE c.entidad_id = 0 AND c.socio_id = r.socio;

    IF v_dif <> (CASE WHEN r.tipo = 'REI' THEN -r.importe ELSE r.importe END) THEN
      RAISE EXCEPTION 'Socio %: la diferencia actual es % y no la esperada (%). No se grabó nada.',
        r.socio, v_dif, r.importe;
    END IF;
  END LOOP;

  -- A y B
  INSERT INTO public.cuentas_corrientes
    (socio_id, entidad_id, fecha, tipo_comprobante, documento_numero, importe, cancelado, vencimiento)
  SELECT socio, 0, CURRENT_DATE, tipo, to_char(CURRENT_DATE, 'YYYYMM'), importe, importe, CURRENT_DATE
  FROM _ajustes WHERE tipo IN ('REI', 'CM');
  GET DIAGNOSTICS v_n = ROW_COUNT;

  -- C. Figueredo: la fila borrada quedó guardada, se repone idéntica
  SELECT datos_cob_json INTO v_json
  FROM public.recibos_anulados
  WHERE numero_recibo = 3711 AND (datos_cob_json->>'socio_id')::INT = 5153
  ORDER BY fecha_anulacion DESC LIMIT 1;

  IF v_json IS NULL THEN
    RAISE EXCEPTION 'No está guardado el cobro 3711 del socio 5153';
  END IF;

  INSERT INTO public.cuentas_corrientes
  SELECT (jsonb_populate_record(NULL::public.cuentas_corrientes, v_json)).*;

  -- C. Castiello: se recrea con los datos de la operación del recibo
  INSERT INTO public.cuentas_corrientes
    (socio_id, entidad_id, fecha, tipo_comprobante, documento_numero, importe, cancelado, vencimiento)
  VALUES (5396, 0, DATE '2026-05-07', 'COB', '3711', 175000, 175000, DATE '2026-05-07');

  -- Control: los 22 deben cerrar
  IF EXISTS (
    SELECT 1 FROM public.cuentas_corrientes c
    JOIN public.tipos_comprobante_socios t ON t.comprobante = c.tipo_comprobante
    WHERE c.entidad_id = 0 AND c.socio_id IN (SELECT socio FROM _ajustes)
    GROUP BY c.socio_id
    HAVING SUM(t.signo * COALESCE(c.cancelado, 0)) <> 0
  ) THEN
    RAISE EXCEPTION 'Control fallido: algún socio no cierra. No se grabó nada.';
  END IF;

  IF ensayo THEN
    RAISE EXCEPTION 'ENSAYO OK (nada grabado): % ajustes REI/CM y 2 cobros repuestos', v_n;
  END IF;
END $$;
